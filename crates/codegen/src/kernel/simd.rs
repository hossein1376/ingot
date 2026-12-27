//! Widen checked kernels by one native batch. Guarded straight-line
//! batches can access contiguous memory directly. Otherwise the execution
//! mask controls assignments, memory operations and reductions.
//! A slice descriptor stays uniform, including its full (not dispatch) length.
use super::*;
use ingot_cfg::BuiltinArg;
use ingot_syntax::ast::UnOp;

mod composite;
mod vector;

type Result<T> = std::result::Result<T, BuildError>;

fn unsupported(what: impl fmt::Display) -> BuildError {
    BuildError::NotImplemented(what.to_string())
}

struct Batch<'g, 'a, 'p> {
    f: &'g mut FnGen<'a, 'p>,
    n: u32,
    base: String,
    positions: String,
    interior: Option<Interior>,
}

/// SSA names survive copies but not reassignments or computed expressions.
/// A tracked Idx advances by one per lane if its whole chain is unsaturated.
#[derive(Clone, Copy, Default)]
struct Offset {
    delta: i32,
    min: i32,
    max: i32,
}

impl Offset {
    fn shift(self, by: i32) -> Option<Self> {
        let delta = self.delta.checked_add(by)?;
        Some(Self {
            delta,
            min: self.min.min(delta),
            max: self.max.max(delta),
        })
    }
}

#[derive(Default)]
struct Interior {
    literals: BTreeMap<String, i32>,
    indices: BTreeMap<String, Offset>,
    min: i32,
    max: i32,
}

impl Interior {
    fn track(&mut self, result: &str, idx: &str, by: &str) {
        if let Some(parent) = self.indices.get(idx)
            && let Some(by) = self.literals.get(by)
            && let Some(offset) = parent.shift(*by)
        {
            self.indices.insert(result.to_string(), offset);
        }
    }

    fn include(&mut self, idx: &str) -> Option<i32> {
        let offset = self.indices.get(idx)?;
        // Guard all intermediate offsets too: opposite displacements
        // cannot cancel if an earlier saturating add reached a limit.
        self.min = self.min.min(offset.min);
        self.max = self.max.max(offset.max);
        Some(offset.delta)
    }
}

struct LoopValues {
    lo: String,
    hi: String,
    args: Vec<String>,
    acc: String,
}

/// Only version a single path through each body. Branches and loops use the
/// general masked emitter even when their initial batch is full.
fn is_straight_line(cfg: &Cfg) -> bool {
    let mut b = cfg.entry;
    for _ in &cfg.blocks {
        match cfg.block(b).term {
            Terminator::Goto(next) | Terminator::Call { next, .. } => b = next,
            Terminator::Return { .. } => return true,
            _ => return false,
        }
    }
    false
}

impl FnGen<'_, '_> {
    pub(super) fn dispatch_simd(&mut self, plan: &KernelPlan<'_>) -> Result<()> {
        let lo = self.index_i64(plan.lo)?;
        let hi = self.index_i64(plan.hi)?;
        let args = plan
            .args
            .iter()
            .map(|op| self.value(op))
            .collect::<Result<_>>()?;
        let value = self.simd_range(plan, lo, hi, args)?;
        if let (Some(r), Some(dest), Some(out)) = (&plan.reduction, plan.dest, value) {
            let addr = self.place_addr(dest)?;
            self.emit(format!("store {} {out}, ptr {addr}", r.ll));
        }
        self.emit(format!("br label %{}", self.label_of(plan.next)));
        Ok(())
    }

    /// The same absolute-index loop for exec.simd and one exec.par chunk.
    /// Only lo and hi change across chunks, never the slice descriptors.
    pub(super) fn simd_range(
        &mut self,
        plan: &KernelPlan<'_>,
        lo: String,
        hi: String,
        inputs: Vec<(String, String)>,
    ) -> Result<Option<String>> {
        let mut bodies = BTreeMap::new();
        let mut n = 4;
        self.kernel_bodies(plan.kernel.owner, &mut bodies, &mut n)?;
        let base = self.fresh_tmp();
        let mut batch = Batch {
            f: self,
            n,
            base,
            positions: String::new(),
            interior: None,
        };
        let mut args = Vec::new();
        for ((value, _), &ty) in inputs.into_iter().zip(&plan.params) {
            args.push(if matches!(batch.kind(ty), TyKind::Slice(..)) {
                value
            } else {
                batch.broadcast(ty, &value)?
            });
        }
        let acc = batch.f.fresh_tmp();
        batch.dispatch(plan, &bodies, LoopValues { lo, hi, args, acc })
    }

    // Include helpers when choosing a width, so 64-bit kernels run two lanes
    // at a time even if all the input buffers are narrower.
    fn kernel_bodies(
        &mut self,
        def: DefId,
        bodies: &mut BTreeMap<DefId, Cfg>,
        n: &mut u32,
    ) -> Result<()> {
        if bodies.contains_key(&def) {
            return Ok(());
        }
        let key = InstanceKey {
            owner: def,
            body: InstanceBody::Item,
            subst: Subst::new(),
        };
        let p = &self.cg.program;
        let cfg =
            find_cfg(p.cfgs, p.library, &key).ok_or_else(|| unsupported("missing kernel body"))?;
        for ty in cfg.locals.iter().map(|l| l.ty).chain([cfg.ret]) {
            self.batch_width(ty, n)?;
        }
        for block in &cfg.blocks {
            if let Terminator::Call {
                target: CallTarget::Fn { fn_ref, .. },
                ..
            } = &block.term
            {
                self.kernel_bodies(fn_ref.def, bodies, n)?;
            }
        }
        bodies.insert(def, cfg);
        Ok(())
    }
}

