//! Positive, bounded worker admission on checked, check-removed bodies.
//! Cost queries can inspect an unlinked library. Native emission supplies
//! only the bodies of instances that made it through discovery.

use crate::model::*;
use ingot_sema::defs::{DefId, Sema};
use ingot_sema::sigs::{Declarations, FnSig, ItemSig};
use ingot_sema::ty::{ConstArg, GenericArg, Mutability, Subst, TyKind, TypeId};
use ingot_sema::typed::{FnRef, FnSource, InterfaceVia};
use std::collections::{BTreeMap, BTreeSet};

// Darwin's default secondary stack is 512 KiB. This is an admission
// heuristic, not an exact backend frame-size bound. Budget only 128 KiB,
// reserving 16 KiB for the runtime and chunk wrapper. Charge all direct
// calls (even repeated calls, in case of inlining), 2 KiB per frame and
// 128 B per scalar slot and CFG operation for temporaries and -O0 spills.
const BUDGET: usize = (128 - 16) * 1024 / 128;
// An independently spawned thunk needs no outer chunk/reduction machinery.
// Allow half the native stack, with the same 16 KiB reserve. Runtime
// admission also requires at least this much configured task stack.
const SPAWN_BUDGET: usize = (256 - 16) * 1024 / 128;
const FRAME: usize = 2048 / 128;
// Bound aggregate scalarization separately, including nested arrays,
// borrowed elements and implicit copies of tuples in the wrapper.
pub const MAX_PARTS: usize = 32;

/// A deterministic diagnostic priority when more than one obstacle
/// occurs. Finding a poll never erases any other reason to stay inline.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum WorkerReason {
    Compute,
    Polling,
    Unsupported,
    UnsupportedSplit,
    UnsupportedData,
    Abi,
    Budget,
    Generic,
    Unavailable,
    Recursion,
    Indirect,
    YieldOrPark,
    UnsafeOrForeign,
}

impl WorkerReason {
    pub fn name(self) -> &'static str {
        match self {
            Self::Compute => "compute",
            Self::Polling => "polling",
            Self::Unsupported => "unsupported",
            Self::UnsupportedSplit => "unsupported_split",
            Self::UnsupportedData => "unsupported_data",
            Self::Abi => "abi",
            Self::Budget => "budget",
            Self::Generic => "generic",
            Self::Unavailable => "unavailable",
            Self::Recursion => "recursion",
            Self::Indirect => "indirect",
            Self::YieldOrPark => "yield_or_park",
            Self::UnsafeOrForeign => "unsafe_or_foreign",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpawnEligibility {
    pub reason: WorkerReason,
    pub polls_cancellation: bool,
}

impl SpawnEligibility {
    pub fn pool_eligible(self) -> bool {
        matches!(self.reason, WorkerReason::Compute | WorkerReason::Polling)
    }

    pub fn route(self) -> &'static str {
        if self.pool_eligible() {
            "pool-eligible"
        } else {
            "cooperative"
        }
    }
}

/// Only the two standard chunk iterators have a known ordinal-to-item
/// mapping. The optional remainder of ChunksMut is checked before dispatch.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChunkSource {
    pub slice: TypeId,
    pub optional_rest: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SplitRoute {
    Pool(ChunkSource),
    Inline(WorkerReason),
}

impl SplitRoute {
    pub fn route(self) -> &'static str {
        match self {
            Self::Pool(_) => "pool-eligible",
            Self::Inline(_) => "inline",
        }
    }

    pub fn reason(self) -> WorkerReason {
        match self {
            Self::Pool(_) => WorkerReason::Compute,
            Self::Inline(reason) => reason,
        }
    }
}

/// Trap routing can differ between instances of the same source body.
pub type WorkerInstance = (CfgKey, Subst);

fn concrete(decls: &mut Declarations, arg: &GenericArg) -> bool {
    match arg {
        GenericArg::Ty(t) => !decls.types.has_params(*t) && !decls.types.has_poison(*t),
        GenericArg::Const(c) => {
            let c = decls.fold_layout_const(*c);
            decls.types.const_arg_value(c).is_some()
        }
    }
}

