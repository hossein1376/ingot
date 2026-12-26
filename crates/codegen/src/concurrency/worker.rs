//! Positive classification for the native pool. This runs after the usual
//! Send/Sync and loan checks. Unsupported loops and reductions stay on
//! the submitting task. Unsupported spawns use the cooperative scheduler.
use super::*;
use ingot_cfg::worker::{MAX_PARTS, SpawnEligibility, WorkerBodies, WorkerInstance};
use ingot_sema::ty::GenericArg;
use ingot_sema::typed::FnRef;

#[derive(Default)]
pub(crate) struct PoolPlan {
    /// Any bodies that may run concurrently need the shared trap guard.
    bodies: BTreeMap<CfgKey, BTreeSet<Subst>>,
    pub spawns: BTreeMap<String, BTreeMap<usize, SpawnEligibility>>,
    pub splits: BTreeMap<String, BTreeMap<usize, SplitRoute>>,
    pub map_reduce: Option<DefId>,
    /// A single map_reduce instance can serve both safe and ineligible
    /// callback pairs. Key by caller instance symbol and call-site block.
    pub reductions: BTreeMap<String, BTreeMap<usize, [TypeId; 2]>>,
}

impl PoolPlan {
    fn include(&mut self, helpers: BTreeSet<WorkerInstance>) {
        for (key, subst) in helpers {
            self.bodies.entry(key).or_default().insert(subst);
        }
    }
    pub(crate) fn contains(&self, key: CfgKey, subst: &Subst) -> bool {
        self.bodies.get(&key).is_some_and(|set| set.contains(subst))
    }
}

/// Decide before emitting any bodies: a helper with checked arithmetic
/// may be emitted before the loop that sends it to the worker pool.
pub(crate) fn classify(cg: &mut Codegen<'_>, bodies: &[Body]) -> PoolPlan {
    let mut result = PoolPlan {
        map_reduce: find_module_item(cg.program.sema, "std.par", "map_reduce"),
        ..PoolPlan::default()
    };
    let workers = WorkerBodies::new(
        cg.program.sema,
        cg.program.checked_packages,
        bodies.iter().map(|b| &b.cfg),
    );
    for caller in bodies {
        for (index, block) in caller.cfg.blocks.iter().enumerate() {
            if let Terminator::Spawn { target, .. } = &block.term {
                let (decision, helpers) = workers.spawn(
                    cg.program.decls,
                    target,
                    Some(&caller.subst),
                    caller.sig.mods.unsafe_,
                );
                result
                    .spawns
                    .entry(caller.symbol.clone())
                    .or_default()
                    .insert(index, decision);
                if decision.pool_eligible() {
                    result.include(helpers);
                }
            }
            if matches!(block.term, Terminator::ParFor { split: Some(_), .. }) {
                let (route, helpers) =
                    workers.split(cg.program.decls, &caller.cfg, &block.term, &caller.subst);
                result
                    .splits
                    .entry(caller.symbol.clone())
                    .or_default()
                    .insert(index, route);
                result.include(helpers);
            }
            if !caller.subst.is_empty() || caller.sig.mods.unsafe_ {
                continue;
            }
            if let Terminator::Call {
                target: CallTarget::Fn { fn_ref, .. },
                args,
                ..
            } = &block.term
                && Some(fn_ref.def) == result.map_reduce
                && let Some((types, helpers)) =
                    reduction(cg, &workers, &caller.cfg, block, &fn_ref.args, args)
            {
                result
                    .reductions
                    .entry(caller.symbol.clone())
                    .or_default()
                    .insert(index, types);
                result.include(helpers);
            }
            let Terminator::ParFor {
                stmt,
                iterand,
                split: None,
                ..
            } = &block.term
            else {
                continue;
            };
            let item = InstanceKey {
                owner: caller.cfg.key.owner,
                body: InstanceBody::ParFor(*stmt),
                subst: caller.subst.clone(),
            };
            let Some(body) = cg.symbols.get(&item).and_then(|name| cg.bodies.get(name)) else {
                continue;
            };
            let cfg = &body.cfg;
            let mut check = workers.check(cg.program.decls);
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
            if iter_ok && check.user_code(cfg.key.owner) && check.accepts_body(cfg) {
                result
                    .bodies
                    .entry(cfg.key)
                    .or_default()
                    .insert(Subst::new());
                result.include(check.helpers);
            }
        }
    }
    result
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
    workers: &WorkerBodies<'_>,
    cfg: &Cfg,
    block: &BlockData,
    types: &[GenericArg],
    args: &[Operand],
) -> Option<([TypeId; 2], BTreeSet<WorkerInstance>)> {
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
    for (f, ty, params) in [
        (map, map_ty, &[slice][..]),
        (combine, combine_ty, &[*acc, *acc][..]),
    ] {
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
        {
            return None;
        }
    }
    let mut check = workers.check(decls);
    if !check.user_code(cfg.key.owner)
        || !check.accepts_callee(map)
        || !check.accepts_callee(combine)
    {
        return None;
    }
    Some(([element, *acc], check.helpers))
}
