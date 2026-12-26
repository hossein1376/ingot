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
    /// Full, tail and indexed vector accesses share a slice descriptor.
    /// All checks are separate CFG statements, including both scatter
    /// checks. The unchecked forms use the very same unaligned access.
    pub(super) fn vector_memory(
        &mut self,
        name: &str,
        args: &[ingot_cfg::BuiltinArg],
        result_ty: TypeId,
    ) -> Result<(String, String), BuildError> {
        use ingot_cfg::BuiltinArg::{Place, Value};
        let (slice, index, store) = match args {
            [Place(s), Value(i)] => (s, i, None),
            [Place(s), Value(i), Value(v)] => (s, i, Some(v)),
            _ => {
                return Err(BuildError::Internal(format!(
                    "invalid operands for @{name}"
                )));
            }
        };
        let ty = match store {
            Some(v) => self.operand_ty(v)?,
            None => self.cg.resolve_ty(result_ty),
        };
        let TyKind::Vector(lane, n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal(format!("expected vector for @{name}")));
        };
        let elem_ty = self.cg.lane_ty(lane);
        let elem = self.cg.llvm_ty(elem_ty)?;
        let ll = self.cg.llvm_ty(ty)?;
        let (ptr, _) = self.slice_ptr(slice)?;
        let indexed = matches!(name, "gather" | "scatter");
        let (pos, pos_ty) = if indexed {
            self.value(index)?
        } else {
            (self.index_i64(index)?, "i64".into())
        };
        let addr = self.fresh_tmp();
        self.emit(format!(
            "{addr} = getelementptr {elem}, ptr {ptr}, {pos_ty} {pos}"
        ));

        let pred = format!("<{n} x i1>");
        let suffix = match lane {
            Lane::Int(_) => elem,
            Lane::Float(f) => f.name().into(),
        };
        let masked = if indexed {
            // GEP sign-extends i32 indices. T14 already rejected negative
            // lanes and T15 proved all scatter destinations disjoint.
            Some((
                format!("{name}.v{n}{suffix}.v{n}p0"),
                format!("<{n} x ptr>"),
                "splat (i1 true)".into(),
            ))
        } else if name.ends_with("_tail") {
            // Inactive lanes do not touch memory, even when the starting
            // address is one past the last element.
            let active = format!("llvm.get.active.lane.mask.v{n}i1.i64");
            self.cg
                .externs
                .entry(active.clone())
                .or_insert_with(|| format!("declare {pred} @{active}(i64, i64)"));
            let len = self.container_len(slice)?;
            let mask = self.fresh_tmp();
            self.emit(format!(
                "{mask} = call {pred} @{active}(i64 {pos}, i64 {len})"
            ));
            let op = if store.is_some() { "store" } else { "load" };
            Some((format!("{op}.v{n}{suffix}.p0"), "ptr".into(), mask))
        } else {
            None
        };
        if let Some(value) = store {
            let (v, _) = self.value(value)?;
            if let Some((op, ptr_ty, mask)) = masked {
                let op = format!("llvm.masked.{op}");
                self.cg
                    .externs
                    .entry(op.clone())
                    .or_insert_with(|| format!("declare void @{op}({ll}, {ptr_ty}, {pred})"));
                self.emit(format!(
                    "call void @{op}({ll} {v}, {ptr_ty} align 1 {addr}, {pred} {mask})"
                ));
            } else {
                self.emit(format!("store {ll} {v}, ptr {addr}, align 1"));
            }
            return Ok(("zeroinitializer".into(), "{}".into()));
        }
        let out = self.fresh_tmp();
        if let Some((op, ptr_ty, mask)) = masked {
            let op = format!("llvm.masked.{op}");
            self.cg
                .externs
                .entry(op.clone())
                .or_insert_with(|| format!("declare {ll} @{op}({ptr_ty}, {pred}, {ll})"));
            self.emit(format!("{out} = call {ll} @{op}({ptr_ty} align 1 {addr}, {pred} {mask}, {ll} zeroinitializer)"));
        } else {
            self.emit(format!("{out} = load {ll}, ptr {addr}, align 1"));
        }
        Ok((out, ll))
    }

    pub(super) fn guard_vector_bounds(
        &mut self,
        bad: &str,
        at: Span,
        index: String,
        len: String,
    ) -> Result<(), BuildError> {
        self.guard(
            bad,
            Trap::T14,
            b"vector access at \x01 out of bounds for length \x02",
            at,
            &[index, len],
        )
    }

    /// Compare each lane to every earlier lane. The left edge of a
    /// shifted copy is filled with -1, impossible after T14. Mark the
    /// later occurrence so the lowest marked lane diagnoses T15.
    fn repeated_lanes(&mut self, indices: &str, ll: &str, i: IntTy, n: u32) -> String {
        let mut repeated = "zeroinitializer".to_string();
        for distance in 1..n {
            let lanes = (0..n)
                .map(|k| format!("i32 {}", k.checked_sub(distance).unwrap_or(n)))
                .collect::<Vec<_>>()
                .join(", ");
            let earlier = self.fresh_tmp();
            let equal = self.fresh_tmp();
            let union = self.fresh_tmp();
            self.emit(format!(
                "{earlier} = shufflevector {ll} {indices}, {ll} splat (i{} -1), <{n} x i32> <{lanes}>",
                i.bits()
            ));
            self.emit(format!("{equal} = icmp eq {ll} {indices}, {earlier}"));
            self.emit(format!("{union} = or <{n} x i1> {repeated}, {equal}"));
            repeated = union;
        }
        repeated
    }

    pub(super) fn indexed_check(&mut self, check: &Check, at: Span) -> Result<(), BuildError> {
        let (Some(slice), [index]) = (&check.place, check.operands.as_slice()) else {
            return Err(BuildError::Internal(
                "missing indexed access operands".into(),
            ));
        };
        let ty = self.operand_ty(index)?;
        let TyKind::Vector(Lane::Int(i), n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal("expected vector indices".into()));
        };
        let (indices, ll) = self.value(index)?;
        let wide = format!("<{n} x i64>");
        let ix = if i == IntTy::I32 {
            let tmp = self.fresh_tmp();
            self.emit(format!("{tmp} = sext {ll} {indices} to {wide}"));
            tmp
        } else {
            indices.clone()
        };
        let pred = format!("<{n} x i1>");
        let (invalid, len) = if check.kind == CheckKind::Gather {
            let size = self.container_len(slice)?;
            let lengths = self.splat(&wide, n, "i64", &size);
            // One unsigned comparison catches negative and past-end indices.
            let bad = self.fresh_tmp();
            self.emit(format!("{bad} = icmp uge {wide} {ix}, {lengths}"));
            (bad, Some(size))
        } else {
            (self.repeated_lanes(&indices, &ll, i, n), None)
        };
        let bits = self.fresh_tmp();
        let bad = self.fresh_tmp();
        self.emit(format!("{bits} = bitcast {pred} {invalid} to i{n}"));
        self.emit(format!("{bad} = icmp ne i{n} {bits}, 0"));
        // Keep the extraction in range on the nontrapping path too.
        let safe = self.fresh_tmp();
        self.emit(format!("{safe} = select i1 {bad}, i{n} {bits}, i{n} 1"));
        let (first, _) = self.query_bits("first", n, safe)?;
        let value = self.fresh_tmp();
        self.emit(format!("{value} = extractelement {wide} {ix}, i64 {first}"));
        if let Some(len) = len {
            self.guard_vector_bounds(&bad, at, value, len)
        } else {
            self.guard(
                &bad,
                Trap::T15,
                b"scatter index \x01 occurs twice",
                at,
                &[value],
            )
        }
    }

    pub(super) fn vector_insert(
        &mut self,
        vector: &Operand,
        index: &Operand,
        lane: &Operand,
    ) -> Result<(String, String), BuildError> {
        let (v, ll) = self.value(vector)?;
        let index = self.index_i64(index)?;
        let (x, elem) = self.value(lane)?;
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = insertelement {ll} {v}, {elem} {x}, i64 {index}"
        ));
        Ok((out, ll))
    }

    pub(super) fn vector_iota(&mut self, ty: TypeId) -> Result<(String, String), BuildError> {
        let ty = self.cg.resolve_ty(ty);
        let TyKind::Vector(lane, n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal("expected vector for @iota".into()));
        };
        let lane_ty = self.cg.lane_ty(lane);
        let elem = self.cg.llvm_ty(lane_ty)?;
        // All fixed-width lane numbers are exactly representable even in f32.
        let suffix = if matches!(lane, Lane::Float(_)) {
            ".0"
        } else {
            ""
        };
        let values = (0..n)
            .map(|k| format!("{elem} {k}{suffix}"))
            .collect::<Vec<_>>()
            .join(", ");
        Ok((format!("<{values}>"), self.cg.llvm_ty(ty)?))
    }

    pub(super) fn select_value(
        &mut self,
        cond: &Operand,
        yes: &Operand,
        no: &Operand,
    ) -> Result<(String, String), BuildError> {
        // CFG argument snapshots establish eager left-to-right evaluation.
        let cond_ty = self.operand_ty(cond)?;
        let (mut predicate, mut pred_ll) = self.value(cond)?;
        if let TyKind::Mask(n) = *self.cg.program.decls.types.kind(cond_ty) {
            predicate = self.predicate(&predicate, n);
            pred_ll = format!("<{n} x i1>");
        }
        let (a, ll) = self.value(yes)?;
        let (b, _) = self.value(no)?;
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = select {pred_ll} {predicate}, {ll} {a}, {ll} {b}"
        ));
        Ok((out, ll))
    }

    fn permute(
        &mut self,
        ll: &str,
        a: &str,
        b: &str,
        indices: impl Iterator<Item = impl std::fmt::Display>,
    ) -> String {
        let mask = indices.map(|k| format!("i32 {k}")).collect::<Vec<_>>();
        let n = mask.len();
        let mask = mask.join(", ");
        let out = self.fresh_tmp();
        self.emit(format!(
            "{out} = shufflevector {ll} {a}, {ll} {b}, <{n} x i32> <{mask}>"
        ));
        out
    }

    pub(super) fn vector_shuffle(
        &mut self,
        ty: TypeId,
        args: &[ingot_cfg::BuiltinArg],
    ) -> Result<(String, String), BuildError> {
        use ingot_cfg::BuiltinArg::Value;
        let ty = self.cg.resolve_ty(ty);
        let TyKind::Vector(_, n) = *self.cg.program.decls.types.kind(ty) else {
            return Err(BuildError::Internal("expected vector for @shuffle".into()));
        };
        let (inputs, indices) = args.split_at(args.len().saturating_sub(n as usize));
        let (a, b) = match inputs {
            [Value(a)] => (a, None),
            [Value(a), Value(b)] => (a, Some(b)),
            _ => return Err(BuildError::Internal("invalid @shuffle inputs".into())),
        };
        let (a, ll) = self.value(a)?;
        let b = if let Some(b) = b {
            self.value(b)?.0
        } else {
            "poison".into()
        };
        let mut lanes = Vec::new();
        for index in indices {
            let Value(Operand::Const(k)) = index else {
                return Err(BuildError::Internal("nonconstant @shuffle index".into()));
            };
            lanes.push(self.constant(k)?.0);
        }
        Ok((
            self.permute(&ll, &a, &b, lanes.into_iter()),
            self.cg.llvm_ty(ty)?,
        ))
    }

    /// Split a byte vector into NEON registers without assuming any alignment.
    fn byte_parts(&mut self, op: &Operand) -> Result<Vec<String>, BuildError> {
        let ty = self.operand_ty(op)?;
        let TyKind::Vector(Lane::Int(IntTy::U8), n @ (16 | 32 | 64)) =
            *self.cg.program.decls.types.kind(ty)
        else {
            return Err(BuildError::Internal(
                "expected a byte vector for @lookup".into(),
            ));
        };
        let (v, ll) = self.value(op)?;
        if n == 16 {
            return Ok(vec![v]);
        }
        Ok((0..n)
            .step_by(16)
            .map(|i| self.permute(&ll, &v, "poison", i..i + 16))
            .collect())
    }

    pub(super) fn vector_lookup(
        &mut self,
        table: &Operand,
        idx: &Operand,
    ) -> Result<(String, String), BuildError> {
        match self.cg.target {
            llvm::NativeTarget::DarwinArm64(_) => self.neon_lookup(table, idx),
            llvm::NativeTarget::LinuxAmd64(_) => self.portable_lookup(table, idx),
        }
    }

    /// No target instruction required. Mask the index before extraction
    /// (even out-of-range lanes must never produce poison), then select zero.
    fn portable_lookup(
        &mut self,
        table: &Operand,
        idx: &Operand,
    ) -> Result<(String, String), BuildError> {
        let table_ty = self.operand_ty(table)?;
        let idx_ty = self.operand_ty(idx)?;
        let types = &self.cg.program.decls.types;
        let (TyKind::Vector(_, size), TyKind::Vector(_, count)) =
            (types.kind(table_ty), types.kind(idx_ty))
        else {
            return Err(BuildError::Internal(
                "expected byte vectors for @lookup".into(),
            ));
        };
        let (size, count) = (*size, *count);
        let (bytes, table_ll) = self.value(table)?;
        let (indices, ll) = self.value(idx)?;
        let mut out = "poison".to_string();
        for lane in 0..count {
            let index = self.fresh_tmp();
            let valid = self.fresh_tmp();
            let pos = self.fresh_tmp();
            let byte = self.fresh_tmp();
            let value = self.fresh_tmp();
            let next = self.fresh_tmp();
            self.emit(format!(
                "{index} = extractelement {ll} {indices}, i32 {lane}"
            ));
            self.emit(format!("{valid} = icmp ult i8 {index}, {size}"));
            self.emit(format!("{pos} = and i8 {index}, {}", size - 1));
            self.emit(format!(
                "{byte} = extractelement {table_ll} {bytes}, i8 {pos}"
            ));
            self.emit(format!("{value} = select i1 {valid}, i8 {byte}, i8 0"));
            self.emit(format!(
                "{next} = insertelement {ll} {out}, i8 {value}, i32 {lane}"
            ));
            out = next;
        }
        Ok((out, ll))
    }

    fn neon_lookup(
        &mut self,
        table: &Operand,
        idx: &Operand,
    ) -> Result<(String, String), BuildError> {
        // Each TBL takes the entire table, selecting zero for byte
        // indices outside it. Only the output is grouped by index chunks.
        let table = self.byte_parts(table)?;
        let mut groups = self.byte_parts(idx)?;
        let op = format!("llvm.aarch64.neon.tbl{}.v16i8", table.len());
        let mut ll = "<16 x i8>".to_string();
        for indices in &mut groups {
            let mut args = table.iter().map(String::as_str).collect::<Vec<_>>();
            args.push(indices);
            *indices = self.numeric_intrinsic(&op, &ll, &ll, &args);
        }
        let mut width = 16;
        while groups.len() > 1 {
            width *= 2;
            groups = groups
                .as_chunks::<2>()
                .0
                .iter()
                .map(|[a, b]| self.permute(&ll, a, b, 0..width))
                .collect();
            ll = format!("<{width} x i8>");
        }
        Ok((groups.remove(0), ll))
    }

    /// Shared between explicitly typed vectors and scalar lanes widened
    /// for a kernel batch. The caller checks lane counts and legal types.
    pub(super) fn convert_lanes(
        &mut self,
        name: &str,
        from: TypeId,
        to: TypeId,
        n: u32,
        v: &str,
    ) -> Result<String, BuildError> {
        let src = format!("<{n} x {}>", self.cg.llvm_ty(from)?);
        let dst = format!("<{n} x {}>", self.cg.llvm_ty(to)?);
        let mut value = v.to_string();
        if name == "sat" {
            let TyKind::Int(target) = *self.cg.program.decls.types.kind(to) else {
                return self.cg.ni("@sat destination");
            };
            match *self.cg.program.decls.types.kind(from) {
                TyKind::Float(f) => {
                    // Unlike fptosi/fptoui, defined on NaN and infinities,
                    // including in inactive lanes of a kernel batch.
                    let op = if target.signed() { "fptosi" } else { "fptoui" };
                    let intrinsic =
                        format!("llvm.{op}.sat.v{n}i{}.v{n}{}", target.bits(), f.name());
                    return Ok(self.numeric_intrinsic(&intrinsic, &dst, &src, &[v]));
                }
                TyKind::Int(i) => {
                    // Clamp in the source width before extending/truncating.
                    // A lower bound is needed only for signed inputs.
                    let scalar = format!("i{}", i.bits());
                    if target.min() > i.min() {
                        let low = format!("splat ({scalar} {})", target.min());
                        value = self.numeric_intrinsic(
                            &format!("llvm.smax.v{n}{scalar}"),
                            &src,
                            &src,
                            &[&value, &low],
                        );
                    }
                    if target.max() < i.max() {
                        let high = format!("splat ({scalar} {})", target.max());
                        let op = if i.signed() { "smin" } else { "umin" };
                        value = self.numeric_intrinsic(
                            &format!("llvm.{op}.v{n}{scalar}"),
                            &src,
                            &src,
                            &[&value, &high],
                        );
                    }
                }
                _ => return self.cg.ni("@sat source"),
            }
        }
        if src == dst {
            return Ok(value);
        }
        let types = &self.cg.program.decls.types;
        let op = match (types.kind(from), types.kind(to)) {
            (TyKind::Bool, TyKind::Int(_)) => "zext",
            _ if name == "bits" => "bitcast",
            (TyKind::Int(a), TyKind::Int(b)) if a.bits() > b.bits() => "trunc",
            (TyKind::Int(a), TyKind::Int(_)) if a.signed() => "sext",
            (TyKind::Int(_), TyKind::Int(_)) => "zext",
            (TyKind::Int(a), TyKind::Float(_)) if a.signed() => "sitofp",
            (TyKind::Int(_), TyKind::Float(_)) => "uitofp",
            (TyKind::Float(FloatTy::F32), TyKind::Float(FloatTy::F64)) => "fpext",
            (TyKind::Float(FloatTy::F64), TyKind::Float(FloatTy::F32)) => "fptrunc",
            _ => return self.cg.ni("vector cast"),
        };
        let out = self.fresh_tmp();
        self.emit(format!("{out} = {op} {src} {value} to {dst}"));
        Ok(out)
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
        self.query_bits(name, n, bits)
    }

    fn query_bits(
        &mut self,
        name: &str,
        n: u32,
        bits: String,
    ) -> Result<(String, String), BuildError> {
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
