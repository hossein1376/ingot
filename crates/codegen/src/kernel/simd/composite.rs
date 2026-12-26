//! A batch of structs is a struct of batches. Likewise each component of a
//! source vector is a full native vector across independent kernel invocations.
//! Only the memory boundary uses the original interleaved layout and padding.
use super::*;

#[derive(Clone, Copy)]
pub(super) struct Part {
    pub ty: TypeId,
    pub offset: u64,
    // Source struct indices in LLVM include explicit padding fields.
    abi_index: usize,
}

impl FnGen<'_, '_> {
    pub(super) fn parts(&mut self, ty: TypeId) -> Result<Option<Vec<Part>>> {
        let types = &self.cg.program.decls.types;
        let (component, count) = match types.kind(ty).clone() {
            TyKind::Vector(l, count) => (self.cg.lane_ty(l), count),
            TyKind::Mask(count) => (types.bool_, count),
            TyKind::Adt(d, args) if self.cg.program.decls.builtins.idx != Some(d) => {
                let Some(sig) = self.cg.program.decls.struct_sig(d).cloned() else {
                    return Ok(None);
                };
                let subst = self.cg.program.decls.subst_for(d, &args);
                let layout = self.cg.layout(ty)?;
                let mut parts = Vec::new();
                let mut end = 0;
                let mut pads = 0;
                for (f, field) in sig.fields.iter().zip(layout.fields) {
                    pads += usize::from(field.offset > end);
                    end = field.offset + field.size;
                    parts.push(Part {
                        ty: self.cg.program.decls.instantiate(f.ty, &subst),
                        offset: field.offset,
                        abi_index: parts.len() + pads,
                    });
                }
                return Ok(Some(parts));
            }
            _ => return Ok(None),
        };
        let size = self.cg.layout(component)?.size;
        Ok(Some(
            (0..count)
                .map(|i| Part {
                    ty: component,
                    offset: size * u64::from(i),
                    abi_index: i as usize,
                })
                .collect(),
        ))
    }

    pub(super) fn batch_width(&mut self, ty: TypeId, n: &mut u32) -> Result<()> {
        let d = &self.cg.program.decls;
        match *d.types.kind(ty) {
            TyKind::Int(i) if i.bits() == 64 => *n = 2,
            TyKind::Float(FloatTy::F64) => *n = 2,
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool | TyKind::Void => {}
            TyKind::Slice(_, t) => self.batch_width(t, n)?,
            TyKind::Adt(def, _) if d.builtins.idx == Some(def) => {}
            TyKind::Adt(def, _) if d.is_payload_free_enum(def) => {
                if d.enum_sig(def).is_some_and(|sig| sig.tag_ty.bits() == 64) {
                    *n = 2;
                }
            }
            _ => {
                let parts = self
                    .parts(ty)?
                    .ok_or_else(|| unsupported("non-uniform kernel value"))?;
                for p in parts {
                    self.batch_width(p.ty, n)?;
                }
            }
        }
        Ok(())
    }
}

