//! §29 on System V AMD64. The FFI subset has naturally aligned fields
//! and no vector or x87 types. Each occupied eightbyte therefore takes
//! either one integer or one SSE register. Larger records use MEMORY.

use super::*;

pub(super) struct Registers {
    integer: u8,
    sse: u8,
}

impl Registers {
    pub(super) fn new() -> Self {
        Self { integer: 6, sse: 8 }
    }

    pub(super) fn scalar(&mut self, float: bool) {
        let n = if float {
            &mut self.sse
        } else {
            &mut self.integer
        };
        *n = n.saturating_sub(1);
    }

    // A failed reservation must leave both register banks unchanged.
    fn reserve(&mut self, parts: [Class; 2]) -> bool {
        let mut integer = 0;
        let mut sse = 0;
        for part in parts {
            match part {
                Class::Empty => (),
                Class::Int(_) | Class::Ptr => integer += 1,
                Class::Float | Class::Double | Class::Floats => sse += 1,
            }
        }
        if integer > self.integer || sse > self.sse {
            return false;
        }
        self.integer -= integer;
        self.sse -= sse;
        true
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Class {
    Empty,
    // A single integer retains its width, even beside tail padding.
    // Mixed chunks use the full occupied part of the record.
    Int(Option<u64>),
    Ptr,
    Float,
    Double,
    Floats,
}

impl Class {
    fn merge(self, field: Self) -> Self {
        match (self, field) {
            (Self::Empty, c) => c,
            (Self::Float, Self::Float) => Self::Floats,
            _ => Self::Int(None),
        }
    }

    fn carrier(self, size: u64) -> String {
        match self {
            Self::Empty => unreachable!(),
            Self::Int(width) => format!("i{}", 8 * width.unwrap_or(size)),
            Self::Ptr => "ptr".into(),
            Self::Float => "float".into(),
            Self::Double => "double".into(),
            Self::Floats => "<2 x float>".into(),
        }
    }
}

impl Codegen<'_> {
    pub(super) fn sysv_record(
        &mut self,
        ty: TypeId,
        result: bool,
        layout: Layout,
        regs: &mut Registers,
    ) -> Result<Pass, BuildError> {
        let size = layout.size;
        if size <= 16 {
            let mut parts = [Class::Empty; 2];
            self.classify_record(ty, 0, &mut parts)?;
            let [first, second] = parts;
            // A single carrier can spill like the corresponding scalar.
            // With two, check both banks before splitting into LLVM arguments.
            if result || regs.reserve(parts) || second == Class::Empty {
                let lo = first.carrier(size.min(8));
                let (ll, pair) = if second == Class::Empty {
                    (lo, None)
                } else {
                    // The two carriers must retain the source eightbyte boundary.
                    // If the first is narrow, the next field is naturally aligned
                    // to 8 (otherwise it would have joined the first eightbyte).
                    let hi = second.carrier(size - 8);
                    (format!("{{ {lo}, {hi} }}"), Some([lo, hi]))
                };
                return Ok(Pass::Coerce { ll, size, pair });
            }
        }
        if result {
            // Unlike Darwin's x8, the sret pointer consumes the first GPR.
            regs.scalar(false);
        }
        Ok(Pass::Indirect {
            byval: !result,
            ll: self.llvm_ty(ty)?,
            size,
            align: if result { layout.align } else { 8 },
        })
    }

    fn classify_record(
        &mut self,
        ty: TypeId,
        offset: u64,
        parts: &mut [Class; 2],
    ) -> Result<(), BuildError> {
        let layout = self.layout(ty)?;
        if layout.size == 0 {
            return Ok(());
        }
        let field = match self.program.decls.types.kind(ty).clone() {
            TyKind::Adt(def, args) => {
                let Some(sig) = self.program.decls.struct_sig(def).cloned() else {
                    return self.ni("non-struct C record");
                };
                let subst = self.program.decls.subst_for(def, &args);
                for (f, position) in sig.fields.iter().zip(&layout.fields) {
                    let member = self.program.decls.instantiate(f.ty, &subst);
                    self.classify_record(member, offset + position.offset, parts)?;
                }
                return Ok(());
            }
            TyKind::Float(FloatTy::F32) => Class::Float,
            TyKind::Float(FloatTy::F64) => Class::Double,
            TyKind::Int(_) | TyKind::Bool => Class::Int(Some(layout.size)),
            TyKind::RawPtr(..) | TyKind::FnPtr(_) | TyKind::Optional(_) => Class::Ptr,
            _ => return self.ni(format!("C ABI of {}", self.type_display(ty))),
        };
        let part = &mut parts[(offset / 8) as usize];
        *part = part.merge(field);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn register_exhaustion_rolls_back_entire_records() {
        let int = Class::Int(Some(8));
        let mut regs = Registers::new();
        for _ in 0..5 {
            regs.scalar(false);
        }
        assert!(!regs.reserve([int, int]));
        assert!(regs.reserve([Class::Float, int]));
        assert!(!regs.reserve([Class::Double, int]));
        for _ in 0..3 {
            assert!(regs.reserve([Class::Double; 2]));
        }
        assert!(!regs.reserve([Class::Float; 2]));
        assert!(regs.reserve([Class::Floats, Class::Empty]));
        assert!(!regs.reserve([Class::Double, Class::Empty]));
    }
}
