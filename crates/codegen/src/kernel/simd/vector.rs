//! Explicit §26 operations inside a kernel. Each source component contains
//! W independent values, so shuffles select components, not batch lanes.
use super::*;

impl Batch<'_, '_, '_> {
    /// Lift an operation on one component to a vector or mask. Scalar
    /// operands (notably the count of a shift) apply to every component.
    pub(super) fn pointwise(
        &mut self,
        dst: TypeId,
        types: &[TypeId],
        args: &[&str],
        mut op: impl FnMut(&mut Self, TypeId, &[TypeId], &[&str]) -> Result<String>,
    ) -> Result<String> {
        let Some(parts) = self.f.parts(dst)? else {
            return op(self, dst, types, args);
        };
        let mut fields = Vec::new();
        for (i, part) in parts.iter().enumerate() {
            let mut values = Vec::new();
            let mut components = Vec::new();
            for (&ty, &v) in types.iter().zip(args) {
                if let Some(src) = self.f.parts(ty)? {
                    components.push(
                        src.get(i)
                            .ok_or_else(|| unsupported("kernel lane mismatch"))?
                            .ty,
                    );
                    values.push(self.part(ty, v, i)?);
                } else {
                    components.push(ty);
                    values.push(v.to_string());
                }
            }
            let operands = values.iter().map(String::as_str).collect::<Vec<_>>();
            fields.push(op(self, part.ty, &components, &operands)?);
        }
        self.pack(dst, &fields)
    }

    pub(super) fn unary(&mut self, op: UnOp, ty: TypeId, v: &str) -> Result<String> {
        let ll = self.wide(ty)?;
        Ok(match op {
            UnOp::Neg if matches!(self.kind(ty), TyKind::Float(_)) => {
                self.inst(format!("fneg {ll} {v}"))
            }
            UnOp::NegWrap | UnOp::Neg => self.inst(format!("sub {ll} zeroinitializer, {v}")),
            UnOp::Not | UnOp::BitNot => {
                let scalar = self.f.cg.llvm_ty(ty)?;
                self.inst(format!("xor {ll} {v}, splat ({scalar} -1)"))
            }
            _ => return Err(unsupported("unary operator")),
        })
    }

    pub(super) fn convert(
        &mut self,
        name: &str,
        src: TypeId,
        dst: TypeId,
        v: &str,
    ) -> Result<String> {
        if src == dst {
            return Ok(v.into());
        }
        if name == "bits" {
            match (self.kind(src), self.kind(dst)) {
                (TyKind::Vector(_, n), TyKind::Vector(_, m)) if n == m => {}
                (TyKind::Int(_) | TyKind::Float(_), TyKind::Int(_) | TyKind::Float(_)) => {}
                _ => {
                    // The layout checker rules out padding and unequal sizes.
                    // Transpose to a local array of W source values, then back
                    // as the destination shape. No user addresses participate.
                    let layout = self.f.cg.layout(src)?;
                    if layout.size == 0 {
                        return Ok("zeroinitializer".into());
                    }
                    let align = layout.align.max(self.f.cg.layout(dst)?.align);
                    let ll = self.f.cg.llvm_ty(src)?;
                    let tmp = self.f.alloca(&format!("[{} x {ll}]", self.n), align);
                    let indices = (0..self.n)
                        .map(|i| format!("i64 {i}"))
                        .collect::<Vec<_>>()
                        .join(", ");
                    let ptrs = self.addresses(src, &tmp, &format!("<{indices}>"))?;
                    self.transfer(src, &ptrs, "splat (i1 true)", Some(v))?;
                    return self.transfer(dst, &ptrs, "splat (i1 true)", None);
                }
            }
        }
        self.pointwise(dst, &[src], &[v], |s, to, t, a| {
            s.f.convert_lanes(name, t[0], to, s.n, a[0])
        })
    }

    pub(super) fn float_op(&mut self, name: &str, ty: TypeId, args: &[&str]) -> Result<String> {
        let TyKind::Float(f) = *self.kind(ty) else {
            return Err(unsupported(format!("@{name}")));
        };
        let op = match name {
            "abs" => "fabs",
            "round" => "roundeven",
            "min" => "minimumnum",
            "max" => "maximumnum",
            op => op,
        };
        let ll = self.wide(ty)?;
        Ok(self.f.numeric_intrinsic(
            &format!("llvm.{op}.v{}{}", self.n, f.name()),
            &ll,
            &ll,
            args,
        ))
    }

    pub(super) fn vector_builtin(
        &mut self,
        name: &str,
        ty: TypeId,
        types: &[TypeId],
        args: &[&str],
        raw: &[BuiltinArg],
    ) -> Result<String> {
        let index = |i: usize| -> Result<usize> {
            let BuiltinArg::Value(op) = &raw[i] else {
                return Err(unsupported("lane operand"));
            };
            Self::lane_index(op)
        };
        match name {
            "any" | "all" | "count" | "first" | "mask_bits" => self.query(name, types[0], args[0]),
            "reduce_add" | "reduce_min" | "reduce_max" | "reduce_and" | "reduce_or" => {
                let op = match name {
                    "reduce_add" => "+",
                    "reduce_min" => "min",
                    "reduce_max" => "max",
                    "reduce_and" => "&",
                    _ => "|",
                };
                let r = self.f.reduction(op, ty)?;
                let TyKind::Vector(_, count) = *self.kind(types[0]) else {
                    return Err(unsupported("non-vector reduction"));
                };
                let mut parts = (0..count as usize)
                    .map(|i| self.part(types[0], args[0], i))
                    .collect::<Result<Vec<_>>>()?;
                // §26.2 pairs opposite halves, including the float case.
                while parts.len() > 1 {
                    let half = parts.len() / 2;
                    for i in 0..half {
                        parts[i] = r.apply(self.f, &parts[i], &parts[i + half], Some(self.n));
                    }
                    parts.truncate(half);
                }
                Ok(parts.remove(0))
            }
            "select" if matches!(self.kind(types[0]), TyKind::Bool) => {
                self.blend(ty, args[0], args[1], args[2])
            }
            "select" | "splat" | "iota" | "insert" | "shuffle" => {
                let TyKind::Vector(l, count) = *self.kind(ty) else {
                    return Err(unsupported("non-vector result"));
                };
                let elem = self.f.cg.lane_ty(l);
                let scalar = self.f.cg.llvm_ty(elem)?;
                let mut fields = Vec::new();
                for i in 0..count as usize {
                    let v = match name {
                        "select" => {
                            let m = self.part(types[0], args[0], i)?;
                            let a = self.part(ty, args[1], i)?;
                            let b = self.part(ty, args[2], i)?;
                            self.blend(elem, &m, &a, &b)?
                        }
                        "splat" => args[0].into(),
                        "iota" => {
                            let suffix = if matches!(l, Lane::Float(_)) {
                                ".0"
                            } else {
                                ""
                            };
                            self.splat(&scalar, &format!("{i}{suffix}"))
                        }
                        "insert" if i == index(1)? => args[2].into(),
                        "insert" => self.part(ty, args[0], i)?,
                        _ => {
                            let TyKind::Vector(_, n) = *self.kind(types[0]) else {
                                return Err(unsupported("shuffle source"));
                            };
                            let k = index(args.len() - count as usize + i)?;
                            self.part(types[0], args[k / n as usize], k % n as usize)?
                        }
                    };
                    fields.push(v);
                }
                self.pack(ty, &fields)
            }
            _ => Err(unsupported(format!("@{name}"))),
        }
    }

    fn query(&mut self, name: &str, ty: TypeId, v: &str) -> Result<String> {
        let TyKind::Mask(count) = *self.kind(ty) else {
            return Err(unsupported("expected mask"));
        };
        let n = self.n;
        let ll = format!("<{n} x i64>");
        let mut out = match name {
            "first" => format!("splat (i64 {count})"),
            "all" => "splat (i1 true)".into(),
            _ => "zeroinitializer".into(),
        };
        for i in (0..count as usize).rev() {
            let bit = self.part(ty, v, i)?;
            out = match name {
                "any" => self.inst(format!("or <{n} x i1> {out}, {bit}")),
                "all" => self.inst(format!("and <{n} x i1> {out}, {bit}")),
                "first" => self.select(&bit, &ll, &format!("splat (i64 {i})"), &out),
                _ => {
                    let weight = if name == "count" { 1 } else { 1u64 << i };
                    let term = self.select(
                        &bit,
                        &ll,
                        &format!("splat (i64 {weight})"),
                        "zeroinitializer",
                    );
                    self.inst(format!("add {ll} {out}, {term}"))
                }
            };
        }
        Ok(out)
    }
}
