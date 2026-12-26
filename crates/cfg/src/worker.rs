//! Positive, bounded worker admission on checked, check-removed bodies.
//! Cost queries can inspect an unlinked library. Native emission supplies
//! only the bodies of instances that made it through discovery.

use crate::model::*;
use ingot_sema::defs::{DefId, Sema};
use ingot_sema::sigs::{Declarations, FnSig, ItemSig};
use ingot_sema::ty::{TyKind, TypeId};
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
pub enum SpawnReason {
    Compute,
    Polling,
    Unsupported,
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

impl SpawnReason {
    pub fn name(self) -> &'static str {
        match self {
            Self::Compute => "compute",
            Self::Polling => "polling",
            Self::Unsupported => "unsupported",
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
    pub reason: SpawnReason,
    pub polls_cancellation: bool,
}

impl SpawnEligibility {
    pub fn pool_eligible(self) -> bool {
        matches!(self.reason, SpawnReason::Compute | SpawnReason::Polling)
    }

    pub fn route(self) -> &'static str {
        if self.pool_eligible() {
            "pool-eligible"
        } else {
            "cooperative"
        }
    }
}

pub struct WorkerBodies<'a> {
    sema: &'a Sema,
    checked: &'a [usize],
    bodies: BTreeMap<DefId, &'a Cfg>,
    canceled: Option<DefId>,
    yield_task: Option<DefId>,
}

impl<'a> WorkerBodies<'a> {
    pub fn new(sema: &'a Sema, checked: &'a [usize], cfgs: impl Iterator<Item = &'a Cfg>) -> Self {
        let task_fn = |name: &str| {
            let m = *sema.module_paths.get("std.task")?;
            sema.module(m).values.get(name).copied()
        };
        Self {
            sema,
            checked,
            bodies: cfgs
                .filter(|cfg| cfg.key.body == BodyKey::Item)
                .map(|cfg| (cfg.key.owner, cfg))
                .collect(),
            canceled: task_fn("canceled"),
            yield_task: task_fn("yield"),
        }
    }

    pub fn check<'b>(&'b self, decls: &'b Declarations) -> CheckBody<'b> {
        CheckBody {
            workers: self,
            decls,
            left: BUDGET,
            spawn: false,
            active: BTreeSet::new(),
            helpers: BTreeSet::new(),
            decision: SpawnEligibility {
                reason: SpawnReason::Compute,
                polls_cancellation: false,
            },
        }
    }

    /// After Send/Sync and lifetime checks, admit only bounded thunk records.
    pub fn spawn(
        &self,
        decls: &Declarations,
        target: &CallTarget,
        generic: bool,
        unsafe_: bool,
    ) -> (SpawnEligibility, BTreeSet<CfgKey>) {
        let mut check = self.check(decls);
        check.spawn = true;
        check.left = SPAWN_BUDGET;
        if generic {
            check.reject(SpawnReason::Generic);
        }
        if unsafe_ {
            check.reject(SpawnReason::UnsafeOrForeign);
        }
        if let CallTarget::Fn { fn_ref, .. } = target {
            if let Some(sig) = decls.fn_sig(fn_ref.def) {
                if check.spawn_abi(sig) {
                    // The 16 KiB reserve covers the thunk frame, record
                    // pointer and scalar/descriptor staging. The argument
                    // record itself lives off-stack. Additionally charge
                    // each aggregate local and its transfer to/from the record.
                    check.aggregate_copies(sig);
                } else {
                    check.reject(SpawnReason::Abi);
                }
            }
            check.callee(fn_ref);
        } else {
            check.reject(SpawnReason::Indirect);
        }
        (check.decision, check.helpers)
    }
}

pub struct CheckBody<'a> {
    workers: &'a WorkerBodies<'a>,
    decls: &'a Declarations,
    left: usize,
    spawn: bool,
    active: BTreeSet<DefId>,
    pub helpers: BTreeSet<CfgKey>,
    decision: SpawnEligibility,
}

