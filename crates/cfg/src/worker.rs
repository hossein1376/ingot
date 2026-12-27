//! Positive, bounded worker admission on checked, check-removed bodies.
//! Cost queries can inspect an unlinked library. Native emission supplies
//! only the bodies of instances that made it through discovery.

use crate::instances::{InstanceKey, callee_key, closure_instance_key};
use crate::model::*;
use ingot_sema::defs::{DefId, ModuleData, Sema};
use ingot_sema::sigs::{Declarations, FnSig, ItemSig};
use ingot_sema::ty::{ConstArg, FnKind, GenericArg, Mutability, Subst, TyKind, TypeId};
use ingot_sema::typed::{FnRef, FnSource, InterfaceVia};
use std::collections::{BTreeMap, BTreeSet};

mod sort;
pub use sort::SortPlan;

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
    pub fn route(self) -> &'static str {
        if self == Self::Compute {
            "pool-eligible"
        } else {
            "inline"
        }
    }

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

/// A checked Chunks or ChunksMut remainder. Validate the optional tag
/// before reading the latter's slice.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChunkLeaf {
    pub slice: TypeId,
    pub optional_rest: bool,
}

/// Checked mapping from a dispatch ordinal to one complete item. Every
/// node records its own item type for layout-driven tuple construction.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChunkSource {
    pub item: TypeId,
    pub kind: ChunkKind,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ChunkKind {
    Leaf(ChunkLeaf),
    Zip(Box<[ChunkSource; 2]>),
    Enumerate(Box<ChunkSource>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SplitRoute {
    Pool(ChunkSource),
    Inline(WorkerReason),
}

impl SplitRoute {
    pub fn route(&self) -> &'static str {
        self.reason().route()
    }

    pub fn reason(&self) -> WorkerReason {
        match self {
            Self::Pool(_) => WorkerReason::Compute,
            Self::Inline(reason) => *reason,
        }
    }
}

/// A specialized for_each or try_each uses this checked instance. Direct
/// loops already identify their own item body in the terminator.
#[derive(Clone)]
pub struct SplitPlan {
    pub route: SplitRoute,
    pub callback: Option<InstanceKey>,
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
    try_each: Option<DefId>,
    sort: Option<DefId>,
    sort_by: Option<DefId>,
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
            try_each: function("std.par", "try_each"),
            sort: function("std.par", "sort"),
            sort_by: function("std.par", "sort_by"),
            canceled: function("std.task", "canceled"),
            yield_task: function("std.task", "yield"),
        }
    }

    pub fn check<'b>(&'b self, decls: &'b mut Declarations) -> CheckBody<'b> {
        CheckBody {
            workers: self,
            decls,
            left: BUDGET,
            mode: Mode::Loop,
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
    ) -> Option<(SplitPlan, BTreeSet<WorkerInstance>)> {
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
            } if self.for_each == Some(fn_ref.def) || self.try_each == Some(fn_ref.def) => {
                let [input, callback] = args.as_slice() else {
                    return None;
                };
                (
                    fn_ref.as_ref(),
                    input,
                    SplitTarget::ForEach(block, callback),
                )
            }
            _ => return None,
        };
        let mut check = self.check(decls);
        let result = check.check_split(caller, subst, f, operand, target);
        let (route, callback) = match result {
            Ok((source, callback)) => (SplitRoute::Pool(source), callback),
            Err(reason) => {
                check.helpers.clear();
                (SplitRoute::Inline(reason), None)
            }
        };
        Some((SplitPlan { route, callback }, check.helpers))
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
        check.mode = Mode::Spawn;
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
    ForEach(&'a BlockData, &'a Operand),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Loop,
    ForEach,
    TryEach,
    Sort,
    Spawn,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Shape {
    Local,
    Owned,
    Capture,
}