pub struct WorkerBodies<'a> {
    sema: &'a Sema,
    checked: &'a [usize],
    bodies: BTreeMap<CfgKey, &'a Cfg>,
    for_each: Option<DefId>,
    canceled: Option<DefId>,
    yield_task: Option<DefId>,
}

impl<'a> WorkerBodies<'a> {
    pub fn new(sema: &'a Sema, checked: &'a [usize], cfgs: impl Iterator<Item = &'a Cfg>) -> Self {
        let function = |module: &str, name: &str| {
            let m = *sema.module_paths.get(module)?;
            sema.module(m).values.get(name).copied()
        };
        Self {
            sema,
            checked,
            bodies: cfgs.map(|cfg| (cfg.key, cfg)).collect(),
            for_each: function("std.par", "for_each"),
            canceled: function("std.task", "canceled"),
            yield_task: function("std.task", "yield"),
        }
    }

    pub fn check<'b>(&'b self, decls: &'b mut Declarations) -> CheckBody<'b> {
        CheckBody {
            workers: self,
            decls,
            left: BUDGET,
            spawn: false,
            subst: Subst::new(),
            active: BTreeSet::new(),
            helpers: BTreeSet::new(),
            decision: SpawnEligibility {
                reason: WorkerReason::Compute,
                polls_cancellation: false,
            },
        }
    }

    /// Only a direct call to the standard declaration can bypass the
    /// generic body. Its function-pointer instantiation may also have
    /// other callers supplying entirely different functions.
    pub fn split(
        &self,
        decls: &mut Declarations,
        caller: &Cfg,
        block: &BlockData,
        subst: &Subst,
    ) -> Option<(SplitRoute, BTreeSet<WorkerInstance>)> {
        let (f, operand, target) = match &block.term {
            Terminator::ParFor {
                stmt,
                split: Some(f),
                iterand: ParIterand::Value(op),
                ..
            } => (f.as_ref(), op, SplitTarget::Loop(*stmt)),
            Terminator::Call {
                target: CallTarget::Fn { fn_ref, .. },
                args,
                ..
            } if self.for_each == Some(fn_ref.def) => {
                let [input, callback] = args.as_slice() else {
                    return None;
                };
                (
                    fn_ref.as_ref(),
                    input,
                    SplitTarget::ForEach(named_function(caller, block, callback)),
                )
            }
            _ => return None,
        };
        let mut check = self.check(decls);
        let result = check.check_split(caller, subst, f, operand, target);
        Some(match result {
            Ok(source) => (SplitRoute::Pool(source), check.helpers),
            Err(reason) => (SplitRoute::Inline(reason), BTreeSet::new()),
        })
    }

    /// After Send/Sync and lifetime checks, admit only bounded thunk records.
    pub fn spawn(
        &self,
        decls: &mut Declarations,
        target: &CallTarget,
        caller: Option<&Subst>,
        unsafe_: bool,
    ) -> (SpawnEligibility, BTreeSet<WorkerInstance>) {
        let mut check = self.check(decls);
        check.spawn = true;
        check.left = SPAWN_BUDGET;
        if unsafe_ {
            check.reject(WorkerReason::UnsafeOrForeign);
        }
        if let Some(caller) = caller.filter(|s| s.map.values().all(|a| concrete(check.decls, a))) {
            check.subst = caller.clone();
            if let CallTarget::Fn { fn_ref, .. } = target {
                check.callee(fn_ref);
            } else {
                check.reject(WorkerReason::Indirect);
            }
        } else {
            // A checked generic template can have no concrete callers.
            check.reject(WorkerReason::Generic);
        }
        (check.decision, check.helpers)
    }
}