impl Batch<'_, '_, '_> {
    fn inst(&mut self, expr: impl fmt::Display) -> String {
        let v = self.f.fresh_tmp();
        self.f.emit(format!("{v} = {expr}"));
        v
    }

    fn kind(&self, ty: TypeId) -> &TyKind {
        self.f.cg.program.decls.types.kind(ty)
    }

    fn splat(&mut self, scalar: &str, v: &str) -> String {
        self.f
            .splat(&format!("<{} x {scalar}>", self.n), self.n, scalar, v)
    }

    fn select(&mut self, mask: &str, ll: &str, a: &str, b: &str) -> String {
        self.inst(format!(
            "select <{} x i1> {mask}, {ll} {a}, {ll} {b}",
            self.n
        ))
    }

    fn dispatch(
        &mut self,
        plan: &KernelPlan<'_>,
        bodies: &BTreeMap<DefId, Cfg>,
        values: LoopValues,
    ) -> Result<Option<String>> {
        let n = self.n;
        let i = self.base.clone();
        let entry = self.f.blocks[self.f.cur].label.clone();
        let head = self.f.fresh_label("simd.head");
        let body = self.f.fresh_label("simd.body");
        let exit = self.f.fresh_label("simd.exit");
        self.f.emit(format!("br label %{head}"));
        let head_block = self.f.new_block(head.clone());
        self.f.cur = self.f.new_block(body.clone());

        let has_buffers = plan
            .params
            .iter()
            .any(|&ty| matches!(self.kind(ty), TyKind::Slice(..)));
        let updated = if has_buffers && bodies.values().all(is_straight_line) {
            self.versioned_batch(plan, bodies, &values)?
        } else {
            self.emit_batch(plan, bodies, &values)?
        };
        let LoopValues { lo, hi, acc, .. } = values;
        let next = self.inst(format!("add i64 {i}, {n}"));
        let back = self.f.blocks[self.f.cur].label.clone();
        self.f.emit(format!("br label %{head}"));
        self.f.cur = head_block;
        self.f.emit(format!(
            "{i} = phi i64 [ {lo}, %{entry} ], [ {next}, %{back} ]"
        ));
        if let (Some(r), Some(v)) = (&plan.reduction, updated) {
            let ll = self.wide(r.ty)?;
            let identity = if let Some((count, component)) = &r.component {
                let x = format!(
                    "<{n} x {}> splat ({} {})",
                    component.ll, component.ll, component.identity
                );
                format!("{{ {} }}", vec![x; *count as usize].join(", "))
            } else {
                format!("splat ({} {})", r.ll, r.identity)
            };
            self.f.emit(format!(
                "{acc} = phi {ll} [ {identity}, %{entry} ], [ {v}, %{back} ]"
            ));
        }
        let more = self.inst(format!("icmp ult i64 {i}, {hi}"));
        self.f
            .emit(format!("br i1 {more}, label %{body}, label %{exit}"));
        self.f.cur = self.f.new_block(exit);
        if let Some(r) = &plan.reduction {
            // Only reduce lanes that have seen at least one active element.
            // For an empty domain lane zero still contains the identity.
            let len = self.inst(format!("sub i64 {hi}, {lo}"));
            if let Some((count, component)) = &r.component {
                let mut result = "zeroinitializer".to_string();
                for i in 0..*count {
                    let v = self.part(r.ty, &acc, i as usize)?;
                    let mut value = self.finish_fold(component, &v, &len);
                    let mut elem = component.ll.as_str();
                    if elem == "i1" {
                        value = self.inst(format!("zext i1 {value} to i8"));
                        elem = "i8";
                    }
                    result = self.inst(format!(
                        "insertelement {} {result}, {elem} {value}, i32 {i}",
                        r.ll
                    ));
                }
                return Ok(Some(result));
            }
            return Ok(Some(self.finish_fold(r, &acc, &len)));
        }
        Ok(None)
    }

    fn finish_fold(&mut self, r: &Reduction, acc: &str, len: &str) -> String {
        let n = self.n;
        let ll = &r.ll;
        let mut out = self.inst(format!("extractelement <{n} x {ll}> {acc}, i32 0"));
        for j in 1..n {
            let v = self.inst(format!("extractelement <{n} x {ll}> {acc}, i32 {j}"));
            let both = r.apply(self.f, &out, &v, None);
            let present = self.inst(format!("icmp ugt i64 {len}, {j}"));
            out = self.inst(format!("select i1 {present}, {ll} {both}, {ll} {out}"));
        }
        out
    }

    /// Emit one widened body per path but keep the loop induction, captures
    /// and accumulator shared. Generate the full path first to learn exactly
    /// which neighbor loads its guard must cover.
    fn versioned_batch(
        &mut self,
        plan: &KernelPlan<'_>,
        bodies: &BTreeMap<DefId, Cfg>,
        values: &LoopValues,
    ) -> Result<Option<String>> {
        let guard = self.f.cur;
        let full = self.f.fresh_label("simd.full");
        let masked = self.f.fresh_label("simd.masked");
        let join = self.f.fresh_label("simd.next");
        self.f.cur = self.f.new_block(full.clone());
        self.interior = Some(Interior::default());
        let full_result = self.emit_batch(plan, bodies, values)?;
        let window = self.interior.take().unwrap();
        self.f.emit(format!("br label %{join}"));

        self.f.cur = guard;
        // T16 guarantees [0, hi) in every buffer and hi <= i32::MAX.
        // The inclusive lowest and exclusive highest position of the
        // batch (including all tracked shifts) fit comfortably in i64.
        let end = self.inst(format!(
            "add i64 {}, {}",
            self.base,
            i64::from(self.n) + i64::from(window.max)
        ));
        let mut ok = self.inst(format!("icmp ule i64 {end}, {}", values.hi));
        if window.min < 0 {
            let left = self.inst(format!(
                "icmp uge i64 {}, {}",
                self.base,
                -i64::from(window.min)
            ));
            ok = self.inst(format!("and i1 {left}, {ok}"));
        }
        self.f
            .emit(format!("br i1 {ok}, label %{full}, label %{masked}"));
        self.f.cur = self.f.new_block(masked.clone());
        let masked_result = self.emit_batch(plan, bodies, values)?;
        self.f.emit(format!("br label %{join}"));

        self.f.cur = self.f.new_block(join);
        Ok(match (full_result, masked_result, &plan.reduction) {
            (Some(a), Some(b), Some(r)) => {
                let ll = self.wide(r.ty)?;
                Some(self.inst(format!("phi {ll} [ {a}, %{full} ], [ {b}, %{masked} ]")))
            }
            _ => None,
        })
    }

    fn emit_batch(
        &mut self,
        plan: &KernelPlan<'_>,
        bodies: &BTreeMap<DefId, Cfg>,
        values: &LoopValues,
    ) -> Result<Option<String>> {
        let n = self.n;
        let i = self.base.clone();
        let LoopValues { lo, hi, args, acc } = values;
        // Keep both the loop induction and the lane positions in i64: some
        // inactive positions in the final batch can exceed i32::MAX.
        let offsets = (0..n)
            .map(|j| format!("i64 {j}"))
            .collect::<Vec<_>>()
            .join(", ");
        let start = self.splat("i64", &i);
        let positions = self.inst(format!("add <{n} x i64> {start}, <{offsets}>"));
        let (active, safe) = if self.interior.is_some() {
            ("splat (i1 true)".to_string(), positions)
        } else {
            let end = self.splat("i64", hi);
            let active = self.inst(format!("icmp ult <{n} x i64> {positions}, {end}"));
            let safe = self.select(
                &active,
                &format!("<{n} x i64>"),
                &positions,
                "zeroinitializer",
            );
            (active, safe)
        };
        self.positions = safe.clone();
        let idx = self.inst(format!("trunc <{n} x i64> {safe} to <{n} x i32>"));
        if let Some(window) = &mut self.interior {
            window.indices.insert(idx.clone(), Offset::default());
        }
        let mut args = args.clone();
        args.insert(0, idx);
        let result = self.run(bodies, plan.kernel.owner, args, &active)?;
        let mut updated = None;
        if let Some(r) = &plan.reduction {
            let v = result.ok_or_else(|| unsupported("missing reduction value"))?;
            let ll = self.wide(r.ty)?;
            let mut folded = if let Some((count, component)) = &r.component {
                let mut folded = Vec::new();
                for j in 0..*count as usize {
                    let a = self.part(r.ty, acc, j)?;
                    let b = self.part(r.ty, &v, j)?;
                    folded.push(component.apply(self.f, &a, &b, Some(n)));
                }
                self.pack(r.ty, &folded)?
            } else {
                r.apply(self.f, acc, &v, Some(n))
            };
            if r.float {
                // Do not introduce an identity into a nonempty float fold.
                let first = self.inst(format!("icmp eq i64 {i}, {lo}"));
                folded = self.inst(format!("select i1 {first}, {ll} {v}, {ll} {folded}"));
            }
            updated = Some(if self.interior.is_some() {
                folded
            } else {
                self.blend(r.ty, &active, &folded, acc)?
            });
        }
        Ok(updated)
    }

    /// Run a reverse-postorder sweep, passing each outgoing edge's lanes to
    /// its successor. At a join those sets are disjoint and we union them.
    /// For a single loop with a common exit, repeat only the loop region.
    /// Otherwise sweep the whole CFG until no lanes take a back edge.
    fn run(
        &mut self,
        bodies: &BTreeMap<DefId, Cfg>,
        def: DefId,
        args: Vec<String>,
        active: &str,
    ) -> Result<Option<String>> {
        let cfg = &bodies[&def];
        let n = self.n;
        let mut frame = Frame {
            cfg,
            locals: vec![None; cfg.locals.len()],
            saved: BTreeMap::new(),
            masks: vec![None; cfg.blocks.len()],
            result: None,
        };
        for (&param, arg) in cfg.params.iter().zip(args) {
            frame.locals[param as usize] = Some(arg);
        }
        frame.masks[cfg.entry as usize] = Some(active.into());
        let (order, back) = schedule(cfg)?;
        let region = single_loop(cfg, &order, &back);
        if let Some(r) = &region {
            self.blocks(bodies, &mut frame, r.prefix, None)?;
        }
        let mut phis = Vec::new();
        let mut loop_info = None;
        if !back.is_empty() {
            let entry = self.f.blocks[self.f.cur].label.clone();
            let label = self.f.fresh_label(if region.is_some() {
                "simd.loop"
            } else {
                "simd.sweep"
            });
            self.f.emit(format!("br label %{label}"));
            let header = self.f.new_block(label.clone());
            let body_label = self.f.fresh_label("simd.step");
            let body = self.f.new_block(body_label.clone());
            self.f.cur = body;
            loop_info = Some((entry, label, header, body_label));
            // Reserve SSA names for values that can survive a sweep.
            // Initialized zeros outside the live lanes are never observed.
            let mut targets = back;
            if region.is_none() {
                targets.insert(cfg.entry);
            }
            for b in targets {
                let slot = &mut frame.masks[b as usize];
                let name = self.f.fresh_tmp();
                phis.push((
                    Slot::Mask(b),
                    name.clone(),
                    format!("<{n} x i1>"),
                    slot.replace(name),
                ));
            }
            for (l, local) in cfg.locals.iter().enumerate() {
                let id = l as u32;
                if region
                    .as_ref()
                    .is_some_and(|r| !r.carried.contains_key(&id))
                    || matches!(self.kind(local.ty), TyKind::Slice(..) | TyKind::Void)
                {
                    continue;
                }
                let name = self.f.fresh_tmp();
                let ll = self.wide(local.ty)?;
                if region
                    .as_ref()
                    .is_some_and(|r| r.split_exit(id, self.kind(local.ty)))
                {
                    let saved = self.f.fresh_tmp();
                    phis.push((
                        Slot::Saved(id),
                        saved.clone(),
                        ll.clone(),
                        frame.locals[l].clone(),
                    ));
                    frame.saved.insert(id, saved);
                }
                phis.push((
                    Slot::Local(l),
                    name.clone(),
                    ll,
                    frame.locals[l].replace(name),
                ));
            }
            if region.is_none() && !matches!(self.kind(cfg.ret), TyKind::Void) {
                let name = self.f.fresh_tmp();
                phis.push((Slot::Return, name.clone(), self.wide(cfg.ret)?, None));
                frame.result = Some(name);
            }
        }

        if let Some(r) = &region {
            self.blocks(bodies, &mut frame, &r.body, Some(r))?;
            // Exiting lanes need no further work until every lane has exited.
            // Only backedges contribute to the next iteration's mask.
            frame.masks[r.exit() as usize] = None;
        } else {
            self.blocks(bodies, &mut frame, &order, None)?;
        }
        if let Some((entry, label, header, body_label)) = loop_info {
            let back = self.f.blocks[self.f.cur].label.clone();
            let mut pending = "zeroinitializer".to_string();
            for m in frame.masks.iter().flatten() {
                pending = self.inst(format!("or <{n} x i1> {pending}, {m}"));
            }
            let more = self.f.numeric_intrinsic(
                &format!("llvm.vector.reduce.or.v{n}i1"),
                "i1",
                &format!("<{n} x i1>"),
                &[&pending],
            );
            let exit = self.f.fresh_label("simd.done");
            self.f
                .emit(format!("br i1 {more}, label %{label}, label %{exit}"));
            self.f.cur = header;
            for (slot, name, ll, init) in phis {
                let value = match slot {
                    Slot::Mask(b) => frame.masks[b as usize].as_deref(),
                    Slot::Local(l) => frame.locals[l].as_deref(),
                    Slot::Saved(id) => Some(frame.saved[&id].as_str()),
                    Slot::Return => frame.result.as_deref(),
                };
                let start = init.as_deref().unwrap_or("zeroinitializer");
                let end = value.unwrap_or("zeroinitializer");
                self.f.emit(format!(
                    "{name} = phi {ll} [ {start}, %{entry} ], [ {end}, %{back} ]"
                ));
            }
            self.f.emit(format!("br label %{body_label}"));
            self.f.cur = self.f.new_block(exit);
        }
        if let Some(r) = &region {
            // All and only lanes entering the loop reach its unique exit.
            for (id, value) in std::mem::take(&mut frame.saved) {
                frame.locals[id as usize] = Some(value);
            }
            frame.masks[r.exit() as usize] = Some(active.into());
            self.blocks(bodies, &mut frame, &r.suffix, None)?;
        }
        Ok(frame.result)
    }

    fn blocks(
        &mut self,
        bodies: &BTreeMap<DefId, Cfg>,
        frame: &mut Frame<'_>,
        order: &[Block],
        region: Option<&SingleLoop<'_>>,
    ) -> Result<()> {
        let cfg = frame.cfg;
        let n = self.n;
        for &b in order {
            let latch = region.filter(|r| r.latch == Some(b));
            let block = cfg.block(b);
            let mask = frame.masks[b as usize].take().unwrap();
            if self.f.profiling() {
                self.f.profile_kernel_block(cfg, b, Some((n, &mask)))?;
            }
            for stmt in &block.stmts {
                match &stmt.kind {
                    StmtKind::StorageStart(_)
                    | StmtKind::StorageEnd(_)
                    | StmtKind::Use(_)
                    | StmtKind::Variant { .. } => {}
                    // Kernel shifts have a statically checked in-range count.
                    StmtKind::Check(ck) if ck.kind == CheckKind::Shift => {}
                    StmtKind::Assign { place, value } => {
                        let ty = self.place_type(cfg, place)?;
                        // A void helper has already executed at its call
                        // terminator. Its unit result has no lanes to copy.
                        if matches!(self.kind(ty), TyKind::Void) {
                            continue;
                        }
                        let v = self.rvalue(frame, value, ty, &mask)?;
                        self.assign(frame, place, v, &mask, latch)?;
                    }
                    _ => return Err(unsupported(format!("statement in {}", cfg.name))),
                }
            }
            match &block.term {
                Terminator::Goto(to) => self.edge(frame, *to, mask),
                Terminator::Branch {
                    cond,
                    then_block,
                    else_block,
                } => {
                    let test = self.operand(frame, cond, &mask)?;
                    let yes = self.inst(format!("and <{n} x i1> {mask}, {test}"));
                    let no = self.inst(format!("xor <{n} x i1> {mask}, {yes}"));
                    self.edge(frame, *then_block, yes);
                    self.edge(frame, *else_block, no);
                }
                Terminator::Switch {
                    value,
                    cases,
                    default,
                } => {
                    let tag = self.operand(frame, value, &mask)?;
                    let ty = self.operand_ty(frame, value)?;
                    let ll = self.wide(ty)?;
                    let scalar = self.f.cg.llvm_ty(ty)?;
                    let mut rest = mask;
                    for &(k, to) in cases {
                        let k = int_literal(&scalar, k);
                        let hit = self.inst(format!("icmp eq {ll} {tag}, splat ({scalar} {k})"));
                        let yes = self.inst(format!("and <{n} x i1> {rest}, {hit}"));
                        rest = self.inst(format!("xor <{n} x i1> {rest}, {yes}"));
                        self.edge(frame, to, yes);
                    }
                    self.edge(frame, *default, rest);
                }
                Terminator::Call {
                    target: CallTarget::Fn { fn_ref, .. },
                    args,
                    dest,
                    next,
                } => {
                    let params = args
                        .iter()
                        .map(|arg| self.operand(frame, arg, &mask))
                        .collect::<Result<_>>()?;
                    let v = self.run(bodies, fn_ref.def, params, &mask)?;
                    if let (Some(p), Some(v)) = (dest, v) {
                        self.assign(frame, p, v, &mask, latch)?;
                    }
                    self.edge(frame, *next, mask);
                }
                Terminator::Return { value, .. } => {
                    if let Some(op) = value
                        && !matches!(self.kind(cfg.ret), TyKind::Void)
                    {
                        let v = self.operand(frame, op, &mask)?;
                        self.merge(&mut frame.result, cfg.ret, v, &mask)?;
                    }
                }
                Terminator::Unreachable => {}
                _ => return Err(unsupported(format!("control flow in {}", cfg.name))),
            }
        }

        Ok(())
    }

    fn edge(&mut self, frame: &mut Frame<'_>, b: Block, mask: String) {
        let m = &mut frame.masks[b as usize];
        *m = Some(match m.take() {
            Some(old) => self.inst(format!("or <{} x i1> {mask}, {old}", self.n)),
            None => mask,
        });
    }

    fn merge(
        &mut self,
        slot: &mut Option<String>,
        ty: TypeId,
        v: String,
        mask: &str,
    ) -> Result<()> {
        *slot = Some(match slot.take() {
            Some(old) => self.blend(ty, mask, &v, &old)?,
            None => v,
        });
        Ok(())
    }

    fn place_type(&mut self, cfg: &Cfg, p: &Place) -> Result<TypeId> {
        let mut ty = cfg.local(root(p)?).ty;
        for proj in &p.proj {
            ty = self.f.project_type(ty, proj)?;
        }
        Ok(ty)
    }

    fn load_place(&mut self, frame: &Frame<'_>, p: &Place, mask: &str) -> Result<String> {
        let id = root(p)?;
        let mut ty = frame.cfg.local(id).ty;
        let mut v = frame.local(id)?.to_string();
        for proj in &p.proj {
            if let TyKind::Slice(_, elem) = *self.kind(ty) {
                v = self.read((ty, &v), elem, mask, None)?;
                ty = elem;
            } else {
                let (i, part) = self.projection(ty, proj)?;
                v = self.part(ty, &v, i)?;
                ty = part.ty;
            }
        }
        Ok(v)
    }

    fn operand_ty(&mut self, frame: &Frame<'_>, op: &Operand) -> Result<TypeId> {
        match op {
            Operand::Place(p, _) => self.place_type(frame.cfg, p),
            Operand::Const(_) => self.f.operand_ty(op),
        }
    }

    fn operand(&mut self, frame: &Frame<'_>, op: &Operand, mask: &str) -> Result<String> {
        match op {
            Operand::Place(p, _) => self.load_place(frame, p, mask),
            Operand::Const(_) => {
                let ty = self.f.operand_ty(op)?;
                let (v, _) = self.f.value(op)?;
                let splat = self.broadcast(ty, &v)?;
                if let Some(window) = &mut self.interior
                    && let Operand::Const(Const::Int { value, .. }) = op
                    && let Ok(literal) = i32::try_from(*value)
                {
                    window.literals.insert(splat.clone(), literal);
                }
                Ok(splat)
            }
        }
    }

    fn assign(
        &mut self,
        frame: &mut Frame<'_>,
        p: &Place,
        v: String,
        mask: &str,
        latch: Option<&SingleLoop<'_>>,
    ) -> Result<()> {
        let id = root(p)?;
        let ty = self.place_type(frame.cfg, p)?;
        if p.proj.is_empty() {
            // At the unique unconditional latch the next iteration runs
            // exactly these lanes. Dead-on-exit locals need not preserve any
            // other lane's value. Memory writes always retain their mask.
            if let Some(r) = latch {
                if let Some(saved) = frame.saved.get_mut(&id) {
                    // Only continuing lanes write this local. Keep the last
                    // value of every lane for the exit, but feed the next
                    // iteration directly rather than through that select.
                    *saved = self.blend(ty, mask, &v, saved)?;
                } else if r.live_out.contains(&id) {
                    return self.merge(&mut frame.locals[id as usize], ty, v, mask);
                }
                frame.locals[id as usize] = Some(v);
                return Ok(());
            }
            self.merge(&mut frame.locals[id as usize], ty, v, mask)
        } else {
            let base_ty = frame.cfg.local(id).ty;
            let TyKind::Slice(_, elem) = *self.kind(base_ty) else {
                // An insertvalue changes only the addressed field. Its value
                // still needs the edge mask, as for a whole-local assignment.
                let old = frame.local(id)?;
                let mut target = base_ty;
                let mut indices = Vec::new();
                for proj in &p.proj {
                    let (i, part) = self.projection(target, proj)?;
                    indices.push(i.to_string());
                    target = part.ty;
                }
                let ll = self.wide(base_ty)?;
                let sub = self.wide(ty)?;
                let path = indices.join(", ");
                let value = self.inst(format!("insertvalue {ll} {old}, {sub} {v}, {path}"));
                return self.merge(&mut frame.locals[id as usize], base_ty, value, mask);
            };
            let desc = self.f.cg.llvm_ty(base_ty)?;
            let ptr = self.inst(format!("extractvalue {desc} {}, 0", frame.local(id)?));
            if self.f.parts(elem)?.is_some() {
                let mut ptrs = self.addresses(elem, &ptr, &self.positions.clone())?;
                let mut target = elem;
                for proj in &p.proj[1..] {
                    let (_, part) = self.projection(target, proj)?;
                    ptrs = self.offset(&ptrs, part.offset);
                    target = part.ty;
                }
                self.transfer(ty, &ptrs, mask, Some(&v))?;
                return Ok(());
            }
            let (scalar, suffix) = self.memory_type(ty)?;
            let n = self.n;
            let addr = self.inst(format!(
                "getelementptr {scalar}, ptr {ptr}, i64 {}",
                self.base
            ));
            let ll = format!("<{n} x {scalar}>");
            let v = if matches!(self.kind(ty), TyKind::Bool) {
                self.inst(format!("zext <{n} x i1> {v} to {ll}"))
            } else {
                v
            };
            if self.interior.is_some() {
                self.f.emit(format!("store {ll} {v}, ptr {addr}, align 1"));
                return Ok(());
            }
            let name = format!("llvm.masked.store.v{n}{suffix}.p0");
            self.f
                .cg
                .externs
                .entry(name.clone())
                .or_insert_with(|| format!("declare void @{name}({ll}, ptr, <{n} x i1>)"));
            self.f.emit(format!(
                "call void @{name}({ll} {v}, ptr align 1 {addr}, <{n} x i1> {mask})"
            ));
            Ok(())
        }
    }

    fn memory_type(&mut self, ty: TypeId) -> Result<(String, String)> {
        if let Some(tag) = self.f.cg.tag_only_enum(ty) {
            return Ok((tag.clone(), tag));
        }
        let scalar = self.f.cg.llvm_ty(ty)?;
        Ok(match *self.kind(ty) {
            TyKind::Bool => ("i8".into(), "i8".into()),
            TyKind::Float(f) => (scalar, f.name().into()),
            TyKind::Int(_) => (scalar.clone(), scalar),
            _ => return Err(unsupported("non-scalar slice")),
        })
    }

    fn neighbor(
        &mut self,
        desc: &str,
        slice: &str,
        idx: &str,
        mask: &str,
        fallback: bool,
    ) -> Result<(String, String)> {
        let n = self.n;
        let len = self.inst(format!("extractvalue {desc} {slice}, 1"));
        let len = self.splat("i64", &len);
        let wide = format!("<{n} x i64>");
        let ix = self.inst(format!("sext <{n} x i32> {idx} to {wide}"));
        if fallback {
            // Unsigned comparison rejects negative indices too. GEP has
            // no inbounds flag and masked-off lanes are never accessed.
            let valid = self.inst(format!("icmp ult {wide} {ix}, {len}"));
            let valid = self.inst(format!("and <{n} x i1> {mask}, {valid}"));
            Ok((ix, valid))
        } else {
            // At least one index exists in this batch, so T16 proves
            // that even the last index of the full input is valid.
            let last = self.inst(format!("sub {wide} {len}, splat (i64 1)"));
            let pos = self.f.numeric_intrinsic(
                &format!("llvm.smax.v{n}i64"),
                &wide,
                &wide,
                &[&ix, "zeroinitializer"],
            );
            let clamped = self.f.numeric_intrinsic(
                &format!("llvm.smin.v{n}i64"),
                &wide,
                &wide,
                &[&pos, &last],
            );
            Ok((clamped, mask.to_string()))
        }
    }

    fn read(
        &mut self,
        (slice_ty, slice): (TypeId, &str),
        ty: TypeId,
        mask: &str,
        neighbor: Option<(&str, Option<&str>)>,
    ) -> Result<String> {
        let n = self.n;
        let desc = self.f.cg.llvm_ty(slice_ty)?;
        let ptr = self.inst(format!("extractvalue {desc} {slice}, 0"));
        if self.f.parts(ty)?.is_some() {
            let (positions, valid) = match neighbor {
                Some((idx, fallback)) => {
                    self.neighbor(&desc, slice, idx, mask, fallback.is_some())?
                }
                None => (self.positions.clone(), mask.to_string()),
            };
            let ptrs = self.addresses(ty, &ptr, &positions)?;
            let v = self.transfer(ty, &ptrs, &valid, None)?;
            if let Some((_, Some(default))) = neighbor {
                return self.blend(ty, &valid, &v, default);
            }
            return Ok(v);
        }
        let (scalar, suffix) = self.memory_type(ty)?;
        let ll = format!("<{n} x {scalar}>");
        let delta = self.interior.as_mut().and_then(|window| match neighbor {
            None => Some(0),
            Some((idx, _)) => window.include(idx),
        });
        if let Some(delta) = delta {
            let pos = if delta == 0 {
                self.base.clone()
            } else {
                self.inst(format!("add i64 {}, {delta}", self.base))
            };
            let addr = self.inst(format!("getelementptr {scalar}, ptr {ptr}, i64 {pos}"));
            let v = self.inst(format!("load {ll}, ptr {addr}, align 1"));
            return Ok(self.unpack_load(ty, &ll, v));
        }

        let (op, ptr_ty, addr, mask, pass) = if let Some((idx, fallback)) = neighbor {
            let wide = format!("<{n} x i64>");
            let (ix, mask) = self.neighbor(&desc, slice, idx, mask, fallback.is_some())?;
            let pass = match fallback {
                Some(default) if matches!(self.kind(ty), TyKind::Bool) => {
                    self.inst(format!("zext <{n} x i1> {default} to {ll}"))
                }
                Some(default) => default.to_string(),
                None => "zeroinitializer".into(),
            };
            let addr = self.inst(format!("getelementptr {scalar}, ptr {ptr}, {wide} {ix}"));
            (
                format!("gather.v{n}{suffix}.v{n}p0"),
                format!("<{n} x ptr>"),
                addr,
                mask,
                pass,
            )
        } else {
            let addr = self.inst(format!(
                "getelementptr {scalar}, ptr {ptr}, i64 {}",
                self.base
            ));
            (
                format!("load.v{n}{suffix}.p0"),
                "ptr".into(),
                addr,
                mask.to_string(),
                "zeroinitializer".into(),
            )
        };
        let name = format!("llvm.masked.{op}");
        self.f
            .cg
            .externs
            .entry(name.clone())
            .or_insert_with(|| format!("declare {ll} @{name}({ptr_ty}, <{n} x i1>, {ll})"));
        let v = self.inst(format!(
            "call {ll} @{name}({ptr_ty} align 1 {addr}, <{n} x i1> {mask}, {ll} {pass})"
        ));
        Ok(self.unpack_load(ty, &ll, v))
    }

    fn unpack_load(&mut self, ty: TypeId, ll: &str, v: String) -> String {
        if matches!(self.kind(ty), TyKind::Bool) {
            self.inst(format!("trunc {ll} {v} to <{} x i1>", self.n))
        } else {
            v
        }
    }

    fn rvalue(
        &mut self,
        frame: &Frame<'_>,
        value: &Rvalue,
        ty: TypeId,
        mask: &str,
    ) -> Result<String> {
        let n = self.n;
        match value {
            Rvalue::Use(op) => self.operand(frame, op, mask),
            Rvalue::Aggregate {
                kind: AggregateKind::Struct(_),
                fields,
                ..
            } => {
                let values = fields
                    .iter()
                    .map(|op| self.operand(frame, op, mask))
                    .collect::<Result<Vec<_>>>()?;
                self.pack(ty, &values)
            }
            Rvalue::Aggregate {
                kind: AggregateKind::Variant { index, .. },
                ..
            } => {
                let TyKind::Adt(d, _) = *self.kind(ty) else {
                    return Err(unsupported("non-enum variant"));
                };
                let value = self
                    .f
                    .cg
                    .program
                    .decls
                    .enum_sig(d)
                    .and_then(|e| e.variants.get(*index))
                    .ok_or_else(|| unsupported("invalid enum variant"))?
                    .tag;
                let ll = self
                    .f
                    .cg
                    .tag_only_enum(ty)
                    .ok_or_else(|| unsupported("enum with payload"))?;
                Ok(self.splat(&ll, &int_literal(&ll, value)))
            }
            Rvalue::Discriminant(p) => self.load_place(frame, p, mask),
            Rvalue::Cast {
                kind: CastKind::EnumToTag,
                operand,
            } => self.operand(frame, operand, mask),
            Rvalue::Unary { op, operand } => {
                let v = self.operand(frame, operand, mask)?;
                self.pointwise(ty, &[ty], &[&v], |s, t, _, args| s.unary(*op, t, args[0]))
            }
            Rvalue::Binary { op, lhs, rhs } => {
                let a = self.operand(frame, lhs, mask)?;
                let b = self.operand(frame, rhs, mask)?;
                let t = self.operand_ty(frame, lhs)?;
                let u = self.operand_ty(frame, rhs)?;
                self.pointwise(ty, &[t, u], &[&a, &b], |s, _, types, args| {
                    s.binary(*op, types[0], args[0], types[1], args[1])
                })
            }
            Rvalue::Cast { operand, .. } => {
                let v = self.operand(frame, operand, mask)?;
                let from = self.operand_ty(frame, operand)?;
                self.convert("as", from, ty, &v)
            }
            Rvalue::SliceLen(p) => {
                let ty = self.place_type(frame.cfg, p)?;
                let desc = self.f.cg.llvm_ty(ty)?;
                let len = self.inst(format!("extractvalue {desc} {}, 1", frame.local(root(p)?)?));
                Ok(self.splat("i64", &len))
            }
            Rvalue::Builtin {
                name,
                type_arg: Some(t),
                ..
            } if matches!(name.as_str(), "sizeof" | "alignof") => {
                let layout = self.f.cg.layout(*t)?;
                let value = if name == "sizeof" {
                    layout.size
                } else {
                    layout.align
                };
                Ok(self.splat("i64", &value.to_string()))
            }
            Rvalue::Builtin {
                name, args: raw, ..
            } => {
                let mut values = Vec::new();
                let mut types = Vec::new();
                for arg in raw {
                    let BuiltinArg::Value(op) = arg else {
                        return Err(unsupported(format!("@{name} argument")));
                    };
                    types.push(self.operand_ty(frame, op)?);
                    values.push(self.operand(frame, op, mask)?);
                }
                let args = values.iter().map(String::as_str).collect::<Vec<_>>();
                let ll = self.wide(ty)?;
                match name.as_str() {
                    "sat" | "wrap" | "bits" | "nearest" => {
                        self.convert(name, types[0], ty, args[0])
                    }
                    "idx.pos" => Ok(args[0].into()),
                    "idx.offset" => {
                        let shifted = self.f.numeric_intrinsic(
                            &format!("llvm.sadd.sat.v{n}i32"),
                            &ll,
                            &ll,
                            &args,
                        );
                        if let Some(window) = &mut self.interior {
                            window.track(&shifted, args[0], args[1]);
                        }
                        Ok(shifted)
                    }
                    "at_clamped" | "at_or" => self.read(
                        (types[0], args[0]),
                        ty,
                        mask,
                        Some((args[1], args.get(2).copied())),
                    ),
                    "shl" | "shr" => self.pointwise(ty, &types, &args, |s, t, ts, a| {
                        let op = if name == "shl" {
                            BinOp::Shl
                        } else {
                            BinOp::Shr
                        };
                        s.binary(op, t, a[0], ts[1], a[1])
                    }),
                    "div_or" | "rem_or" => self.pointwise(ty, &types, &args, |s, t, _, a| {
                        let TyKind::Int(i) = *s.kind(t) else {
                            return Err(unsupported(format!("@{name}")));
                        };
                        let op = if name == "div_or" {
                            BinOp::Div
                        } else {
                            BinOp::Rem
                        };
                        let out = s.f.fresh_tmp();
                        Ok(s.f.guarded_division(out, op, i, Some(n), [a[0], a[1]], Some(a[2])))
                    }),
                    "rem" => Ok(self.inst(format!("frem {ll} {}, {}", args[0], args[1]))),
                    "sqrt" | "abs" | "floor" | "ceil" | "round" | "fma" | "min" | "max" => self
                        .pointwise(ty, &types, &args, |s, t, _, a| {
                            let lane = match *s.kind(t) {
                                TyKind::Float(f) => Lane::Float(f),
                                TyKind::Int(i) => Lane::Int(i),
                                _ => return Err(unsupported(format!("@{name}"))),
                            };
                            let ll = s.wide(t)?;
                            s.f.math_op(name, lane, Some(n), &ll, a)
                        }),
                    _ => self.vector_builtin(name, ty, &types, &args, raw),
                }
            }
            _ => Err(unsupported(format!("expression in {}", frame.cfg.name))),
        }
    }

    fn binary(&mut self, op: BinOp, ty: TypeId, a: &str, rhs: TypeId, b: &str) -> Result<String> {
        use BinOp::*;
        let ll = self.wide(ty)?;
        let float = matches!(self.kind(ty), TyKind::Float(_));
        let signed = self.f.cg.int_signed(ty);
        let op = match op {
            Add if float => "fadd",
            Sub if float => "fsub",
            Mul if float => "fmul",
            Div if float => "fdiv",
            Rem if float => "frem",
            AddWrap | Add => "add",
            SubWrap | Sub => "sub",
            MulWrap | Mul => "mul",
            BitOr | Or => "or",
            BitXor => "xor",
            BitAnd | And => "and",
            Eq if float => "fcmp oeq",
            Ne if float => "fcmp une",
            Lt if float => "fcmp olt",
            Le if float => "fcmp ole",
            Gt if float => "fcmp ogt",
            Ge if float => "fcmp oge",
            Eq => "icmp eq",
            Ne => "icmp ne",
            Lt if signed => "icmp slt",
            Le if signed => "icmp sle",
            Gt if signed => "icmp sgt",
            Ge if signed => "icmp sge",
            Lt => "icmp ult",
            Le => "icmp ule",
            Gt => "icmp ugt",
            Ge => "icmp uge",
            Shl | Shr => {
                let (&TyKind::Int(x), &TyKind::Int(y)) = (self.kind(ty), self.kind(rhs)) else {
                    return Err(unsupported("shift"));
                };
                let count = self.f.vector_shift_count(b, self.n, y.bits(), x.bits());
                let instr = if op == Shl {
                    "shl"
                } else if signed {
                    "ashr"
                } else {
                    "lshr"
                };
                return Ok(self.inst(format!("{instr} {ll} {a}, {count}")));
            }
            MulSat => {
                let TyKind::Int(i) = *self.kind(ty) else {
                    return Err(unsupported("saturating multiplication"));
                };
                let sign = if signed { "s" } else { "u" };
                let scalar = format!("i{}", i.bits());
                let name = format!("llvm.{sign}mul.with.overflow.v{}{scalar}", self.n);
                let pair = format!("{{ {ll}, <{} x i1> }}", self.n);
                let both = self.f.numeric_intrinsic(&name, &pair, &ll, &[a, b]);
                let product = self.inst(format!("extractvalue {pair} {both}, 0"));
                let over = self.inst(format!("extractvalue {pair} {both}, 1"));
                let mut limit = format!("splat ({scalar} {})", i.max());
                if signed {
                    let signs = self.inst(format!("xor {ll} {a}, {b}"));
                    let negative = self.inst(format!("icmp slt {ll} {signs}, zeroinitializer"));
                    let low = format!("splat ({scalar} {})", i.min());
                    limit = self.select(&negative, &ll, &low, &limit);
                }
                return Ok(self.select(&over, &ll, &limit, &product));
            }
            AddSat | SubSat => {
                let sign = if signed { "s" } else { "u" };
                let op = if op == AddSat { "add" } else { "sub" };
                let scalar = self.f.cg.llvm_ty(ty)?;
                return Ok(self.f.numeric_intrinsic(
                    &format!("llvm.{sign}{op}.sat.v{}{scalar}", self.n),
                    &ll,
                    &ll,
                    &[a, b],
                ));
            }
            _ => return Err(unsupported(op.symbol())),
        };
        Ok(self.inst(format!("{op} {ll} {a}, {b}")))
    }
}