pub struct CheckBody<'a> {
    workers: &'a WorkerBodies<'a>,
    decls: &'a mut Declarations,
    left: usize,
    mode: Mode,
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
        self.shape(ty, limit, Shape::Local)
    }

    // The type at this point already has the current function's arguments.
    // Data constructors have their own, independent field substitutions.
    fn shape(&mut self, ty: TypeId, limit: usize, shape: Shape) -> Option<usize> {
        let mut left = limit.checked_sub(1)?;
        match self.decls.types.kind(ty).clone() {
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool => {}
            TyKind::Adt(def, _)
                if self.mode == Mode::Sort && Some(def) == self.decls.builtins.ordering => {}
            TyKind::Adt(..)
                if self.mode == Mode::Sort && shape == Shape::Local && self.heap_string(ty) =>
            {
                // List[u8, Heap] stores a data pointer, length and capacity.
                left = left.checked_sub(2)?;
            }
            TyKind::Void if shape == Shape::Local => {}
            TyKind::Ref(m, ty) | TyKind::Slice(m, ty)
                if shape == Shape::Local
                    || (shape == Shape::Capture && m == Mutability::Shared) =>
            {
                left -= self.shape(ty, left, shape)?;
            }
            TyKind::Array(ty, count) => {
                let n = usize::try_from(count.as_len()?).ok()?;
                let size = self.shape(ty, left, shape)?;
                left = left.checked_sub(size.checked_mul(n)?)?;
            }
            TyKind::Tuple(types) => {
                for ty in types {
                    left -= self.shape(ty, left, shape)?;
                }
            }
            TyKind::Result(ok, err) if self.mode == Mode::TryEach && shape == Shape::Local => {
                left -= self.shape(ok, left, shape)?;
                left -= self.shape(err, left, shape)?;
            }
            TyKind::Adt(def, args) if self.user_code(def) => {
                if !args.is_empty() && self.mode == Mode::Loop
                    || self.decls.generics_of(def).len() != args.len()
                    || !args.iter().all(|a| concrete(self.decls, a))
                {
                    return None;
                }
                let fields = if let Some(s) = self.decls.struct_sig(def) {
                    if s.align.is_some()
                        || s.fields.len() > left
                        || s.fields.iter().any(|f| f.align.is_some())
                    {
                        return None;
                    }
                    s.fields.iter().map(|f| f.ty).collect::<Vec<_>>()
                } else if self.mode == Mode::TryEach {
                    // Bound all possible payloads together, including
                    // intermediate values used to propagate a helper error.
                    let e = self.decls.enum_sig(def)?;
                    if e.variants.len() > MAX_PARTS {
                        return None;
                    }
                    e.variants.iter().filter_map(|v| v.payload).collect()
                } else {
                    return None;
                };
                let subst = self.decls.subst_for(def, &args);
                for ty in fields {
                    let ty = if subst.is_empty() {
                        ty
                    } else {
                        self.decls.instantiate(ty, &subst)
                    };
                    left -= self.shape(ty, left, shape)?;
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
    ) -> Result<(ChunkSource, Option<InstanceKey>), WorkerReason> {
        use WorkerReason::*;
        let owner = caller.key.owner;
        if matches!(target, SplitTarget::ForEach(..)) {
            if !self
                .decls
                .generics_of(owner)
                .iter()
                .all(|g| subst.get(g.def).is_some())
                || !subst.map.values().all(|a| concrete(self.decls, a))
            {
                return Err(Generic);
            }
            self.mode = if self.workers.try_each == Some(f.def) {
                Mode::TryEach
            } else {
                Mode::ForEach
            };
            self.subst = subst.clone();
        } else if !subst.is_empty() || !self.decls.generics_of(owner).is_empty() {
            return Err(Generic);
        }
        if self.decls.fn_sig(owner).is_some_and(|s| s.mods.unsafe_) {
            return Err(UnsafeOrForeign);
        }
        if !self.user_code(owner) {
            return Err(Unavailable);
        }
        use GenericArg::Ty;
        let (iterator, arg, error) = match f.args.as_slice() {
            [Ty(it), Ty(arg)] if self.mode != Mode::TryEach => (it, arg, None),
            [Ty(it), Ty(e), Ty(arg)] if self.mode == Mode::TryEach => {
                let err = self.resolve(*e);
                self.error_parts(err).ok_or(UnsupportedData)?;
                (it, arg, Some(err))
            }
            _ => return Err(Abi),
        };
        let Operand::Place(place, _) = operand else {
            return Err(Abi);
        };
        let iterator = self.resolve(*iterator);
        if !place.proj.is_empty()
            || self.resolve(caller.local(place.root().ok_or(Abi)?).ty) != iterator
        {
            return Err(Abi);
        }
        let source = self.chunk_source(iterator)?;
        let callback = match target {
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
                    source.item,
                    self.decls.types.i64_,
                ]) || body.ret != self.decls.types.void
                    || body.error.is_some()
                {
                    return Err(Abi);
                }
                self.helpers.insert((key, Subst::new()));
                self.body(body);
                None
            }
            SplitTarget::ForEach(block, op) => {
                let arg = self.resolve(*arg);
                Some(self.check_callback(caller, block, op, arg, source.item, error)?)
            }
        };
        if self.decision.reason != Compute {
            return Err(self.decision.reason);
        }
        Ok((source, callback))
    }

    fn check_callback(
        &mut self,
        caller: &Cfg,
        block: &BlockData,
        op: &Operand,
        arg: TypeId,
        item_ty: TypeId,
        error: Option<TypeId>,
    ) -> Result<InstanceKey, WorkerReason> {
        use WorkerReason::*;
        let sema = self.workers.sema;
        let (params, result) = if self.mode == Mode::Sort {
            let param = self
                .decls
                .types
                .intern(TyKind::Ref(Mutability::Shared, item_ty));
            let ordering = self.decls.builtins.ordering.ok_or(Unavailable)?;
            (
                vec![param, param],
                self.decls.types.intern(TyKind::Adt(ordering, vec![])),
            )
        } else {
            (vec![item_ty], self.decls.types.void)
        };
        match self.decls.types.kind(arg).clone() {
            TyKind::FnPtr(ptr) => {
                let f = named_function(caller, block, op).ok_or(Indirect)?;
                let key = self.checked_callee(f)?;
                let sig = self.decls.fn_sig(f.def).ok_or(Unavailable)?;
                let sig = sig.clone();
                let err = sig.error.map(|e| self.decls.instantiate(e, &key.subst));
                if ptr.ext
                    || ptr.error != error
                    || ptr.params != params
                    || ptr.ret != result
                    || err != error
                    || self.decls.instantiate(sig.ret, &key.subst) != ptr.ret
                    || sig
                        .params
                        .iter()
                        .map(|p| self.decls.instantiate(p.ty, &key.subst))
                        .ne(params)
                {
                    return Err(Abi);
                }
                Ok(key)
            }
            TyKind::Closure(owner, index, args) => {
                // A concrete closure type identifies one body even when passed
                // through a generic F. Its actual captured values remain in
                // the caller's snapshot until the synchronous barrier.
                let Operand::Place(p, _) = op else {
                    return Err(Abi);
                };
                if !p.proj.is_empty() || self.resolve(caller.local(p.root().ok_or(Abi)?).ty) != arg
                {
                    return Err(Abi);
                }
                let key = closure_instance_key(sema, self.decls, arg).ok_or(Unavailable)?;
                let sig = self
                    .decls
                    .closure_sigs
                    .get(&(owner, index))
                    .ok_or(Unavailable)?;
                if sig.kind != FnKind::Fn
                    || sig.params.len() != args.len()
                    || key.subst.map.len() != args.len()
                {
                    return Err(Abi);
                }
                if !args.iter().all(|a| concrete(self.decls, a)) {
                    return Err(Generic);
                }
                if !self.user_code(owner) {
                    return Err(Unavailable);
                }
                if self.decls.fn_sig(owner).is_some_and(|s| s.mods.unsafe_) {
                    return Err(UnsafeOrForeign);
                }
                let cfg_key = key.cfg_key().ok_or(Abi)?;
                let body = *self.workers.bodies.get(&cfg_key).ok_or(Unavailable)?;
                self.subst = key.subst.clone();
                let [env, items @ ..] = body.params.as_slice() else {
                    return Err(Abi);
                };
                let shared = self
                    .decls
                    .types
                    .intern(TyKind::Ref(Mutability::Shared, arg));
                if self.resolve(body.closure_ty.ok_or(Abi)?) != arg
                    || self.resolve(body.local(*env).ty) != shared
                    || items
                        .iter()
                        .map(|i| self.resolve(body.local(*i).ty))
                        .ne(params)
                    || body.error.map(|e| self.resolve(e)) != error
                    || self.resolve(body.ret) != result
                {
                    return Err(Abi);
                }
                let mut remaining = MAX_PARTS - 1;
                for field in &body.closure_fields {
                    let ty = self.resolve(field.ty);
                    if !self.decls.props(ty).sync.is_yes() {
                        return Err(UnsupportedData);
                    }
                    remaining -= self
                        .shape(ty, remaining, Shape::Capture)
                        .ok_or(UnsupportedData)?;
                }
                self.helpers.insert((cfg_key, key.subst.clone()));
                self.body(body);
                Ok(key)
            }
            _ => Err(Indirect),
        }
    }

    // Verify both nominal identity and the exact private records unpacked
    // by the native wrapper. Apply the data bound to the whole item, even
    // when the loop ignores one or both components.
    fn chunk_source(&mut self, iterator: TypeId) -> Result<ChunkSource, WorkerReason> {
        use WorkerReason::*;
        let sema = self.workers.sema;
        let module = sema.module(*sema.module_paths.get("std.par").ok_or(Unavailable)?);
        let mut remaining = MAX_PARTS;
        let source = self.chunk_tree(module, iterator, &mut remaining)?;
        if !self.decls.props(source.item).send.is_yes() {
            return Err(UnsupportedData);
        }
        Ok(source)
    }

    // Charge exactly the item shape as we build it. Reserve each tuple
    // and index before descending, so both depth and total work are bounded
    // even when generic substitutions repeat the same large subtree.
    fn chunk_tree(
        &mut self,
        module: &ModuleData,
        iterator: TypeId,
        remaining: &mut usize,
    ) -> Result<ChunkSource, WorkerReason> {
        use WorkerReason::*;
        let TyKind::Adt(def, args) = self.decls.types.kind(iterator).clone() else {
            return Err(UnsupportedSplit);
        };
        if module.types.get("Zip") == Some(&def) {
            let [GenericArg::Ty(a), GenericArg::Ty(b)] = args.as_slice() else {
                return Err(Abi);
            };
            *remaining = remaining.checked_sub(1).ok_or(UnsupportedData)?;
            if self.split_fields(def, &args, ["a", "b"])? != [*a, *b] {
                return Err(Abi);
            }
            let first = self.chunk_tree(module, *a, remaining)?;
            let second = self.chunk_tree(module, *b, remaining)?;
            let item = self
                .decls
                .types
                .intern(TyKind::Tuple(vec![first.item, second.item]));
            return Ok(ChunkSource {
                item,
                kind: ChunkKind::Zip(Box::new([first, second])),
            });
        }
        if module.types.get("Enumerate") == Some(&def) {
            let [GenericArg::Ty(xs)] = args.as_slice() else {
                return Err(Abi);
            };
            *remaining = remaining.checked_sub(2).ok_or(UnsupportedData)?;
            let index = self.decls.types.i64_;
            if self.split_fields(def, &args, ["xs", "base"])? != [*xs, index] {
                return Err(Abi);
            }
            let inner = self.chunk_tree(module, *xs, remaining)?;
            let item = self
                .decls
                .types
                .intern(TyKind::Tuple(vec![index, inner.item]));
            return Ok(ChunkSource {
                item,
                kind: ChunkKind::Enumerate(Box::new(inner)),
            });
        }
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
        let [rest, width] = self.split_fields(def, &args, ["rest", "width"])?;
        let slice = self.decls.types.intern(TyKind::Slice(m, *elem));
        let optional_rest = m == Mutability::Mut;
        let expected = if optional_rest {
            self.decls.types.intern(TyKind::Optional(slice))
        } else {
            slice
        };
        if rest != expected || width != self.decls.types.i64_ {
            return Err(Abi);
        }
        *remaining -= self
            .shape(slice, *remaining, Shape::Local)
            .ok_or(UnsupportedData)?;
        Ok(ChunkSource {
            item: slice,
            kind: ChunkKind::Leaf(ChunkLeaf {
                slice,
                optional_rest,
            }),
        })
    }

    fn split_fields(
        &mut self,
        def: DefId,
        args: &[GenericArg],
        names: [&str; 2],
    ) -> Result<[TypeId; 2], WorkerReason> {
        use WorkerReason::Abi;
        let ty = self.decls.struct_sig(def).ok_or(Abi)?;
        let [first, second] = ty.fields.as_slice() else {
            return Err(Abi);
        };
        if ty.kind != ingot_syntax::ast::StructKind::Plain
            || ty.align.is_some()
            || ty
                .fields
                .iter()
                .zip(names)
                .any(|(f, name)| f.name != name || f.public || f.pkg || f.align.is_some())
        {
            return Err(Abi);
        }
        let fields = [first.ty, second.ty];
        let subst = self.decls.subst_for(def, args);
        Ok(fields.map(|ty| self.decls.instantiate(ty, &subst)))
    }

    fn spawn_abi(&mut self, sig: &FnSig) -> bool {
        sig.error.is_none()
            && sig.params.len() <= 16
            && (sig.ret == self.decls.types.void
                || self.shape(sig.ret, MAX_PARTS, Shape::Owned).is_some())
            && sig
                .params
                .iter()
                .all(|p| match *self.decls.types.kind(p.ty) {
                    TyKind::Slice(_, elem) => {
                        self.shape(elem, MAX_PARTS - 1, Shape::Owned).is_some()
                    }
                    _ => self.shape(p.ty, MAX_PARTS, Shape::Owned).is_some(),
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
                let Some(n) = self.shape(ty, MAX_PARTS, Shape::Local) else {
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

    // A losing error can be dropped by its worker. A winning error
    // outlives the callback, and may be read on a different thread.
    fn error_parts(&mut self, ty: TypeId) -> Option<usize> {
        if self.mode != Mode::TryEach {
            return None;
        }
        let parts = self.shape(ty, MAX_PARTS, Shape::Owned)?;
        let props = self.decls.props(ty);
        (props.send.is_yes() && props.owned().is_yes() && props.discard().is_yes()).then_some(parts)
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
        if let Some(err) = cfg.error {
            let err = self.resolve(err);
            if let Some(parts) = self.error_parts(err) {
                // Reserve the tagged result and its ABI spill/copy.
                let Some(left) = self.left.checked_sub(2 * (1 + parts)) else {
                    return self.reject(Budget);
                };
                self.left = left;
            } else {
                self.reject(UnsupportedData);
            }
        }
        if self.parts(cfg.ret, MAX_PARTS).is_none() {
            self.reject(UnsupportedData);
        }
        for (i, local) in cfg.locals.iter().enumerate() {
            let ty = self.resolve(local.ty);
            // check_callback verified this shared capture-record pointer and
            // bounded its fields. It occupies just one slot on a worker.
            let env = matches!(self.mode, Mode::ForEach | Mode::TryEach | Mode::Sort)
                && cfg.closure_ty.is_some()
                && cfg.params.first() == Some(&(i as Local));
            let parts = if env {
                Some(1)
            } else {
                self.shape(ty, MAX_PARTS, Shape::Local)
            };
            let mut n = parts.unwrap_or_else(|| {
                self.reject(UnsupportedData);
                1
            });
            // The element shape must pass the same bound, but a slice
            // local holds only its pointer and length.
            if self.mode == Mode::Spawn && matches!(self.decls.types.kind(ty), TyKind::Slice(..)) {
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
                Terminator::Switch { value, .. }
                    if self.mode == Mode::TryEach && self.operand(value) => {}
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
        if self.mode == Mode::Sort
            && let FnSource::Interface {
                interface,
                self_ty,
                via,
                ..
            } = &f.source
            && Some(*interface) == self.decls.builtins.ord
            && !matches!(via, InterfaceVia::Dyn)
        {
            let ty = self.resolve(*self_ty);
            if let Err(reason) = self.check_ord(ty) {
                self.reject(reason);
            }
            return;
        }
        if let Err(reason) = self.checked_callee(f) {
            self.reject(reason);
        }
    }

    // Return the exact key used for transitive checks. A named for_each
    // callback must also use it for ABI validation and native dispatch.
    fn checked_callee(&mut self, f: &FnRef) -> Result<InstanceKey, WorkerReason> {
        use WorkerReason::*;
        let def = f.def;
        let Some(sig) = self.decls.fn_sig(def) else {
            return Err(Unavailable);
        };
        if sig.mods.unsafe_ || sig.mods.export || sig.abi.is_some() {
            return Err(UnsafeOrForeign);
        }
        if sig.mods.waitable
            || Some(def) == self.workers.yield_task
            || crate::cost::park_call(self.decls, self.workers.sema, def)
        {
            return Err(YieldOrPark);
        }
        if matches!(
            f.source,
            FnSource::Interface {
                via: InterfaceVia::Dyn,
                ..
            }
        ) {
            return Err(Indirect);
        }
        if self.mode == Mode::Loop && !f.args.is_empty() {
            return Err(Generic);
        }
        if !matches!(f.source, FnSource::Free) || sig.mods.kernel || !sig.has_body {
            return Err(Unsupported);
        }
        let mut sig = sig.clone();
        // Use phase 11a's exact substitution. Calls in the callee must
        // resolve against its own arguments, then restore the caller's.
        let mut key =
            callee_key(self.workers.sema, self.decls, f, &self.subst).ok_or(Unavailable)?;
        if key.subst.map.len() != self.decls.generics_of(def).len()
            || !key.subst.map.values().all(|a| concrete(self.decls, a))
        {
            return Err(Generic);
        }
        std::mem::swap(&mut self.subst, &mut key.subst);
        if self.mode != Mode::Loop {
            sig.ret = self.resolve(sig.ret);
            for p in &mut sig.params {
                p.ty = self.resolve(p.ty);
            }
            if self.mode == Mode::Spawn && self.active.is_empty() {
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
        std::mem::swap(&mut self.subst, &mut key.subst);
        Ok(key)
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
        if self.mode != Mode::Loop {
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
            StmtKind::Variant { place, .. } if self.mode == Mode::TryEach => self.place(place),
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
            Rvalue::Discriminant(p) if self.mode == Mode::TryEach => self.place(p),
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
                Projection::Payload { .. } => self.mode == Mode::TryEach,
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
                Const::Param { def, .. } if self.mode != Mode::Loop => {
                    self.subst.get(*def).is_some_and(|arg| {
                        matches!(arg, GenericArg::Const(_)) && concrete(self.decls, arg)
                    })
                }
                Const::Expr { id, .. } if self.mode != Mode::Loop => {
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
