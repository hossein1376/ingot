//! §27 dispatch. The checked CFG is the per-index kernel body, including
//! ordinary control flow and calls to checked helpers. Its caller owns the
//! one-time domain check, argument snapshots, iteration and reduction.
use super::*;

mod parallel;
mod simd;

struct KernelPlan<'a> {
    kernel: InstanceKey,
    params: Vec<TypeId>,
    args: Vec<Operand>,
    lo: &'a Operand,
    hi: &'a Operand,
    reduction: Option<Reduction>,
    dest: Option<&'a Place>,
    next: Block,
}

struct Reduction {
    ty: TypeId,
    ll: String,
    identity: String,
    combine: Combine,
    float: bool,
    // Each component of a vector reduction is one scalar fold across
    // the W invocations in a SIMD batch.
    component: Option<(u32, Box<Reduction>)>,
}

enum Combine {
    Binary(&'static str),
    Intrinsic(String),
}

impl Reduction {
    /// Use the same operation inside a SIMD batch and across scalar results.
    fn apply(&self, f: &mut FnGen<'_, '_>, a: &str, b: &str, lanes: Option<u32>) -> String {
        let ll = match lanes {
            Some(n) => format!("<{n} x {}>", self.ll),
            None => self.ll.clone(),
        };
        match &self.combine {
            Combine::Binary(op) => {
                let out = f.fresh_tmp();
                f.emit(format!("{out} = {op} {ll} {a}, {b}"));
                out
            }
            Combine::Intrinsic(name) => {
                let name = if let Some(n) = lanes {
                    let (base, suffix) = name.rsplit_once('.').unwrap();
                    format!("{base}.v{n}{suffix}")
                } else {
                    name.clone()
                };
                f.numeric_intrinsic(&name, &ll, &ll, &[a, b])
            }
        }
    }
}

impl FnGen<'_, '_> {
    /// The snapshots here are the same descriptors passed to the body. Check
    /// the signed domain first, then every buffer in argument order, including
    /// on empty ranges and even if the body never reads a particular input.
    pub(super) fn dispatch_cover(&mut self, check: &Check, at: Span) -> Result<(), BuildError> {
        let (Some(lo), Some(hi)) = (&check.lo, &check.hi) else {
            return Err(BuildError::Internal("a dispatch without a domain".into()));
        };
        let lo = self.index_i64(lo)?;
        let hi = self.index_i64(hi)?;
        // Unsigned lo > hi catches a negative lo for valid hi. The second
        // comparison rejects both negative hi and endpoints above i32::MAX.
        let reversed = self.fresh_tmp();
        let outside = self.fresh_tmp();
        let bad = self.fresh_tmp();
        self.emit(format!("{reversed} = icmp ugt i64 {lo}, {hi}"));
        self.emit(format!("{outside} = icmp ugt i64 {hi}, 2147483647"));
        self.emit(format!("{bad} = or i1 {reversed}, {outside}"));
        self.guard(
            &bad,
            Trap::T16,
            b"dispatch range \x01..\x02 is outside 0..2147483647",
            at,
            &[lo.clone(), hi.clone()],
        )?;
        for place in &check.places {
            let len = self.container_len(place)?;
            let short = self.fresh_tmp();
            self.emit(format!("{short} = icmp ugt i64 {hi}, {len}"));
            self.guard(
                &short,
                Trap::T16,
                b"dispatch range \x01..\x02 exceeds a buffer of length \x03",
                at,
                &[lo.clone(), hi.clone(), len],
            )?;
        }
        Ok(())
    }

    pub(super) fn dispatch(&mut self, term: &Terminator) -> Result<(), BuildError> {
        let Terminator::Dispatch {
            kernel,
            executor,
            args,
            lo,
            hi,
            dest,
            next,
            ..
        } = term
        else {
            unreachable!()
        };
        // Resolve the executor per instance, including a generic E: Executor.
        let ty = self.operand_ty(executor)?;
        let sema = self.cg.program.sema;
        let TyKind::Adt(def, _) = *self.cg.program.decls.types.kind(ty) else {
            return self.cg.ni("dispatch on this executor");
        };
        let exec = sema.def(def);
        if sema.module(exec.module).path != "std.exec" {
            return self.cg.ni("dispatch on this executor");
        }
        let sig = self
            .cg
            .program
            .decls
            .fn_sig(*kernel)
            .ok_or_else(|| BuildError::Internal("missing kernel signature".into()))?;
        let ret = sig.ret;
        let op = sig.reduce.clone();
        let params = sig.params.iter().skip(1).map(|p| p.ty).collect();
        let plan = KernelPlan {
            // Kernels have no type parameters (§27.1).
            kernel: InstanceKey {
                owner: *kernel,
                body: InstanceBody::Item,
                subst: Subst::new(),
            },
            params,
            args: args.iter().map(|a| a.value.clone()).collect(),
            lo,
            hi,
            reduction: op.map(|op| self.reduction(&op, ret)).transpose()?,
            dest: dest.as_ref(),
            next: *next,
        };
        let (executor, generated) = match exec.name.as_str() {
            "Seq" => return self.dispatch_seq(&plan),
            "Simd" => ("simd", self.dispatch_simd(&plan)),
            "Par" => ("par", self.dispatch_par(&plan)),
            _ => return self.cg.ni("dispatch on this executor"),
        };
        generated.map_err(|e| match e {
            BuildError::NotImplemented(what) => {
                BuildError::NotImplemented(format!("dispatch on exec.{executor}: {what}"))
            }
            other => other,
        })
    }

