//! Positive classification for the native pool. This runs after the usual
//! Send/Sync and loan checks. Unsupported loops and reductions stay on
//! the submitting task. Unsupported spawns use the cooperative scheduler.
use super::*;
use ingot_cfg::BuiltinArg;
use ingot_sema::ty::GenericArg;
use ingot_sema::typed::{FnRef, FnSource};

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
const MAX_PARTS: usize = 32;

#[derive(Default)]
pub(crate) struct PoolPlan {
    /// Any bodies that may run concurrently need the shared trap guard.
    pub bodies: BTreeSet<CfgKey>,
    pub spawns: BTreeMap<String, BTreeSet<usize>>,
    pub map_reduce: Option<DefId>,
    /// A single map_reduce instance can serve both safe and ineligible
    /// callback pairs. Key by caller instance symbol and call-site block.
    pub reductions: BTreeMap<String, BTreeMap<usize, [TypeId; 2]>>,
}

/// Decide before emitting any bodies: a helper with checked arithmetic
/// may be emitted before the loop that sends it to the worker pool.
pub(crate) fn classify(cg: &mut Codegen<'_>, bodies: &[Body]) -> PoolPlan {
    let mut result = PoolPlan {
        map_reduce: find_module_item(cg.program.sema, "std.par", "map_reduce"),
        ..PoolPlan::default()
    };
    for caller in bodies {
        if !caller.subst.is_empty() || caller.sig.mods.unsafe_ {
            continue;
        }
        for (index, block) in caller.cfg.blocks.iter().enumerate() {
            if let Terminator::Spawn {
                target: CallTarget::Fn { fn_ref, .. },
                ..
            } = &block.term
                && let Some(helpers) = spawn(cg, fn_ref)
            {
                result
                    .spawns
                    .entry(caller.symbol.clone())
                    .or_default()
                    .insert(index);
                result.bodies.extend(helpers);
            }
            if let Terminator::Call {
                target: CallTarget::Fn { fn_ref, .. },
                args,
                ..
            } = &block.term
                && Some(fn_ref.def) == result.map_reduce
                && let Some((types, helpers)) =
                    reduction(cg, &caller.cfg, block, &fn_ref.args, args)
            {
                result
                    .reductions
                    .entry(caller.symbol.clone())
                    .or_default()
                    .insert(index, types);
                result.bodies.extend(helpers);
            }
            let Terminator::ParFor {
                body,
                iterand,
                split: None,
                ..
            } = &block.term
            else {
                continue;
            };
            let cfg = cg.program.cfgs.get(*body);
            let mut check = CheckBody::new(cg);
            // Even a slice with an ignored item must be in our data subset.
            // Lowering snapshots a nonconstant iterand in a whole local.
            let iter_ok = match iterand {
                ParIterand::Range { .. } => true,
                ParIterand::Value(Operand::Place(p, _)) => {
                    p.proj.is_empty()
                        && p.root().is_some_and(|id| {
                            check.parts(caller.cfg.local(id).ty, MAX_PARTS).is_some()
                        })
                }
                ParIterand::Value(Operand::Const(Const::Str(_))) => true,
                ParIterand::Value(op) => check.operand(op),
            };
            if iter_ok && check.user_code(cfg.key.owner) && check.body(cfg) {
                result.bodies.insert(cfg.key);
                result.bodies.extend(check.helpers);
            }
        }
    }
    result
}

// Reuse the existing spawn thunk only for simple values, including
// shared or exclusive scalar slices. The ordinary scope checker has
// already checked Send, Sync and borrows for the entire task lifetime.
fn spawn(cg: &mut Codegen<'_>, f: &FnRef) -> Option<BTreeSet<CfgKey>> {
    let decls = &cg.program.decls;
    let sig = decls.fn_sig(f.def)?;
    let scalar = |ty| {
        matches!(
            decls.types.kind(ty),
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool
        )
    };
    if sig.error.is_some()
        || (sig.ret != decls.types.void && !scalar(sig.ret))
        || sig.params.len() > 16
        || !sig.params.iter().all(|p| match decls.types.kind(p.ty) {
            TyKind::Slice(_, ty) => scalar(*ty),
            _ => scalar(p.ty),
        })
    {
        return None;
    }
    let mut check = CheckBody::new(cg);
    check.left = SPAWN_BUDGET;
    check.callee(f).then_some(check.helpers)
}