// A bare named function is materialized then snapshotted for the call.
// Follow only whole compiler-temporary copies in this same block. Stop at
// any other operation; in particular never reason about a mutable local,
// a merged path or a function passed to us through a parameter.
pub fn named_function<'a>(cfg: &Cfg, block: &'a BlockData, op: &'a Operand) -> Option<&'a FnRef> {
    let mut before = block.stmts.iter().rev();
    let mut value = op;
    loop {
        let p = match value {
            Operand::Const(Const::Fn { fn_ref, .. }) => return Some(fn_ref),
            Operand::Place(p, _) if p.proj.is_empty() => p,
            _ => return None,
        };
        let target = p.root()?;
        if cfg.local(target).kind != LocalKind::Temp {
            return None;
        }
        loop {
            match &before.next()?.kind {
                StmtKind::StorageStart(_) | StmtKind::StorageEnd(_) => {}
                StmtKind::Assign {
                    place,
                    value: Rvalue::Use(src),
                } if place.proj.is_empty() && cfg.local(place.root()?).kind == LocalKind::Temp => {
                    if place.root() == Some(target) {
                        value = src;
                        break;
                    }
                }
                _ => return None,
            }
        }
    }
}

enum SplitTarget<'a> {
    Loop(ingot_sema::hir::StmtId),
    ForEach(Option<&'a FnRef>),
}

pub struct CheckBody<'a> {
    workers: &'a WorkerBodies<'a>,
    decls: &'a mut Declarations,
    left: usize,
    spawn: bool,
    subst: Subst,
    active: BTreeSet<DefId>,
    pub helpers: BTreeSet<WorkerInstance>,
    decision: SpawnEligibility,
}