    fn dispatch_seq(&mut self, plan: &KernelPlan<'_>) -> Result<(), BuildError> {
        let callee = global_ref(
            self.cg
                .symbols
                .get(&plan.kernel)
                .ok_or_else(|| BuildError::Internal("missing kernel instance".into()))?,
        );
        let lo = self.index_i64(plan.lo)?;
        let hi = self.index_i64(plan.hi)?;
        // Pack uniforms and slices once, outside the loop. The first ABI
        // argument, added inside the body, is the absolute i32 position.
        let (types, values) = self.lower_call_args(&plan.params, &plan.args)?;
        let mut args = String::new();
        for (ty, v) in types.iter().zip(values) {
            args.push_str(&format!(", {ty} {v}"));
        }
        let entry = self.blocks[self.cur].label.clone();
        let head = self.fresh_label("seq.head");
        let body = self.fresh_label("seq.body");
        let exit = self.fresh_label("seq.exit");
        let i = self.fresh_tmp();
        let next = self.fresh_tmp();
        let acc = self.fresh_tmp();
        self.emit(format!("br label %{head}"));
        let head_block = self.new_block(head.clone());
        // Emit the body first so the loop header can use the names of
        // the computed back-edge values directly in its phi nodes.
        self.cur = self.new_block(body.clone());
        let pos = self.fresh_tmp();
        self.emit(format!("{pos} = trunc i64 {i} to i32"));
        let updated = if let Some(r) = &plan.reduction {
            let value = self.fresh_tmp();
            let ll = &r.ll;
            self.emit(format!("{value} = call {ll} {callee}(i32 {pos}{args})"));
            let combined = r.apply(self, &acc, &value, None);
            // The empty identity must not affect a nonempty floating fold:
            // adding +0 loses -0, and min/max of only NaNs must stay NaN.
            if r.float {
                let first = self.fresh_tmp();
                let updated = self.fresh_tmp();
                self.emit(format!("{first} = icmp eq i64 {i}, {lo}"));
                self.emit(format!(
                    "{updated} = select i1 {first}, {ll} {value}, {ll} {combined}"
                ));
                Some(updated)
            } else {
                Some(combined)
            }
        } else {
            self.emit(format!("call void {callee}(i32 {pos}{args})"));
            None
        };
        self.emit(format!("{next} = add i64 {i}, 1"));
        self.emit(format!("br label %{head}"));
        self.cur = head_block;
        self.emit(format!(
            "{i} = phi i64 [ {lo}, %{entry} ], [ {next}, %{body} ]"
        ));
        if let (Some(r), Some(updated)) = (&plan.reduction, updated) {
            self.emit(format!(
                "{acc} = phi {} [ {}, %{entry} ], [ {updated}, %{body} ]",
                r.ll, r.identity
            ));
        }
        let more = self.fresh_tmp();
        self.emit(format!("{more} = icmp ult i64 {i}, {hi}"));
        self.emit(format!("br i1 {more}, label %{body}, label %{exit}"));
        self.cur = self.new_block(exit);
        if let (Some(r), Some(dest)) = (&plan.reduction, plan.dest) {
            let addr = self.place_addr(dest)?;
            self.emit(format!("store {} {acc}, ptr {addr}", r.ll));
        }
        self.emit(format!("br label %{}", self.label_of(plan.next)));
        Ok(())
    }

