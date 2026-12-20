//! Fixed-width SIMD. LLVM legalizes wide vectors for the selected target.
//! A stored mask contains N bytes, each 0 or 1 (§25). Predicate operations
//! instead use N bits, with conversions at the boundaries.
use super::*;

impl Codegen<'_> {
    pub(super) fn lane_ty(&mut self, lane: Lane) -> TypeId {
        self.program.decls.types.intern(match lane {
            Lane::Int(i) => TyKind::Int(i),
            Lane::Float(f) => TyKind::Float(f),
        })
    }
}

impl FnGen<'_, '_> {
    pub(super) fn vector_load(
        &mut self,
        args: &[ingot_cfg::BuiltinArg],
        ty: TypeId,
        tail: bool,
    ) -> Result<(String, String), BuildError> {
        use ingot_cfg::BuiltinArg;
        let [BuiltinArg::Place(slice), BuiltinArg::Value(index)] = args else {
            return Err(BuildError::Internal(
                "expected slice and index for @load".into(),
            ));
        };
        let slice_ty = self.place_type(slice)?;
        let TyKind::Slice(_, elem) = *self.cg.program.decls.types.kind(slice_ty) else {
            return Err(BuildError::Internal("expected slice for @load".into()));
        };
        // Bounds are handled only by the CFG check, which may have been
        // proved redundant. The element offset need not be vector-aligned.
        let elem = self.cg.llvm_ty(elem)?;
        let (ptr, _) = self.slice_ptr(slice)?;
        let index = self.index_i64(index)?;
        let ll = self.cg.llvm_ty(ty)?;
        let addr = self.fresh_tmp();
        let out = self.fresh_tmp();
        self.emit(format!(
            "{addr} = getelementptr {elem}, ptr {ptr}, i64 {index}"
        ));
        if tail {
            // T14 guarantees index <= len. The inactive lanes of masked.load
            // do not access memory, even when addr is one past the last lane.
            let ty = self.cg.resolve_ty(ty);
            let TyKind::Vector(lane, n) = *self.cg.program.decls.types.kind(ty) else {
                return Err(BuildError::Internal(
                    "expected vector for @load_tail".into(),
                ));
            };
            let suffix = match lane {
                Lane::Int(i) => format!("i{}", i.bits()),
                Lane::Float(f) => f.name().into(),
            };
            let active = format!("llvm.get.active.lane.mask.v{n}i1.i64");
            let masked = format!("llvm.masked.load.v{n}{suffix}.p0");
            let pred = format!("<{n} x i1>");
            self.cg
                .externs
                .entry(active.clone())
                .or_insert_with(|| format!("declare {pred} @{active}(i64, i64)"));
            self.cg
                .externs
                .entry(masked.clone())
                .or_insert_with(|| format!("declare {ll} @{masked}(ptr, {pred}, {ll})"));
            let len = self.container_len(slice)?;
            let mask = self.fresh_tmp();
            self.emit(format!(
                "{mask} = call {pred} @{active}(i64 {index}, i64 {len})"
            ));
            self.emit(format!(
                "{out} = call {ll} @{masked}(ptr align 1 {addr}, {pred} {mask}, {ll} zeroinitializer)"
            ));
        } else {
            self.emit(format!("{out} = load {ll}, ptr {addr}, align 1"));
        }
        Ok((out, ll))
    }