impl CheckBody<'_> {
    pub fn user_code(&self, def: DefId) -> bool {
        let sema = self.workers.sema;
        let package = sema.module(sema.def(def).module).package.0 as usize;
        self.workers.checked.contains(&package) && sema.packages[package].name != "std"
    }

    fn reject(&mut self, reason: SpawnReason) {
        self.decision.reason = self.decision.reason.max(reason);
    }

    // Polling is never supported inside parallel loops or reductions.
    pub fn accepts_body(&mut self, cfg: &Cfg) -> bool {
        self.body(cfg);
        self.decision.reason == SpawnReason::Compute
    }
    pub fn accepts_callee(&mut self, f: &FnRef) -> bool {
        self.callee(f);
        self.decision.reason == SpawnReason::Compute
    }

    // Count components conservatively through borrows, too. Decreasing
    // the limit on descent also rules out recursive aggregate types.
    pub fn parts(&self, ty: TypeId, limit: usize) -> Option<usize> {
        self.shape(ty, limit, false)
    }

    // At the spawn boundary only a top-level slice parameter may
    // carry a view. Inspect even the element of a zero-length array.
    fn shape(&self, ty: TypeId, limit: usize, owned: bool) -> Option<usize> {
        let decls = self.decls;
        let mut left = limit.checked_sub(1)?;
        let mut field = |ty| {
            left -= self.shape(ty, left, owned)?;
            Some(())
        };
        match decls.types.kind(ty) {
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool => {}
            TyKind::Void if !owned => {}
            TyKind::Ref(_, ty) | TyKind::Slice(_, ty) if !owned => field(*ty)?,
            TyKind::Array(ty, count) => {
                let n = usize::try_from(count.as_len()?).ok()?;
                let size = self.shape(*ty, left, owned)?;
                left = left.checked_sub(size.checked_mul(n)?)?;
            }
            TyKind::Tuple(types) => {
                for &ty in types {
                    field(ty)?;
                }
            }
            TyKind::Adt(def, args) if args.is_empty() && self.user_code(*def) => {
                let s = decls.struct_sig(*def)?;
                if s.align.is_some() {
                    return None;
                }
                for f in &s.fields {
                    if f.align.is_some() {
                        return None;
                    }
                    field(f.ty)?;
                }
            }
            _ => return None,
        }
        Some(limit - left)
    }

    fn spawn_abi(&self, sig: &FnSig) -> bool {
        let owned = |ty, limit| self.shape(ty, limit, true).is_some();
        sig.error.is_none()
            && sig.params.len() <= 16
            && (sig.ret == self.decls.types.void || owned(sig.ret, MAX_PARTS))
            && sig
                .params
                .iter()
                .all(|p| match self.decls.types.kind(p.ty) {
                    TyKind::Slice(_, elem) => owned(*elem, MAX_PARTS - 1),
                    _ => owned(p.ty, MAX_PARTS),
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
                let Some(n) = self.parts(ty, MAX_PARTS) else {
                    return self.reject(SpawnReason::UnsupportedData);
                };
                if self.left < 2 * n {
                    self.left = 0;
                    return self.reject(SpawnReason::Budget);
                }
                self.left -= 2 * n;
            }
        }
    }

    // Keep inspecting calls after a rejection so a poll and a blocking
    // operation are reported independently of their order. Bound the walk
    // even for recursive call graphs, repeated calls and partial programs.
    fn body(&mut self, cfg: &Cfg) {
        use SpawnReason::*;
        if self.left < FRAME {
            self.reject(Budget);
            return;
        }
        self.left -= FRAME;
        if cfg.error.is_some() || self.parts(cfg.ret, MAX_PARTS).is_none() {
            self.reject(UnsupportedData);
        }
        for local in &cfg.locals {
            let mut n = self.parts(local.ty, MAX_PARTS).unwrap_or_else(|| {
                self.reject(UnsupportedData);
                1
            });
            // The element shape must pass the same bound, but a slice
            // local holds only its pointer and length.
            if self.spawn && matches!(self.decls.types.kind(local.ty), TyKind::Slice(..)) {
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
        use SpawnReason::*;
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
        if !f.args.is_empty() {
            return self.reject(Generic);
        }
        if !matches!(f.source, FnSource::Free) || sig.mods.kernel || !sig.has_body {
            return self.reject(Unsupported);
        }
        if Some(def) == self.workers.canceled {
            self.decision.polls_cancellation = true;
            return self.reject(Polling);
        }
        if !self.user_code(def) {
            return self.reject(Unsupported);
        }
        let Some(body) = self.workers.bodies.get(&def) else {
            return self.reject(Unavailable);
        };
        if !self.active.insert(def) {
            return self.reject(Recursion);
        }
        if self.spawn {
            // Each call site (including the thunk's call) needs ABI
            // snapshot and transfer space for register-split and indirect
            // aggregates, in addition to the callee's own locals.
            self.aggregate_copies(sig);
        }
        self.helpers.insert(body.key);
        self.body(body);
        self.active.remove(&def);
    }

    fn statement(&self, stmt: &StmtKind) -> bool {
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

    fn value(&self, value: &Rvalue) -> bool {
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

    fn place(&self, p: &Place) -> bool {
        p.root().is_some()
            && p.proj.iter().all(|proj| match proj {
                Projection::Index(op) => self.operand(op),
                Projection::Deref | Projection::Field { .. } | Projection::TupleField(_) => true,
                _ => false,
            })
    }

    pub fn operand(&self, op: &Operand) -> bool {
        match op {
            Operand::Place(p, _) => self.place(p),
            Operand::Const(c) => match c {
                Const::Int { .. } | Const::Float { .. } | Const::Bool(_) | Const::Unit => true,
                Const::Zero { ty, .. } => self.parts(*ty, MAX_PARTS).is_some(),
                Const::Named { def, .. } => {
                    matches!(self.decls.item(*def), Some(ItemSig::Const(c)) if self.parts(c.ty, MAX_PARTS).is_some())
                }
                _ => false,
            },
        }
    }
}