    fn reduction(&mut self, op: &str, ty: TypeId) -> Result<Reduction, BuildError> {
        let ll = self.cg.llvm_ty(ty)?;
        let (lane, lanes) = match *self.cg.program.decls.types.kind(ty) {
            TyKind::Int(i) => (Some(Lane::Int(i)), None),
            TyKind::Float(f) => (Some(Lane::Float(f)), None),
            TyKind::Bool => (None, None),
            TyKind::Vector(lane, n) => (Some(lane), Some(n)),
            TyKind::Mask(n) => (None, Some(n)),
            _ => return self.cg.ni("this kernel reduction type"),
        };
        let float = matches!(lane, Some(Lane::Float(_)));
        let scalar = match lane {
            Some(Lane::Int(i)) => format!("i{}", i.bits()),
            Some(Lane::Float(FloatTy::F32)) => "float".to_string(),
            Some(Lane::Float(FloatTy::F64)) => "double".to_string(),
            None if lanes.is_some() => "i8".to_string(),
            None => "i1".to_string(),
        };
        let (identity, combine) = match op {
            "+" if float => ("0.0".into(), Combine::Binary("fadd")),
            "*" if float => ("1.0".into(), Combine::Binary("fmul")),
            "+" => ("0".into(), Combine::Binary("add")),
            "*" => ("1".into(), Combine::Binary("mul")),
            "&" => (
                if lane.is_some() { "-1" } else { "1" }.into(),
                Combine::Binary("and"),
            ),
            "|" => ("0".into(), Combine::Binary("or")),
            "^" => ("0".into(), Combine::Binary("xor")),
            "min" | "max" => {
                let min = op == "min";
                let (identity, intrinsic, suffix) = match lane {
                    Some(Lane::Int(i)) => {
                        let id = if min { i.max() } else { i.min() };
                        let prefix = if i.signed() { "s" } else { "u" };
                        (id.to_string(), format!("{prefix}{op}"), scalar.clone())
                    }
                    Some(Lane::Float(f)) => {
                        let id = if min {
                            "0x7FF0000000000000"
                        } else {
                            "0xFFF0000000000000"
                        };
                        (id.to_string(), format!("{op}imumnum"), f.name().to_string())
                    }
                    None => return self.cg.ni("min/max of booleans"),
                };
                let prefix = lanes.map(|n| format!("v{n}")).unwrap_or_default();
                (
                    identity,
                    Combine::Intrinsic(format!("llvm.{intrinsic}.{prefix}{suffix}")),
                )
            }
            _ => return self.cg.ni(format!("kernel reduction {op}")),
        };
        let identity = if lanes.is_some() {
            format!("splat ({scalar} {identity})")
        } else {
            identity
        };
        let component = if let Some(n) = lanes {
            let ty = match lane {
                Some(l) => self.cg.lane_ty(l),
                None => self.cg.program.decls.types.bool_,
            };
            Some((n, Box::new(self.reduction(op, ty)?)))
        } else {
            None
        };
        Ok(Reduction {
            component,
            ty,
            ll,
            identity,
            combine,
            float,
        })
    }

    /// §27.1 every input covers the domain, so any executing index implies
    /// len > 0. Clamp to the full slice, even for a subrange dispatch. The
    /// fallback of at_or was already evaluated into a CFG temporary.
    pub(super) fn kernel_read(
        &mut self,
        slice: &Operand,
        idx: &Operand,
        fallback: Option<&Operand>,
        ty: TypeId,
    ) -> Result<(String, String), BuildError> {
        let (slice, sll) = self.value(slice)?;
        let ptr = self.fresh_tmp();
        let len = self.fresh_tmp();
        self.emit(format!("{ptr} = extractvalue {sll} {slice}, 0"));
        self.emit(format!("{len} = extractvalue {sll} {slice}, 1"));
        let i = self.index_i64(idx)?;
        let last = self.fresh_tmp();
        self.emit(format!("{last} = sub i64 {len}, 1"));
        let positive = self.numeric_intrinsic("llvm.smax.i64", "i64", "i64", &[&i, "0"]);
        let clamped = self.numeric_intrinsic("llvm.smin.i64", "i64", "i64", &[&positive, &last]);
        let ll = self.cg.llvm_ty(ty)?;
        let addr = self.fresh_tmp();
        let value = self.fresh_tmp();
        self.emit(format!(
            "{addr} = getelementptr {ll}, ptr {ptr}, i64 {clamped}"
        ));
        self.emit(format!("{value} = load {ll}, ptr {addr}"));
        if let Some(default) = fallback {
            let (d, _) = self.value(default)?;
            let valid = self.fresh_tmp();
            let out = self.fresh_tmp();
            self.emit(format!("{valid} = icmp ult i64 {i}, {len}"));
            self.emit(format!("{out} = select i1 {valid}, {ll} {value}, {ll} {d}"));
            Ok((out, ll))
        } else {
            Ok((value, ll))
        }
    }
}
