//! Native formatting (section 35). The front end has checked the literal
//! and types. Here we expand the supported subset to straight-line calls
//! to std.sys.rt. No runtime parser, dynamic dispatch or heap storage.

use super::*;
use ingot_cfg::{BuiltinArg, PlaceUse};

impl FnGen<'_, '_> {
    pub(super) fn format_builtin(
        &mut self,
        name: &str,
        args: &[BuiltinArg],
        result_ty: TypeId,
    ) -> Result<(String, String), BuildError> {
        // ?&Writer uses the null pointer niche. Only @debug uses .none.
        let (writer, args) = if name == "format" {
            let Some((BuiltinArg::Value(op), rest)) = args.split_first() else {
                return Err(BuildError::Internal("missing format writer".into()));
            };
            (self.value(op)?.0, rest)
        } else {
            ("null".to_string(), args)
        };
        let Some((BuiltinArg::Value(Operand::Const(Const::Str(fmt))), args)) = args.split_first()
        else {
            return Err(BuildError::Internal("missing format literal".into()));
        };
        let mut args = args.iter();
        let mut literal = Vec::new();
        let mut failed = "0".to_string();
        let mut bytes = fmt.iter().copied();
        while let Some(b) = bytes.next() {
            if !matches!(b, b'{' | b'}') {
                literal.push(b);
                continue;
            }
            match bytes.next() {
                Some(next) if next == b => literal.push(b),
                Some(b'}') if b == b'{' => {
                    if !literal.is_empty() {
                        failed = self.format_literal(&writer, &literal, &failed)?;
                        literal.clear();
                    }
                    let arg = args
                        .next()
                        .ok_or_else(|| BuildError::Internal("missing format argument".into()))?;
                    failed = self.format_arg(name, &writer, arg, &failed)?;
                }
                _ => {
                    return self.cg.ni(format!(
                        "format specifications in `@{name}` (only `{{}}` is supported)"
                    ));
                }
            }
        }
        if !literal.is_empty() {
            failed = self.format_literal(&writer, &literal, &failed)?;
        }
        if name == "debug" {
            return Ok(("zeroinitializer".to_string(), "{}".to_string()));
        }
        // void ! WriteErr has tag 0 (ok) or 1 (err). Both payloads are
        // all zeroes: void is empty and WriteErr.failed has tag zero.
        let ll = self.cg.llvm_ty(result_ty)?;
        let result = self.fresh_tmp();
        self.emit(format!(
            "{result} = insertvalue {ll} zeroinitializer, i8 {failed}, 0"
        ));
        Ok((result, ll))
    }

    fn format_literal(
        &mut self,
        writer: &str,
        bytes: &[u8],
        failed: &str,
    ) -> Result<String, BuildError> {
        let symbol = self.cg.add_string(bytes);
        self.format_bytes(
            writer,
            &format!("@{symbol}"),
            &bytes.len().to_string(),
            failed,
        )
    }

    fn format_bytes(
        &mut self,
        writer: &str,
        data: &str,
        len: &str,
        failed: &str,
    ) -> Result<String, BuildError> {
        let callee = global_ref(&self.cg.rt_symbol("format_bytes")?);
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = call i8 {callee}(ptr {writer}, ptr {data}, i64 {len}, i8 {failed})"
        ));
        Ok(out)
    }

    fn format_arg(
        &mut self,
        name: &str,
        writer: &str,
        arg: &BuiltinArg,
        failed: &str,
    ) -> Result<String, BuildError> {
        let op = match arg {
            BuiltinArg::Value(op) => op,
            BuiltinArg::Place(p) => &Operand::Place(p.clone(), PlaceUse::Copy),
        };
        let ty = self.operand_ty(op)?;
        match self.cg.program.decls.types.kind(ty).clone() {
            TyKind::Int(int) => {
                let value = self.index_i64(op)?;
                let callee = global_ref(&self.cg.rt_symbol("format_integer")?);
                let out = self.fresh_tmp();
                let signed = int.signed();
                self.emit(format!(
                    "{out} = call i8 {callee}(ptr {writer}, i64 {value}, i1 {signed}, i8 {failed})"
                ));
                Ok(out)
            }
            TyKind::Slice(_, elem)
                if matches!(
                    self.cg.program.decls.types.kind(elem),
                    TyKind::Int(IntTy::U8)
                ) =>
            {
                let (value, ll) = self.value(op)?;
                let data = self.fresh_tmp();
                let len = self.fresh_tmp();
                self.emit(format!("{data} = extractvalue {ll} {value}, 0"));
                self.emit(format!("{len} = extractvalue {ll} {value}, 1"));
                self.format_bytes(writer, &data, &len, failed)
            }
            _ => self.cg.ni(format!(
                "formatting `{}` in `@{name}` (only integers and byte slices are supported)",
                self.cg.type_display(ty)
            )),
        }
    }
}
