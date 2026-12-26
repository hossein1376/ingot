//! Native formatting (section 35). The front end has checked the literal
//! and types. We emit straight-line calls to std.sys.rt. Right alignment
//! of unmeasured output may use temporary VM storage for a pending prefix.

use super::*;
use ingot_cfg::{BuiltinArg, PlaceUse};
use ingot_sema::format::{Alignment, Part, Spec, parse};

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
        let nested = name == "format" && result_ty == self.cg.program.decls.types.void;
        let mut failed = "0".to_string();
        let mut formatter = None;
        let mut writer = writer;
        if nested {
            let stream = self.cg.runtime_helper("formatter_writer")?;
            let status = self.cg.runtime_helper("formatter_status")?;
            let out = writer;
            writer = self.fresh_tmp();
            failed = self.fresh_tmp();
            self.emit(format!("{writer} = call ptr {stream}(ptr {out})"));
            self.emit(format!("{failed} = call i8 {status}(ptr {out})"));
            formatter = Some(out);
        }
        let parts =
            parse(fmt).map_err(|_| BuildError::Internal("invalid checked format string".into()))?;
        for part in parts {
            failed = match part {
                Part::Literal(bytes) => self.format_literal(&writer, &bytes, &failed)?,
                Part::Field { spec, .. } => {
                    let arg = args
                        .next()
                        .ok_or_else(|| BuildError::Internal("missing format argument".into()))?;
                    self.format_arg(&writer, arg, spec, &failed)?
                }
            };
        }
        if let Some(out) = formatter {
            let record = self.cg.runtime_helper("formatter_record")?;
            self.emit(format!("call void {record}(ptr {out}, i8 {failed})"));
        }
        if name == "debug" || nested {
            return Ok(("zeroinitializer".to_string(), "{}".to_string()));
        }
        // Printer status 0/1/2 encodes success, failure or cancellation.
        // The result tag is one for either error. Its single payload byte
        // holds the WriteErr discriminant (failed = 0, canceled = 1).
        let ll = self.cg.llvm_ty(result_ty)?;
        let error = self.fresh_tmp();
        let tag = self.fresh_tmp();
        let canceled = self.fresh_tmp();
        let payload = self.fresh_tmp();
        let tagged = self.fresh_tmp();
        let result = self.fresh_tmp();
        self.emit(format!("{error} = icmp ne i8 {failed}, 0"));
        self.emit(format!("{tag} = zext i1 {error} to i8"));
        self.emit(format!("{canceled} = icmp eq i8 {failed}, 2"));
        self.emit(format!("{payload} = zext i1 {canceled} to i8"));
        self.emit(format!(
            "{tagged} = insertvalue {ll} zeroinitializer, i8 {tag}, 0"
        ));
        self.emit(format!(
            "{result} = insertvalue {ll} {tagged}, i8 {payload}, 1, 0"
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
        writer: &str,
        arg: &BuiltinArg,
        spec: Spec,
        failed: &str,
    ) -> Result<String, BuildError> {
        let conv = spec.conv.map_or(0, |c| c as u8);
        let width = spec.width;
        let op = match arg {
            BuiltinArg::Value(op) => op,
            BuiltinArg::Place(p) => &Operand::Place(p.clone(), PlaceUse::Copy),
        };
        let ty = self.operand_ty(op)?;
        match self.cg.program.decls.types.kind(ty).clone() {
            TyKind::Float(f) if spec != Spec::default() => {
                let single = f == FloatTy::F32;
                let (value, ll) = self.value(op)?;
                let bits = self.fresh_tmp();
                let bits = if single {
                    self.emit(format!("{bits} = bitcast {ll} {value} to i32"));
                    let wide = self.fresh_tmp();
                    self.emit(format!("{wide} = zext i32 {bits} to i64"));
                    wide
                } else {
                    self.emit(format!("{bits} = bitcast {ll} {value} to i64"));
                    bits
                };
                let precision = spec.precision.unwrap_or(-1);
                let left = spec.alignment == Some(Alignment::Left);
                let zero = spec.zero && !left;
                let callee = self.cg.runtime_helper("format_float_field")?;
                let out = self.fresh_tmp();
                self.emit(format!(
                    "{out} = call i8 {callee}(ptr {writer}, i64 {bits}, i1 {single}, i64 {width}, i64 {precision}, i1 {left}, i1 {zero}, i8 {failed})"
                ));
                Ok(out)
            }
            TyKind::Int(int) => {
                let value = self.index_i64(op)?;
                let out = self.fresh_tmp();
                let signed = int.signed();
                let (helper, field) = if width == 0 {
                    ("format_integer", String::new())
                } else {
                    let left = spec.alignment == Some(Alignment::Left);
                    let zero = spec.zero && !left;
                    (
                        "format_integer_field",
                        format!(", i64 {width}, i1 {left}, i1 {zero}"),
                    )
                };
                let callee = self.cg.runtime_helper(helper)?;
                self.emit(format!(
                    "{out} = call i8 {callee}(ptr {writer}, i64 {value}, i1 {signed}, i8 {conv}{field}, i8 {failed})"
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
                if width != 0 {
                    let callee = self.cg.runtime_helper("format_slice_field")?;
                    let out = self.fresh_tmp();
                    let left = spec.alignment != Some(Alignment::Right);
                    self.emit(format!(
                        "{out} = call i8 {callee}(ptr {writer}, ptr {data}, i64 {len}, i8 {conv}, i64 {width}, i1 {left}, i8 {failed})"
                    ));
                    return Ok(out);
                }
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
            _ => {
                let ptr = self.print_operand_addr(op, ty)?;
                let from = self.cg.program.sema.def(self.body.cfg.key.owner).module;
                let print = global_ref(&self.cg.show_symbol(ty, from));
                let status = self.fresh_tmp();
                if width == 0 {
                    self.emit(format!(
                        "{status} = call i8 {print}(ptr {writer}, ptr {ptr}, i8 {failed})"
                    ));
                } else {
                    // Hand the same printer to a one-shot field writer. Only
                    // this call can observe the borrowed operand address.
                    let field = self.cg.runtime_helper("format_field")?;
                    let left = spec.alignment != Some(Alignment::Right);
                    self.emit(format!(
                        "{status} = call i8 {field}(ptr {writer}, ptr {ptr}, ptr {print}, i64 {width}, i1 {left}, i8 {failed})"
                    ));
                }
                Ok(status)
            }
        }
    }
}