impl Batch<'_, '_, '_> {
    pub(super) fn wide(&mut self, ty: TypeId) -> Result<String> {
        if let Some(parts) = self.f.parts(ty)? {
            let fields = parts
                .into_iter()
                .map(|p| self.wide(p.ty))
                .collect::<Result<Vec<_>>>()?;
            return Ok(format!("{{ {} }}", fields.join(", ")));
        }
        let ll = if let Some(tag) = self.f.cg.tag_only_enum(ty) {
            tag
        } else {
            self.f.cg.llvm_ty(ty)?
        };
        Ok(format!("<{} x {ll}>", self.n))
    }

    pub(super) fn part(&mut self, ty: TypeId, v: &str, i: usize) -> Result<String> {
        let ll = self.wide(ty)?;
        Ok(self.inst(format!("extractvalue {ll} {v}, {i}")))
    }

    pub(super) fn pack(&mut self, ty: TypeId, fields: &[String]) -> Result<String> {
        let parts = self
            .f
            .parts(ty)?
            .ok_or_else(|| unsupported("packing a non-composite"))?;
        if parts.len() != fields.len() {
            return Err(unsupported("mismatched kernel components"));
        }
        let ll = self.wide(ty)?;
        let mut out = "zeroinitializer".to_string();
        for (i, (p, v)) in parts.iter().zip(fields).enumerate() {
            let component = self.wide(p.ty)?;
            out = self.inst(format!("insertvalue {ll} {out}, {component} {v}, {i}"));
        }
        Ok(out)
    }

    pub(super) fn broadcast(&mut self, ty: TypeId, v: &str) -> Result<String> {
        let ll = self.f.cg.llvm_ty(ty)?;
        if let Some(tag) = self.f.cg.tag_only_enum(ty) {
            let t = self.inst(format!("extractvalue {ll} {v}, 0"));
            return Ok(self.splat(&tag, &t));
        }
        let Some(parts) = self.f.parts(ty)? else {
            return Ok(self.splat(&ll, v));
        };
        let mut fields = Vec::new();
        for p in parts {
            let i = p.abi_index;
            let x = if matches!(self.kind(ty), TyKind::Vector(..) | TyKind::Mask(_)) {
                let x = self.inst(format!("extractelement {ll} {v}, i32 {i}"));
                if matches!(self.kind(ty), TyKind::Mask(_)) {
                    self.inst(format!("trunc i8 {x} to i1"))
                } else {
                    x
                }
            } else {
                self.inst(format!("extractvalue {ll} {v}, {i}"))
            };
            fields.push(self.broadcast(p.ty, &x)?);
        }
        self.pack(ty, &fields)
    }

    pub(super) fn blend(&mut self, ty: TypeId, mask: &str, a: &str, b: &str) -> Result<String> {
        let Some(parts) = self.f.parts(ty)? else {
            let ll = self.wide(ty)?;
            return Ok(self.select(mask, &ll, a, b));
        };
        let mut fields = Vec::new();
        for (i, p) in parts.iter().enumerate() {
            let x = self.part(ty, a, i)?;
            let y = self.part(ty, b, i)?;
            fields.push(self.blend(p.ty, mask, &x, &y)?);
        }
        self.pack(ty, &fields)
    }

    pub(super) fn lane_index(op: &Operand) -> Result<usize> {
        match op {
            Operand::Const(Const::Int { value, .. }) if *value >= 0 => Ok(*value as usize),
            _ => Err(unsupported("nonconstant vector index")),
        }
    }

    pub(super) fn projection(&mut self, ty: TypeId, proj: &Projection) -> Result<(usize, Part)> {
        let i = match proj {
            Projection::Field { index, .. } => *index,
            Projection::Index(index) => Self::lane_index(index)?,
            _ => return Err(unsupported("kernel projection")),
        };
        let part = self
            .f
            .parts(ty)?
            .and_then(|fields| fields.get(i).copied())
            .ok_or_else(|| unsupported("invalid kernel field"))?;
        Ok((i, part))
    }

    /// Compute one address per invocation. GEP without inbounds is defined
    /// even for inactive positions. The mask guards the actual accesses.
    pub(super) fn addresses(&mut self, elem: TypeId, ptr: &str, positions: &str) -> Result<String> {
        let n = self.n;
        let ll = self.f.cg.llvm_ty(elem)?;
        Ok(self.inst(format!(
            "getelementptr {ll}, ptr {ptr}, <{n} x i64> {positions}"
        )))
    }

    pub(super) fn offset(&mut self, base: &str, delta: u64) -> String {
        if delta == 0 {
            return base.into();
        }
        self.inst(format!(
            "getelementptr i8, <{} x ptr> {base}, i64 {delta}",
            self.n
        ))
    }

    /// One masked gather/scatter per scalar component. Never read or write
    /// struct padding, even on a whole-element assignment.
    pub(super) fn transfer(
        &mut self,
        ty: TypeId,
        ptrs: &str,
        mask: &str,
        store: Option<&str>,
    ) -> Result<String> {
        if let Some(parts) = self.f.parts(ty)? {
            let mut fields = Vec::new();
            for (i, p) in parts.iter().enumerate() {
                let addr = self.offset(ptrs, p.offset);
                let val = store.map(|v| self.part(ty, v, i)).transpose()?;
                fields.push(self.transfer(p.ty, &addr, mask, val.as_deref())?);
            }
            return if store.is_some() {
                Ok(String::new())
            } else {
                self.pack(ty, &fields)
            };
        }
        let n = self.n;
        let (scalar, suffix) = self.memory_type(ty)?;
        let ll = format!("<{n} x {scalar}>");
        let ptr = format!("<{n} x ptr>");
        let pred = format!("<{n} x i1>");
        if let Some(v) = store {
            let v = if matches!(self.kind(ty), TyKind::Bool) {
                self.inst(format!("zext {pred} {v} to {ll}"))
            } else {
                v.into()
            };
            let name = format!("llvm.masked.scatter.v{n}{suffix}.v{n}p0");
            self.f
                .cg
                .externs
                .entry(name.clone())
                .or_insert_with(|| format!("declare void @{name}({ll}, {ptr}, {pred})"));
            self.f.emit(format!(
                "call void @{name}({ll} {v}, {ptr} align 1 {ptrs}, {pred} {mask})"
            ));
            Ok(String::new())
        } else {
            let name = format!("llvm.masked.gather.v{n}{suffix}.v{n}p0");
            self.f
                .cg
                .externs
                .entry(name.clone())
                .or_insert_with(|| format!("declare {ll} @{name}({ptr}, {pred}, {ll})"));
            let v = self.inst(format!(
                "call {ll} @{name}({ptr} align 1 {ptrs}, {pred} {mask}, {ll} zeroinitializer)"
            ));
            Ok(self.unpack_load(ty, &ll, v))
        }
    }
}
