//! §29 on Apple arm64. Keep a record's register class as **one** LLVM
//! argument so that LLVM can spill the whole group on register exhaustion.
//! The same description drives declarations, definitions and all C calls.
use super::*;

#[derive(Clone, Debug)]
pub(super) struct Signature {
    result: Pass,
    params: Vec<Pass>,
    variadic: bool,
}

#[derive(Clone, Debug)]
enum Pass {
    Ignore,
    Scalar {
        ll: String,
        ext: &'static str,
    },
    /// The carrier can be wider than the record, e.g. a 3-byte argument.
    Coerce {
        ll: String,
        size: u64,
    },
    /// Private caller copy on input, hidden x8 result pointer on output.
    Indirect {
        ll: String,
        size: u64,
        align: u64,
    },
}

impl Signature {
    pub(super) fn result_ll(&self) -> String {
        match &self.result {
            Pass::Scalar { ll, ext } if !ext.is_empty() => format!("{ext} {ll}"),
            Pass::Scalar { ll, .. } | Pass::Coerce { ll, .. } => ll.clone(),
            Pass::Ignore | Pass::Indirect { .. } => "void".into(),
        }
    }

    // A variadic call's explicit function type omits parameter attributes.
    pub(super) fn params_ll(&self, attrs: bool) -> Vec<String> {
        let mut args = Vec::new();
        if let Pass::Indirect { ll, align, .. } = &self.result {
            args.push(if attrs {
                format!("ptr sret({ll}) align {align}")
            } else {
                "ptr".into()
            });
        }
        for p in &self.params {
            args.push(match p {
                Pass::Ignore => continue,
                Pass::Scalar { ll, ext } if attrs && !ext.is_empty() => format!("{ll} {ext}"),
                Pass::Scalar { ll, .. } | Pass::Coerce { ll, .. } => ll.clone(),
                Pass::Indirect { .. } => "ptr".into(),
            });
        }
        if self.variadic {
            args.push("...".into());
        }
        args
    }
}