// A bare named function is materialized then snapshotted for the call.
// Follow only whole compiler-temporary copies in this same block. Stop at
// any other operation; in particular never reason about a mutable local,
// a merged path or a function passed to us through a parameter.
fn named_function<'a>(cfg: &Cfg, block: &'a BlockData, op: &'a Operand) -> Option<&'a FnRef> {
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

fn reduction(
    cg: &mut Codegen<'_>,
    cfg: &Cfg,
    block: &BlockData,
    types: &[GenericArg],
    args: &[Operand],
) -> Option<([TypeId; 2], BTreeSet<CfgKey>)> {
    use GenericArg::Ty;
    let [Ty(source), Ty(acc), Ty(map_ty), Ty(combine_ty)] = types else {
        return None;
    };
    let [_, _, map, combine] = args else {
        return None;
    };
    let map = named_function(cfg, block, map)?;
    let combine = named_function(cfg, block, combine)?;
    let sema = cg.program.sema;
    let module = sema.module(*sema.module_paths.get("std.par")?);
    let decls = &mut *cg.program.decls;
    let TyKind::Adt(def, params) = decls.types.kind(*source) else {
        return None;
    };
    let [Ty(element)] = params.as_slice() else {
        return None;
    };
    let element = *element;
    if def != module.types.get("Chunks")? || !decls.props(element).sync.is_yes() {
        return None;
    }
    let props = decls.props(*acc);
    let layout = decls.layout_of(*acc).ok()?;
    if !props.copy.is_yes()
        || !props.owned().is_yes()
        || !props.send.is_yes()
        || !(1..=32).contains(&layout.size)
        || layout.align > 8
    {
        return None;
    }

    // Only plain infallible Ingot functions with the exact slice and
    // accumulator ABI. The transitive body check excludes other effects.
    let slice = decls
        .types
        .intern(TyKind::Slice(Mutability::Shared, element));
    let mut check = CheckBody::new(cg);
    if !check.user_code(cfg.key.owner) {
        return None;
    }
    for (f, ty, params) in [
        (map, map_ty, &[slice][..]),
        (combine, combine_ty, &[*acc, *acc][..]),
    ] {
        let decls = &check.cg.program.decls;
        let TyKind::FnPtr(ptr) = decls.types.kind(*ty) else {
            return None;
        };
        let sig = decls.fn_sig(f.def)?;
        if ptr.ext
            || ptr.error.is_some()
            || ptr.params != params
            || ptr.ret != *acc
            || sig.error.is_some()
            || sig.ret != *acc
            || sig.params.iter().map(|p| p.ty).ne(params.iter().copied())
            || !check.callee(f)
        {
            return None;
        }
    }
    Some(([element, *acc], check.helpers))
}

struct CheckBody<'a, 'p> {
    cg: &'a Codegen<'p>,
    left: usize,
    active: BTreeSet<DefId>,
    helpers: BTreeSet<CfgKey>,
}

impl<'a, 'p> CheckBody<'a, 'p> {
    fn new(cg: &'a Codegen<'p>) -> Self {
        Self {
            cg,
            left: BUDGET,
            active: BTreeSet::new(),
            helpers: BTreeSet::new(),
        }
    }

    fn user_code(&self, def: DefId) -> bool {
        let package = self.cg.def_package(def);
        self.cg.program.checked_packages.contains(&package)
            && self.cg.program.sema.packages[package].name != "std"
    }

    // Count components conservatively through borrows, too. Decreasing
    // the limit on descent also rules out recursive aggregate types.
    fn parts(&self, ty: TypeId, limit: usize) -> Option<usize> {
        let decls = &self.cg.program.decls;
        let mut left = limit.checked_sub(1)?;
        let mut field = |ty| {
            left -= self.parts(ty, left)?;
            Some(())
        };
        match decls.types.kind(ty) {
            TyKind::Int(_) | TyKind::Float(_) | TyKind::Bool | TyKind::Void => {}
            TyKind::Ref(_, ty) | TyKind::Slice(_, ty) => field(*ty)?,
            TyKind::Array(ty, count) => {
                let n = usize::try_from(count.as_len()?).ok()?;
                let size = self.parts(*ty, left)?;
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

    fn body(&mut self, cfg: &Cfg) -> bool {
        if cfg.error.is_some() || self.left < FRAME || self.parts(cfg.ret, MAX_PARTS).is_none() {
            return false;
        }
        self.left -= FRAME;
        for local in &cfg.locals {
            let Some(n) = self.parts(local.ty, self.left.min(MAX_PARTS)) else {
                return false;
            };
            self.left -= n;
        }
        for block in &cfg.blocks {
            if self.left <= block.stmts.len() {
                return false;
            }
            self.left -= block.stmts.len() + 1;
            if !block.stmts.iter().all(|s| self.statement(&s.kind)) {
                return false;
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
                } if args.iter().all(|a| self.operand(a))
                    && dest.iter().all(|p| self.place(p))
                    && self.callee(fn_ref) => {}
                _ => return false,
            }
        }
        true
    }

    fn callee(&mut self, f: &FnRef) -> bool {
        let def = f.def;
        if !matches!(f.source, FnSource::Free) || !f.args.is_empty() || !self.user_code(def) {
            return false;
        }
        let key = InstanceKey {
            owner: def,
            body: InstanceBody::Item,
            subst: Subst::new(),
        };
        let Some(body) = self
            .cg
            .symbols
            .get(&key)
            .and_then(|s| self.cg.bodies.get(s))
        else {
            return false;
        };
        let sig = &body.sig;
        if sig.mods.unsafe_
            || sig.mods.waitable
            || sig.mods.kernel
            || sig.mods.export
            || sig.abi.is_some()
            || !sig.has_body
            || !self.active.insert(def)
        {
            return false;
        }
        self.helpers.insert(body.cfg.key);
        let ok = self.body(&body.cfg);
        self.active.remove(&def);
        ok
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

    fn operand(&self, op: &Operand) -> bool {
        match op {
            Operand::Place(p, _) => self.place(p),
            Operand::Const(c) => match c {
                Const::Int { .. } | Const::Float { .. } | Const::Bool(_) | Const::Unit => true,
                Const::Zero { ty, .. } => self.parts(*ty, MAX_PARTS).is_some(),
                Const::Named { def, .. } => {
                    matches!(self.cg.program.decls.item(*def), Some(ItemSig::Const(c)) if self.parts(c.ty, MAX_PARTS).is_some())
                }
                _ => false,
            },
        }
    }
}