    pub(super) fn vector_splat(
        &mut self,
        ty: TypeId,
        operand: &Operand,
    ) -> Result<(String, String), BuildError> {
        let ty = self.cg.resolve_ty(ty);
        let TyKind::Vector(_, lanes) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal("expected vector for @splat".into()));
        };
        let (v, scalar) = self.value(operand)?;
        let ll = self.cg.llvm_ty(ty)?;
        let out = self.splat(&ll, lanes, &scalar, &v);
        Ok((out, ll))
    }

    pub(super) fn splat(&mut self, ll: &str, lanes: u32, scalar: &str, v: &str) -> String {
        let first = self.fresh_tmp();
        let out = self.fresh_tmp();
        self.emit(format!(
            "{first} = insertelement {ll} poison, {scalar} {v}, i32 0"
        ));
        self.emit(format!(
            "{out} = shufflevector {ll} {first}, {ll} poison, <{lanes} x i32> zeroinitializer"
        ));
        out
    }

    pub(super) fn vector_reduce(
        &mut self,
        name: &str,
        operand: &Operand,
    ) -> Result<(String, String), BuildError> {
        let ty = self.operand_ty(operand)?;
        let TyKind::Vector(lane, n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal(format!("expected vector for @{name}")));
        };
        let elem_ty = self.cg.lane_ty(lane);
        let elem = self.cg.llvm_ty(elem_ty)?;
        let (v, ll) = self.value(operand)?;
        let out = match lane {
            Lane::Int(i) => {
                // LLVM vector.reduce.add wraps in the lane width (§26.2).
                let op = match name {
                    "reduce_add" => "add",
                    "reduce_and" => "and",
                    "reduce_or" => "or",
                    "reduce_min" if i.signed() => "smin",
                    "reduce_min" => "umin",
                    "reduce_max" if i.signed() => "smax",
                    "reduce_max" => "umax",
                    _ => unreachable!(),
                };
                let intrinsic = format!("llvm.vector.reduce.{op}.v{n}{elem}");
                self.numeric_intrinsic(&intrinsic, &elem, &ll, &[&v])
            }
            Lane::Float(f) => self.float_reduce(name, f, n, &elem, v),
        };
        Ok((out, elem))
    }

    // §26.2 requires pairing i with i+N/2, without reassociation or a
    // synthetic zero operand (which would also change the sign of -0).
    fn float_reduce(
        &mut self,
        name: &str,
        f: FloatTy,
        mut n: u32,
        elem: &str,
        mut v: String,
    ) -> String {
        while n > 1 {
            let half = n / 2;
            let ty = format!("<{n} x {elem}>");
            let mut shuffle = |start| {
                let lanes = (start..start + half)
                    .map(|i| format!("i32 {i}"))
                    .collect::<Vec<_>>()
                    .join(", ");
                let out = self.fresh_tmp();
                self.emit(format!(
                    "{out} = shufflevector {ty} {v}, {ty} poison, <{half} x i32> <{lanes}>"
                ));
                out
            };
            let a = shuffle(0);
            let b = shuffle(half);
            let ll = format!("<{half} x {elem}>");
            v = if name == "reduce_add" {
                let out = self.fresh_tmp();
                self.emit(format!("{out} = fadd {ll} {a}, {b}"));
                out
            } else {
                let op = if name == "reduce_min" {
                    "minimumnum"
                } else {
                    "maximumnum"
                };
                let intrinsic = format!("llvm.{op}.v{half}{}", f.name());
                self.numeric_intrinsic(&intrinsic, &ll, &ll, &[&a, &b])
            };
            n = half;
        }
        let out = self.fresh_tmp();
        self.emit(format!("{out} = extractelement <1 x {elem}> {v}, i32 0"));
        out
    }

    pub(super) fn vector_lane(
        &mut self,
        base: &Place,
        ty: TypeId,
        index: &Operand,
        lane_ty: TypeId,
    ) -> Result<(String, String), BuildError> {
        // The lane index was checked by sema or at generic instantiation.
        let addr = self.place_addr(base)?;
        let index = self.index_i64(index)?;
        let ll = self.cg.llvm_ty(ty)?;
        let vector = self.fresh_tmp();
        let out = self.fresh_tmp();
        self.emit(format!("{vector} = load {ll}, ptr {addr}"));
        self.emit(format!("{out} = extractelement {ll} {vector}, i64 {index}"));
        Ok((out, self.cg.llvm_ty(lane_ty)?))
    }

    pub(super) fn mask_bytes(&mut self, predicate: &str, lanes: u32) -> (String, String) {
        let out = self.fresh_tmp();
        let ll = format!("<{lanes} x i8>");
        self.emit(format!("{out} = zext <{lanes} x i1> {predicate} to {ll}"));
        (out, ll)
    }

    fn predicate(&mut self, value: &str, lanes: u32) -> String {
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = trunc <{lanes} x i8> {value} to <{lanes} x i1>"
        ));
        out
    }

    pub(super) fn mask_binary(
        &mut self,
        op: BinOp,
        a: &str,
        b: &str,
        lanes: u32,
    ) -> Result<(String, String), BuildError> {
        let opcode = match op {
            BinOp::BitAnd => "and",
            BinOp::BitOr => "or",
            BinOp::BitXor => "xor",
            _ => return self.cg.ni("this mask operation (B4)"),
        };
        let a = self.predicate(a, lanes);
        let b = self.predicate(b, lanes);
        let out = self.fresh_tmp();
        self.emit(format!("{out} = {opcode} <{lanes} x i1> {a}, {b}"));
        Ok(self.mask_bytes(&out, lanes))
    }

    pub(super) fn mask_query(
        &mut self,
        name: &str,
        mask: &Operand,
    ) -> Result<(String, String), BuildError> {
        let ty = self.operand_ty(mask)?;
        let TyKind::Mask(n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal(format!("expected mask for @{name}")));
        };
        let (v, _) = self.value(mask)?;
        let predicate = self.predicate(&v, n);
        // Both targets are little endian, so lane zero becomes the low bit.
        let bits = self.fresh_tmp();
        self.emit(format!("{bits} = bitcast <{n} x i1> {predicate} to i{n}"));
        let value = match name {
            "any" | "all" => {
                let out = self.fresh_tmp();
                let (pred, constant) = if name == "any" {
                    ("ne", "0")
                } else {
                    ("eq", "-1")
                };
                self.emit(format!("{out} = icmp {pred} i{n} {bits}, {constant}"));
                return Ok((out, "i1".into()));
            }
            "count" | "first" => {
                let (op, param, arg) = if name == "count" {
                    ("ctpop", "", "")
                } else {
                    // Zero input has a defined count of N trailing zeroes.
                    ("cttz", ", i1 immarg", ", i1 false")
                };
                let intrinsic = format!("llvm.{op}.i{n}");
                self.cg.externs.entry(intrinsic.clone()).or_insert_with(|| {
                    format!("declare i{n} @{intrinsic}(i{n}{param}) nounwind readnone")
                });
                let out = self.fresh_tmp();
                self.emit(format!("{out} = call i{n} @{intrinsic}(i{n} {bits}{arg})"));
                out
            }
            "mask_bits" => bits,
            _ => unreachable!(),
        };
        if n == 64 {
            return Ok((value, "i64".into()));
        }
        let wide = self.fresh_tmp();
        self.emit(format!("{wide} = zext i{n} {value} to i64"));
        Ok((wide, "i64".into()))
    }
}