impl Codegen<'_> {
    pub(super) fn c_signature(&mut self, sig: &FnSig) -> Result<Signature, BuildError> {
        self.c_abi(sig.params.iter().map(|p| p.ty), sig.ret, sig.variadic)
    }

    pub(super) fn c_abi(
        &mut self,
        params: impl Iterator<Item = TypeId>,
        ret: TypeId,
        variadic: bool,
    ) -> Result<Signature, BuildError> {
        Ok(Signature {
            result: self.c_pass(ret, true)?,
            params: params
                .map(|ty| self.c_pass(ty, false))
                .collect::<Result<_, _>>()?,
            variadic,
        })
    }

    fn c_pass(&mut self, ty: TypeId, result: bool) -> Result<Pass, BuildError> {
        match self.target {
            llvm::NativeTarget::DarwinArm64(_) => self.apple_arm64_pass(ty, result),
        }
    }

    fn apple_arm64_pass(&mut self, ty: TypeId, result: bool) -> Result<Pass, BuildError> {
        let ty = self.resolve_ty(ty);
        let types = &self.program.decls.types;
        let ext = match types.kind(ty) {
            TyKind::Void | TyKind::Never if result => return Ok(Pass::Ignore),
            TyKind::Bool => "zeroext",
            TyKind::Int(i) if i.bits() < 32 => {
                if i.signed() {
                    "signext"
                } else {
                    "zeroext"
                }
            }
            TyKind::Int(_) | TyKind::Float(_) | TyKind::RawPtr(..) => "",
            TyKind::FnPtr(sig) if sig.ext => "",
            TyKind::Optional(inner) if matches!(types.kind(*inner), TyKind::FnPtr(sig) if sig.ext) => {
                ""
            }
            TyKind::Adt(def, _) if self.program.decls.struct_sig(*def).is_some() => {
                let layout = self.layout(ty)?;
                let size = layout.size;
                if size == 0 {
                    return Ok(Pass::Ignore);
                }
                if layout.align > 8 {
                    return self.ni("over-aligned C record");
                }
                let ll = if size <= 32
                    && let Some((float, count)) = self.hfa(ty)?
                    && size == count * u64::from(float.bits() / 8)
                {
                    let elem = if float == FloatTy::F32 {
                        "float"
                    } else {
                        "double"
                    };
                    format!("[{count} x {elem}]")
                } else if size <= 8 {
                    if result {
                        format!("i{}", size * 8)
                    } else {
                        "i64".into()
                    }
                } else if size <= 16 {
                    "[2 x i64]".into()
                } else {
                    return Ok(Pass::Indirect {
                        ll: self.llvm_ty(ty)?,
                        size,
                        align: layout.align,
                    });
                };
                return Ok(Pass::Coerce { ll, size });
            }
            _ => return self.ni(format!("C ABI of {}", self.type_display(ty))),
        };
        Ok(Pass::Scalar {
            ll: self.llvm_ty(ty)?,
            ext,
        })
    }

    /// Homogeneous floating aggregates contain 1..4 leaves of one
    /// floating type, ignoring empty fields and flattening nested structs.
    fn hfa(&mut self, ty: TypeId) -> Result<Option<(FloatTy, u64)>, BuildError> {
        let (def, args) = match self.program.decls.types.kind(ty).clone() {
            TyKind::Float(f) => return Ok(Some((f, 1))),
            TyKind::Adt(def, args) => (def, args),
            _ => return Ok(None),
        };
        let Some(sig) = self.program.decls.struct_sig(def).cloned() else {
            return Ok(None);
        };
        let subst = self.program.decls.subst_for(def, &args);
        let mut first = None;
        let mut count = 0;
        for field in sig.fields {
            let member = self.program.decls.instantiate(field.ty, &subst);
            if self.layout(member)?.size == 0 {
                continue;
            }
            let Some((float, n)) = self.hfa(member)? else {
                return Ok(None);
            };
            count += n;
            if count > 4 || *first.get_or_insert(float) != float {
                return Ok(None);
            }
        }
        Ok(first.map(|f| (f, count)))
    }
}

impl FnGen<'_, '_> {
    /// Pack an argument or return value into its C carrier. Every indirect
    /// input is snapshotted in caller-owned storage, even for a place.
    fn c_pack(&mut self, p: &Pass, op: &Operand) -> Result<String, BuildError> {
        let (slot, size) = match p {
            Pass::Scalar { ll, .. } => {
                let (v, actual) = self.value(op)?;
                if &actual != ll {
                    return Err(BuildError::Internal(format!(
                        "C value of type {actual}, expected {ll}"
                    )));
                }
                return Ok(v);
            }
            Pass::Indirect { ll, size, align } => (self.alloca(ll, *align), *size),
            Pass::Coerce { size, .. } => (self.zeroed_bytes(size.next_multiple_of(8), 8), *size),
            Pass::Ignore => unreachable!(),
        };
        self.c_copy(op, &slot, size)?;
        if let Pass::Coerce { ll, .. } = p {
            let v = self.fresh_tmp();
            self.emit(format!("{v} = load {ll}, ptr {slot}"));
            Ok(v)
        } else {
            Ok(slot)
        }
    }

    fn c_copy(&mut self, op: &Operand, dst: &str, size: u64) -> Result<(), BuildError> {
        match op {
            Operand::Place(..) | Operand::Const(Const::Zero { .. }) => {
                self.store_bulk(op, dst, size)
            }
            _ => {
                let (v, ll) = self.value(op)?;
                self.emit(format!("store {ll} {v}, ptr {dst}"));
                Ok(())
            }
        }
    }