struct Frame<'a> {
    cfg: &'a Cfg,
    locals: Vec<Option<String>>,
    saved: BTreeMap<u32, String>,
    masks: Vec<Option<String>>,
    result: Option<String>,
}

impl Frame<'_> {
    fn local(&self, id: u32) -> Result<&str> {
        self.locals[id as usize]
            .as_deref()
            .ok_or_else(|| unsupported(format!("unavailable local in {}", self.cfg.name)))
    }
}

enum Slot {
    Local(usize),
    Saved(u32),
    Mask(Block),
    Return,
}

fn root(p: &Place) -> Result<u32> {
    p.root().ok_or_else(|| unsupported("non-local place"))
}

/// A single-entry loop whose prefix always reaches its header and whose
/// exits all target the same block. Delaying that block is valid because
/// each lane owns its output element and inputs are read-only.
struct SingleLoop<'a> {
    prefix: &'a [Block],
    body: Vec<Block>,
    suffix: Vec<Block>,
    // Some(block) iff a single whole-local write occurs in the loop.
    carried: BTreeMap<u32, Option<Block>>,
    live_in: BTreeSet<u32>,
    live_out: BTreeSet<u32>,
    guard_inputs: BTreeSet<u32>,
    latch: Option<Block>,
}

impl SingleLoop<'_> {
    fn exit(&self) -> Block {
        self.suffix[0]
    }

    // A separate saved exit value costs a register. Prefer it for
    // floating-point recurrences and integer inputs to the loop guard,
    // where blending every update delays the next computation or test.
    fn split_exit(&self, id: u32, ty: &TyKind) -> bool {
        self.latch.is_some()
            && self.carried[&id] == self.latch
            && self.live_in.contains(&id)
            && self.live_out.contains(&id)
            && match ty {
                TyKind::Float(_) => true,
                TyKind::Int(_) => self.guard_inputs.contains(&id),
                _ => false,
            }
    }
}