impl CheckBody<'_> {
    pub fn user_code(&self, def: DefId) -> bool {
        let sema = self.workers.sema;
        let package = sema.module(sema.def(def).module).package.0 as usize;
        self.workers.checked.contains(&package) && sema.packages[package].name != "std"
    }

    fn reject(&mut self, reason: WorkerReason) {
        self.decision.reason = self.decision.reason.max(reason);
    }

    // Polling is never supported inside parallel loops or reductions.
    pub fn accepts_body(&mut self, cfg: &Cfg) -> bool {
        self.body(cfg);
        self.decision.reason == WorkerReason::Compute
    }
    pub fn accepts_callee(&mut self, f: &FnRef) -> bool {
        self.callee(f);
        self.decision.reason == WorkerReason::Compute
    }

    fn resolve(&mut self, ty: TypeId) -> TypeId {
        if self.subst.is_empty() {
            ty
        } else {
            self.decls.instantiate(ty, &self.subst)
        }
    }

    // Count components conservatively through borrows, too. Decreasing
    // the limit on descent also rules out recursive aggregate types.
    pub fn parts(&mut self, ty: TypeId, limit: usize) -> Option<usize> {
        let ty = self.resolve(ty);
        self.shape(ty, limit, false)
    }

    // The type at this point already has the current function's arguments.
    // Data constructors have their own, independent field substitutions.
    fn shape(&mut self, ty: TypeId, limit: usize, owned: bool) -> Option<usize> {
        let mut left = limit.checked_sub(1)?;
        match self.decls.types.kind(ty).clone() {
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool => {}
            TyKind::Void if !owned => {}
            TyKind::Ref(_, ty) | TyKind::Slice(_, ty) if !owned => {
                left -= self.shape(ty, left, owned)?;
            }
            TyKind::Array(ty, count) => {
                let n = usize::try_from(count.as_len()?).ok()?;
                let size = self.shape(ty, left, owned)?;
                left = left.checked_sub(size.checked_mul(n)?)?;
            }
            TyKind::Tuple(types) => {
                for ty in types {
                    left -= self.shape(ty, left, owned)?;
                }
            }
            TyKind::Adt(def, args) if self.user_code(def) => {
                if !args.is_empty() && !self.spawn
                    || self.decls.generics_of(def).len() != args.len()
                    || !args.iter().all(|a| concrete(self.decls, a))
                {
                    return None;
                }
                let s = self.decls.struct_sig(def)?;
                if s.align.is_some()
                    || s.fields.len() > left
                    || s.fields.iter().any(|f| f.align.is_some())
                {
                    return None;
                }
                let fields = s.fields.iter().map(|f| f.ty).collect::<Vec<_>>();
                let subst = self.decls.subst_for(def, &args);
                for ty in fields {
                    let ty = if subst.is_empty() {
                        ty
                    } else {
                        self.decls.instantiate(ty, &subst)
                    };
                    left -= self.shape(ty, left, owned)?;
                }
            }
            _ => return None,
        }
        Some(limit - left)
    }

    fn check_split(
        &mut self,
        caller: &Cfg,
        subst: &Subst,
        f: &FnRef,
        operand: &Operand,
        target: SplitTarget<'_>,
    ) -> Result<ChunkSource, WorkerReason> {
        use WorkerReason::*;
        let owner = caller.key.owner;
        if !subst.is_empty() || !self.decls.generics_of(owner).is_empty() {
            return Err(Generic);
        }
        if self.decls.fn_sig(owner).is_some_and(|s| s.mods.unsafe_) {
            return Err(UnsafeOrForeign);
        }
        if !self.user_code(owner) {
            return Err(Unavailable);
        }
        let [GenericArg::Ty(iterator), GenericArg::Ty(arg)] = f.args.as_slice() else {
            return Err(Abi);
        };
        let Operand::Place(place, _) = operand else {
            return Err(Abi);
        };
        if !place.proj.is_empty() || caller.local(place.root().ok_or(Abi)?).ty != *iterator {
            return Err(Abi);
        }
        let source = self.chunk_source(*iterator)?;
        match target {
            SplitTarget::Loop(stmt) => {
                // A package-local child index is not stable across dependencies.
                let key = CfgKey {
                    owner,
                    body: BodyKey::ParFor(stmt),
                };
                let body = *self.workers.bodies.get(&key).ok_or(Unavailable)?;
                // The Split ABI includes the item and index even for omitted bindings.
                if body.params.iter().map(|id| body.local(*id).ty).ne([
                    *arg,
                    source.slice,
                    self.decls.types.i64_,
                ]) || body.ret != self.decls.types.void
                    || body.error.is_some()
                {
                    return Err(Abi);
                }
                self.helpers.insert((key, Subst::new()));
                self.body(body);
            }
            SplitTarget::ForEach(callback) => {
                let callback = callback.ok_or(Indirect)?;
                if !callback.args.is_empty() {
                    return Err(Generic);
                }
                let TyKind::FnPtr(ptr) = self.decls.types.kind(*arg) else {
                    return Err(Indirect);
                };
                let sig = self.decls.fn_sig(callback.def).ok_or(Unavailable)?;
                if ptr.ext
                    || ptr.error.is_some()
                    || ptr.params != [source.slice]
                    || ptr.ret != self.decls.types.void
                    || sig.error.is_some()
                    || sig.ret != ptr.ret
                    || sig
                        .params
                        .iter()
                        .map(|p| p.ty)
                        .ne(ptr.params.iter().copied())
                {
                    return Err(Abi);
                }
                self.callee(callback);
            }
        }
        if self.decision.reason != Compute {
            return Err(self.decision.reason);
        }
        Ok(source)
    }

    // Verify both nominal identity and the exact private record the native
    // wrapper unpacks. Apply the ordinary data bound even to ignored items.
    fn chunk_source(&mut self, iterator: TypeId) -> Result<ChunkSource, WorkerReason> {
        use WorkerReason::*;
        let sema = self.workers.sema;
        let module = sema.module(*sema.module_paths.get("std.par").ok_or(Unavailable)?);
        let TyKind::Adt(def, args) = self.decls.types.kind(iterator).clone() else {
            return Err(UnsupportedSplit);
        };
        let m = if module.types.get("Chunks") == Some(&def) {
            Mutability::Shared
        } else if module.types.get("ChunksMut") == Some(&def) {
            Mutability::Mut
        } else {
            return Err(UnsupportedSplit);
        };
        let [GenericArg::Ty(elem)] = args.as_slice() else {
            return Err(Abi);
        };
        let ty = self.decls.struct_sig(def).ok_or(Abi)?;
        let [rest, width] = ty.fields.as_slice() else {
            return Err(Abi);
        };
        if ty.kind != ingot_syntax::ast::StructKind::Plain
            || ty.align.is_some()
            || ty
                .fields
                .iter()
                .any(|f| f.public || f.pkg || f.align.is_some())
            || rest.name != "rest"
            || width.name != "width"
            || width.ty != self.decls.types.i64_
        {
            return Err(Abi);
        }
        let rest = rest.ty;
        let subst = self.decls.subst_for(def, &args);
        let rest = self.decls.instantiate(rest, &subst);
        let slice = self.decls.types.intern(TyKind::Slice(m, *elem));
        let optional_rest = m == Mutability::Mut;
        let expected = if optional_rest {
            self.decls.types.intern(TyKind::Optional(slice))
        } else {
            slice
        };
        if rest != expected {
            return Err(Abi);
        }
        if !self.decls.props(slice).send.is_yes() || self.parts(slice, MAX_PARTS).is_none() {
            return Err(UnsupportedData);
        }
        Ok(ChunkSource {
            slice,
            optional_rest,
        })
    }

    fn spawn_abi(&mut self, sig: &FnSig) -> bool {
        sig.error.is_none()
            && sig.params.len() <= 16
            && (sig.ret == self.decls.types.void || self.shape(sig.ret, MAX_PARTS, true).is_some())
            && sig
                .params
                .iter()
                .all(|p| match *self.decls.types.kind(p.ty) {
                    TyKind::Slice(_, elem) => self.shape(elem, MAX_PARTS - 1, true).is_some(),
                    _ => self.shape(p.ty, MAX_PARTS, true).is_some(),
                })
    }

    // Reserve two materializations of each aggregate in the signature.
    // Natural layout needs at most eight bytes per part, including
    // padding. The 128-byte unit allows for scalarization and spills.
    // Scalars and descriptors already have frame and local charges.
    fn aggregate_copies(&mut self, sig: &FnSig) {
        for ty in sig.params.iter().map(|p| p.ty).chain([sig.ret]) {
            if matches!(
                self.decls.types.kind(ty),
                TyKind::Adt(..) | TyKind::Tuple(_) | TyKind::Array(..)
            ) {
                let Some(n) = self.shape(ty, MAX_PARTS, false) else {
                    return self.reject(WorkerReason::UnsupportedData);
                };
                if self.left < 2 * n {
                    self.left = 0;
                    return self.reject(WorkerReason::Budget);
                }
                self.left -= 2 * n;
            }
        }
    }

    // Keep inspecting calls after a rejection so a poll and a blocking
    // operation are reported independently of their order. Bound the walk
    // even for recursive call graphs, repeated calls and partial programs.
    fn body(&mut self, cfg: &Cfg) {
        use WorkerReason::*;
        if self.left < FRAME {
            self.reject(Budget);
            return;
        }
        self.left -= FRAME;
        if cfg.error.is_some() || self.parts(cfg.ret, MAX_PARTS).is_none() {
            self.reject(UnsupportedData);
        }
        for local in &cfg.locals {
            let ty = self.resolve(local.ty);
            let mut n = self.shape(ty, MAX_PARTS, false).unwrap_or_else(|| {
                self.reject(UnsupportedData);
                1
            });
            // The element shape must pass the same bound, but a slice
            // local holds only its pointer and length.
            if self.spawn && matches!(self.decls.types.kind(ty), TyKind::Slice(..)) {
                n = 2;
            }
            if n > self.left {
                self.reject(Budget);
                return;
            }
            self.left -= n;
        }
        for block in &cfg.blocks {
            if self.left <= block.stmts.len() {
                self.reject(Budget);
                return;
            }
            self.left -= block.stmts.len() + 1;
            for stmt in &block.stmts {
                if matches!(stmt.kind, StmtKind::EnterUnsafe) {
                    self.reject(UnsafeOrForeign);
                } else if !self.statement(&stmt.kind) {
                    self.reject(Unsupported);
                }
            }
            match &block.term {
                Terminator::Goto(_) | Terminator::Unreachable => {}
                Terminator::Branch { cond, .. } if self.operand(cond) => {}
                Terminator::Return { value, .. } if value.iter().all(|v| self.operand(v)) => {}
                Terminator::Call {
                    target: CallTarget::Fn { fn_ref, .. },
                    args,
                    dest,
                    ..
                } => {
                    if !args.iter().all(|a| self.operand(a)) || !dest.iter().all(|p| self.place(p))
                    {
                        self.reject(Unsupported);
                    }
                    self.callee(fn_ref);
                }
                Terminator::Call { .. } => self.reject(Indirect),
                Terminator::ScopeWait { .. }
                | Terminator::Select { .. }
                | Terminator::ParFor { .. } => self.reject(YieldOrPark),
                _ => self.reject(Unsupported),
            }
        }
    }

    fn callee(&mut self, f: &FnRef) {
        use WorkerReason::*;
        let def = f.def;
        let Some(sig) = self.decls.fn_sig(def) else {
            return self.reject(Unavailable);
        };
        if sig.mods.unsafe_ || sig.mods.export || sig.abi.is_some() {
            return self.reject(UnsafeOrForeign);
        }
        if sig.mods.waitable
            || Some(def) == self.workers.yield_task
            || crate::cost::park_call(self.decls, self.workers.sema, def)
        {
            return self.reject(YieldOrPark);
        }
        if matches!(
            f.source,
            FnSource::Interface {
                via: InterfaceVia::Dyn,
                ..
            }
        ) {
            return self.reject(Indirect);
        }
        if !self.spawn && !f.args.is_empty() {
            return self.reject(Generic);
        }
        if !matches!(f.source, FnSource::Free) || sig.mods.kernel || !sig.has_body {
            return self.reject(Unsupported);
        }
        let mut sig = sig.clone();
        // Use phase 11a's exact substitution. Calls in the callee must
        // resolve against its own arguments, then restore the caller's.
        let subst = if self.spawn {
            let Some(key) =
                crate::instances::callee_key(self.workers.sema, self.decls, f, &self.subst)
            else {
                return self.reject(Unavailable);
            };
            if key.subst.map.len() != self.decls.generics_of(def).len()
                || !key.subst.map.values().all(|a| concrete(self.decls, a))
            {
                return self.reject(Generic);
            }
            key.subst
        } else {
            Subst::new()
        };
        let saved = std::mem::replace(&mut self.subst, subst);
        if self.spawn {
            sig.ret = self.resolve(sig.ret);
            for p in &mut sig.params {
                p.ty = self.resolve(p.ty);
            }
            if self.active.is_empty() {
                if self.spawn_abi(&sig) {
                    // The runtime reserve covers scalar/descriptor staging.
                    // Charge aggregate locals and record copies separately.
                    self.aggregate_copies(&sig);
                } else {
                    self.reject(Abi);
                }
            }
        }
        self.function(def, &sig);
        self.subst = saved;
    }

    fn function(&mut self, def: DefId, sig: &FnSig) {
        use WorkerReason::*;
        if Some(def) == self.workers.canceled {
            self.decision.polls_cancellation = true;
            return self.reject(Polling);
        }
        if !self.user_code(def) {
            return self.reject(Unsupported);
        }
        let Some(body) = self
            .workers
            .bodies
            .get(&CfgKey {
                owner: def,
                body: BodyKey::Item,
            })
            .copied()
        else {
            return self.reject(Unavailable);
        };
        // Even a cycle that changes its generic arguments stays local.
        if !self.active.insert(def) {
            return self.reject(Recursion);
        }
        if self.spawn {
            self.aggregate_copies(sig);
        }
        self.helpers.insert((body.key, self.subst.clone()));
        self.body(body);
        self.active.remove(&def);
    }

    fn statement(&mut self, stmt: &StmtKind) -> bool {
        match stmt {
            StmtKind::StorageStart(_) | StmtKind::StorageEnd(_) => true,
            StmtKind::Assign { place, value } => self.place(place) && self.value(value),
            StmtKind::Use(op) => self.operand(op),
            StmtKind::IterConsumed(p) => self.place(p),
            StmtKind::Check(c) => {
                matches!(
                    c.kind,
                    CheckKind::Bounds(BoundsKind::Index | BoundsKind::Slice)
                        | CheckKind::Overflow
                        | CheckKind::Division
                        | CheckKind::Shift
                        | CheckKind::Narrow
                ) && c.place.iter().chain(&c.places).all(|p| self.place(p))
                    && c.lo
                        .iter()
                        .chain(&c.hi)
                        .chain(&c.operands)
                        .all(|op| self.operand(op))
            }
            _ => false,
        }
    }

    fn value(&mut self, value: &Rvalue) -> bool {
        match value {
            Rvalue::Use(op)
            | Rvalue::Unary { operand: op, .. }
            | Rvalue::Cast { operand: op, .. } => self.operand(op),
            Rvalue::Binary { lhs, rhs, .. } => self.operand(lhs) && self.operand(rhs),
            Rvalue::Borrow { place, .. }
            | Rvalue::Reborrow { place, .. }
            | Rvalue::SliceLen(place) => self.place(place),
            Rvalue::SliceElem { base, index } => self.place(base) && self.operand(index),
            Rvalue::Slice { base, lo, hi, .. } => {
                self.place(base) && self.operand(lo) && self.operand(hi)
            }
            Rvalue::Aggregate { ty, fields, .. } => {
                self.parts(*ty, MAX_PARTS).is_some() && fields.iter().all(|op| self.operand(op))
            }
            Rvalue::Builtin { name, args, .. } => {
                matches!(
                    name.as_str(),
                    "sqrt"
                        | "abs"
                        | "min"
                        | "max"
                        | "fma"
                        | "floor"
                        | "ceil"
                        | "round"
                        | "narrow"
                        | "nearest"
                        | "wrap"
                        | "sat"
                        | "div_or"
                        | "rem_or"
                ) && args
                    .iter()
                    .all(|a| matches!(a, BuiltinArg::Value(op) if self.operand(op)))
            }
            _ => false,
        }
    }

    fn place(&mut self, p: &Place) -> bool {
        p.root().is_some()
            && p.proj.iter().all(|proj| match proj {
                Projection::Index(op) => self.operand(op),
                Projection::Deref | Projection::Field { .. } | Projection::TupleField(_) => true,
                _ => false,
            })
    }

    pub fn operand(&mut self, op: &Operand) -> bool {
        match op {
            Operand::Place(p, _) => self.place(p),
            Operand::Const(c) => match c {
                Const::Int { .. } | Const::Float { .. } | Const::Bool(_) | Const::Unit => true,
                Const::Zero { ty, .. } => self.parts(*ty, MAX_PARTS).is_some(),
                Const::Named { def, .. } => {
                    let Some(ItemSig::Const(c)) = self.decls.item(*def) else {
                        return false;
                    };
                    self.parts(c.ty, MAX_PARTS).is_some()
                }
                Const::Param { def, .. } if self.spawn => self.subst.get(*def).is_some_and(|arg| {
                    matches!(arg, GenericArg::Const(_)) && concrete(self.decls, arg)
                }),
                Const::Expr { id, .. } if self.spawn => {
                    let arg = self
                        .decls
                        .types
                        .subst_arg(&GenericArg::Const(ConstArg::Expr(*id)), &self.subst);
                    concrete(self.decls, &arg)
                }
                _ => false,
            },
        }
    }
}