    /// Unpack exactly the source-language size, including for projected
    /// destinations that may have a live neighbour in the final word.
    fn c_unpack(&mut self, p: &Pass, v: &str, dst: &str) {
        match p {
            Pass::Ignore => {}
            Pass::Scalar { ll, .. } => self.emit(format!("store {ll} {v}, ptr {dst}")),
            Pass::Indirect { size, .. } => self.move_bytes(v, dst, *size),
            Pass::Coerce { ll, size } => {
                let slot = self.alloca(ll, 8);
                self.emit(format!("store {ll} {v}, ptr {slot}"));
                self.copy_region(&slot, 0, dst, 0, *size);
            }
        }
    }

    pub(super) fn c_params(&mut self, sig: &Signature) {
        debug_assert_eq!(sig.params.len(), self.body.cfg.params.len());
        let mut arg = usize::from(matches!(sig.result, Pass::Indirect { .. }));
        for (p, &local) in sig.params.iter().zip(&self.body.cfg.params) {
            if !matches!(p, Pass::Ignore) {
                self.c_unpack(p, &format!("%arg{arg}"), &format!("%l{local}"));
                arg += 1;
            }
        }
    }

    pub(super) fn c_return(
        &mut self,
        sig: &Signature,
        value: Option<&Operand>,
    ) -> Result<(), BuildError> {
        if matches!(sig.result, Pass::Ignore) {
            self.emit(if self.body.sig.ret == self.cg.program.decls.types.never {
                "unreachable"
            } else {
                "ret void"
            });
            return Ok(());
        }
        let op = value.ok_or_else(|| BuildError::Internal("C return without a value".into()))?;
        match &sig.result {
            Pass::Indirect { size, .. } => {
                self.c_copy(op, "%arg0", *size)?;
                self.emit("ret void");
            }
            Pass::Scalar { ll, .. } | Pass::Coerce { ll, .. } => {
                let v = self.c_pack(&sig.result, op)?;
                self.emit(format!("ret {ll} {v}"));
            }
            Pass::Ignore => unreachable!(),
        }
        Ok(())
    }

    pub(super) fn call_c(
        &mut self,
        callee: &str,
        sig: &Signature,
        args: &[Operand],
        dest: Option<&Place>,
        next: Block,
    ) -> Result<(), BuildError> {
        if args.len() < sig.params.len() || (!sig.variadic && args.len() != sig.params.len()) {
            return Err(BuildError::Internal("wrong C argument count".into()));
        }
        let mut types = sig.params_ll(true);
        let mut values = Vec::new();
        let mut result = String::new();
        if let Pass::Indirect { ll, align, .. } = &sig.result {
            // The result address is distinct from all argument storage
            // even when the assignment aliases an input.
            result = self.alloca(ll, *align);
            values.push(result.clone());
        }
        for (p, op) in sig.params.iter().zip(args) {
            if !matches!(p, Pass::Ignore) {
                values.push(self.c_pack(p, op)?);
            }
        }
        let mut target = callee.to_owned();
        if sig.variadic {
            // Darwin varargs after the fixed prefix go on the stack. E1602
            // ensures those operands have already been promoted.
            types.pop();
            target = format!("({}) {callee}", sig.params_ll(false).join(", "));
            for op in &args[sig.params.len()..] {
                let (v, ll) = self.value(op)?;
                types.push(ll);
                values.push(v);
            }
        }
        let operands = types
            .into_iter()
            .zip(values)
            .map(|(ll, v)| format!("{ll} {v}"))
            .collect::<Vec<_>>();
        let ret = sig.result_ll();
        let call = format!("call {ret} {target}({})", operands.join(", "));
        if ret == "void" {
            self.emit(call);
        } else {
            result = self.fresh_tmp();
            self.emit(format!("{result} = {call}"));
        }
        if let Some(dest) = dest
            && !matches!(sig.result, Pass::Ignore)
        {
            let addr = self.place_addr(dest)?;
            self.c_unpack(&sig.result, &result, &addr);
        }
        self.emit(format!("br label %{}", self.label_of(next)));
        Ok(())
    }
}