// Approximate guard inputs by the header's binary operands and copies.
// Evaluation can snapshot an operand into a temp before the comparison.
fn guard_inputs(cfg: &Cfg, head: Block) -> BTreeSet<u32> {
    let mut inputs = BTreeSet::new();
    let mut input = |operand: &Operand| {
        if let Operand::Place(p, _) = operand
            && p.proj.is_empty()
        {
            inputs.extend(p.root());
        }
    };
    for stmt in &cfg.block(head).stmts {
        if let StmtKind::Assign { value, .. } = &stmt.kind {
            match value {
                Rvalue::Use(x) => input(x),
                Rvalue::Binary { lhs, rhs, .. } => {
                    input(lhs);
                    input(rhs);
                }
                _ => {}
            }
        }
    }
    inputs
}

fn single_loop<'a>(
    cfg: &Cfg,
    order: &'a [Block],
    back: &BTreeSet<Block>,
) -> Option<SingleLoop<'a>> {
    // A projected write can preserve live siblings. Keep the complete
    // loop state in this case, independent of whole-local liveness.
    if cfg.blocks.iter().any(|block| {
        let local_projection = |p: &Place| {
            !p.proj.is_empty()
                && p.root().is_some_and(|id| {
                    !cfg.params.contains(&id)
                        || matches!(p.proj.first(), Some(Projection::Field { .. }))
                })
        };
        block
            .stmts
            .iter()
            .any(|s| matches!(&s.kind, StmtKind::Assign { place, .. } if local_projection(place)))
            || matches!(&block.term, Terminator::Call { dest: Some(p), .. } if local_projection(p))
    }) {
        return None;
    }
    if back.len() != 1 {
        return None;
    }
    if order
        .iter()
        .any(|&b| matches!(cfg.block(b).term, Terminator::Switch { .. }))
    {
        return None;
    }
    let head = *back.first()?;
    let (prefix, rest) = order.split_at(order.iter().position(|&b| b == head)?);
    let edges = |b| match cfg.block(b).term {
        Terminator::Goto(to) | Terminator::Call { next: to, .. } => Some([to, to]),
        Terminator::Branch {
            then_block,
            else_block,
            ..
        } => Some([then_block, else_block]),
        _ => None,
    };

    // Reverse postorder is topological except for edges to head. Before
    // head, every path must reach it. From head onwards, a block belongs to
    // the loop iff some path from it reaches head again.
    let mut reaches = vec![false; cfg.blocks.len()];
    reaches[head as usize] = true;
    for &b in prefix.iter().rev() {
        if !edges(b)?.iter().all(|&to| reaches[to as usize]) {
            return None;
        }
        reaches[b as usize] = true;
    }
    for &b in rest[1..].iter().rev() {
        reaches[b as usize] =
            edges(b).is_some_and(|targets| targets.iter().any(|&to| reaches[to as usize]));
    }
    let (body, suffix): (Vec<_>, Vec<_>) = rest.iter().copied().partition(|&b| reaches[b as usize]);
    let exit = *suffix.first()?;
    let mut latches = Vec::new();
    let mut writes = BTreeMap::new();
    for &b in &body {
        let targets = edges(b)?;
        if targets
            .iter()
            .any(|&to| to != exit && !reaches[to as usize])
        {
            return None;
        }
        if targets.contains(&head) {
            latches.push(b);
        }
        let block = cfg.block(b);
        let mut record = |id| {
            writes
                .entry(id)
                .and_modify(|w| *w = None)
                .or_insert(Some(b));
        };
        for stmt in &block.stmts {
            if let StmtKind::Assign { place, .. } = &stmt.kind
                && place.proj.is_empty()
            {
                record(place.root()?);
            }
        }
        if let Terminator::Call { dest: Some(p), .. } = &block.term
            && p.proj.is_empty()
        {
            record(p.root()?);
        }
    }
    let latch = match latches.as_slice() {
        [b] if edges(*b)? == [head, head] => Some(*b),
        _ => None,
    };
    // A local not live on either boundary gets a fresh definition on
    // every path before use. Its intra-sweep joins still merge by mask.
    let mut live = ingot_cfg::check::live_in_locals(cfg)?;
    let live_out = std::mem::take(&mut live[exit as usize]);
    let live_in = std::mem::take(&mut live[head as usize]);
    writes.retain(|id, _| live_in.contains(id) || live_out.contains(id));
    Some(SingleLoop {
        prefix,
        body,
        suffix,
        carried: writes,
        live_in,
        guard_inputs: guard_inputs(cfg, head),
        live_out,
        latch,
    })
}

fn schedule(cfg: &Cfg) -> Result<(Vec<Block>, BTreeSet<Block>)> {
    let mut state = vec![0; cfg.blocks.len()];
    let mut order = Vec::new();
    let mut back = BTreeSet::new();
    let mut stack = vec![(cfg.entry, false)];
    while let Some((b, finish)) = stack.pop() {
        let visit = &mut state[b as usize];
        if finish {
            *visit = 2;
            order.push(b);
        } else if *visit == 1 {
            back.insert(b);
        } else if *visit == 0 {
            *visit = 1;
            stack.push((b, true));
            match cfg.block(b).term {
                Terminator::Goto(to) | Terminator::Call { next: to, .. } => stack.push((to, false)),
                Terminator::Branch {
                    then_block,
                    else_block,
                    ..
                } => stack.extend([(then_block, false), (else_block, false)]),
                Terminator::Switch {
                    ref cases, default, ..
                } => {
                    stack.push((default, false));
                    stack.extend(cases.iter().map(|&(_, to)| (to, false)));
                }
                Terminator::Return { .. } | Terminator::Unreachable => {}
                _ => return Err(unsupported(format!("control flow in {}", cfg.name))),
            }
        }
    }
    order.reverse();
    Ok((order, back))
}
