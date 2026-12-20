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
                Some(next) if b == b'{' => {
                    let conv = match next {
                        b'}' => 0,
                        b':' => match bytes.next() {
                            Some(b'}') => 0,
                            Some(c @ (b'x' | b'X' | b'b' | b'o')) if bytes.next() == Some(b'}') => {
                                c
                            }
                            _ => {
                                return self
                                    .cg
                                    .ni(format!("alignment, padding or precision in `@{name}`"));
                            }
                        },
                        _ => {
                            return Err(BuildError::Internal("invalid checked placeholder".into()));
                        }
                    };
                    if !literal.is_empty() {
                        failed = self.format_literal(&writer, &literal, &failed)?;
                        literal.clear();
                    }
                    let arg = args
                        .next()
                        .ok_or_else(|| BuildError::Internal("missing format argument".into()))?;
                    failed = self.format_arg(name, &writer, arg, conv, &failed)?;
                }
                _ => return Err(BuildError::Internal("invalid checked format string".into())),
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
        let callee = self.cg.runtime_helper("format_bytes")?;
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = call i8 {callee}(ptr {writer}, ptr {data}, i64 {len}, i8 {failed})"
        ));
        Ok(out)
    }

    pub(super) fn print_operand_addr(
        &mut self,
        op: &Operand,
        ty: TypeId,
    ) -> Result<String, BuildError> {
        Ok(match op {
            Operand::Place(place, _) => self.place_addr(place)?,
            Operand::Const(_) => {
                let (v, ll) = self.value(op)?;
                let align = self.cg.layout(ty)?.align;
                let slot = self.alloca(&ll, align);
                self.emit(format!("store {ll} {v}, ptr {slot}"));
                slot
            }
        })
    }

    fn format_arg(
        &mut self,
        name: &str,
        writer: &str,
        arg: &BuiltinArg,
        conv: u8,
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
                let callee = self.cg.runtime_helper("format_integer")?;
                let out = self.fresh_tmp();
                let signed = int.signed();
                self.emit(format!(
                    "{out} = call i8 {callee}(ptr {writer}, i64 {value}, i1 {signed}, i8 {conv}, i8 {failed})"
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
                if conv == 0 {
                    return self.format_bytes(writer, &data, &len, failed);
                }
                let callee = self.cg.runtime_helper("format_hex")?;
                let out = self.fresh_tmp();
                let upper = conv == b'X';
                self.emit(format!(
                    "{out} = call i8 {callee}(ptr {writer}, ptr {data}, i64 {len}, i1 {upper}, i8 {failed})"
                ));
                Ok(out)
            }
            TyKind::Bool
            | TyKind::Float(_)
            | TyKind::Tuple(_)
            | TyKind::Optional(_)
            | TyKind::Array(..)
            | TyKind::Slice(..)
            | TyKind::Adt(..) => {
                let ptr = self.print_operand_addr(op, ty)?;
                let from = self.cg.program.sema.def(self.body.cfg.key.owner).module;
                let print = global_ref(&self.cg.show_symbol(ty, from));
                let status = self.fresh_tmp();
                self.emit(format!(
                    "{status} = call i8 {print}(ptr {writer}, ptr {ptr}, i8 {failed})"
                ));
                Ok(status)
            }
            _ => self.cg.ni(format!(
                "formatting `{}` in `@{name}`",
                self.cg.type_display(ty)
            )),
        }
    }
}
