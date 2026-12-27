//! The `ingot cost` rows that are properties of the checked CFG: `indirect_call`,
//! `task_spawn`, `copy` and `alloc` (spec §31, tools.md `ingot cost`).
//!
//! `copy` reports source-level copies and moves, not the CFG's own storage shuffles:
//! a `let`/assignment whose destination is a user local and whose value is a place, an
//! argument passed by value, and a returned value. A struct literal is constructed in
//! place and is not a copy; passing or returning one is.

use crate::model::*;
use crate::removal::{CostItem, CostKind};
use ingot_diag::source::Span;
use ingot_sema::defs::{DefId, DefKind, Sema};
use ingot_sema::sigs::{Bound, Declarations, ItemSig};
use ingot_sema::ty::{GenericArg, Subst, TyKind, TypeId};
use ingot_sema::typed::{FnSource, InterfaceVia};
use std::collections::BTreeMap;

/// The large-value threshold in §31: a copy is reported when it is larger than 64 bytes.
const COPY_THRESHOLD: u64 = 64;

pub fn cost_items(decls: &mut Declarations, sema: &Sema, cfgs: &Cfgs) -> Vec<CostItem> {
    let mut items = Vec::new();
    for (id, cfg) in cfgs.iter() {
        let mut sizes = BTreeMap::new();
        let defs = temp_defs(cfg);
        for block in &cfg.blocks {
            for stmt in &block.stmts {
                if let StmtKind::Assign { place, value } = &stmt.kind
                    && let Some(local) = place.root()
                    && matches!(cfg.local(local).kind, LocalKind::User | LocalKind::Param)
                    && let Rvalue::Use(op) = value
                    && source_value(cfg, &defs, op, 0)
                    && let Some(ty) = operand_type(decls, cfg, op)
                {
                    add_copy(decls, id, cfg, ty, stmt.span, &mut sizes, &mut items);
                }
            }
            match &block.term {
                Terminator::Call { target, args, .. } => {
                    add_call(decls, sema, id, cfg, target, block.term_span, &mut items);
                    for arg in args {
                        if let Some(ty) = operand_type(decls, cfg, arg) {
                            add_copy(decls, id, cfg, ty, block.term_span, &mut sizes, &mut items);
                        }
                    }
                }
                Terminator::Spawn { args, .. } => {
                    for arg in args {
                        if let Some(ty) = operand_type(decls, cfg, arg) {
                            add_copy(decls, id, cfg, ty, block.term_span, &mut sizes, &mut items);
                        }
                    }
                }
                Terminator::Return { value, .. } => {
                    if let Some(op) = value
                        && let Some(ty) = operand_type(decls, cfg, op)
                    {
                        add_copy(decls, id, cfg, ty, block.term_span, &mut sizes, &mut items);
                    }
                }
                Terminator::Dispatch { args, .. } => {
                    for arg in args {
                        if let Some(ty) = operand_type(decls, cfg, &arg.value) {
                            add_copy(decls, id, cfg, ty, block.term_span, &mut sizes, &mut items);
                        }
                    }
                }
                _ => {}
            }
        }
    }
    items
}

fn generic_owner(decls: &Declarations, sema: &Sema, owner: DefId) -> bool {
    // A non-generic impl may have a substitution for Self alone.
    !decls.generics_of(owner).is_empty()
        || sema.def(owner).parent.is_some_and(|p| {
            !decls.generics_of(p).is_empty() || sema.def(p).kind == DefKind::Interface
        })
}

/// Each concrete generic caller can make a different choice at the
/// same source location. Use the checked roots (also for optimized cost)
/// and preserve their deterministic symbol order. An unused template
/// still gets a single row with no substitution or symbol.
pub fn spawn_costs(
    decls: &mut Declarations,
    sema: &Sema,
    cfgs: &Cfgs,
    workers: &crate::worker::WorkerBodies<'_>,
    instances: &[crate::instances::Instance],
) -> Vec<CostItem> {
    let mut items = Vec::new();
    let mut callers = BTreeMap::new();
    for instance in instances {
        if let Some(key) = instance.key.cfg_key() {
            callers.entry(key).or_insert_with(Vec::new).push(instance);
        }
    }
    let empty = Subst::new();
    for (id, cfg) in cfgs.iter() {
        for block in &cfg.blocks {
            let Terminator::Spawn { target, .. } = &block.term else {
                continue;
            };
            let owner = cfg.key.owner;
            let generic = generic_owner(decls, sema, owner);
            let unsafe_ = cfg.key.body == BodyKey::Item
                && decls.fn_sig(owner).is_some_and(|sig| sig.mods.unsafe_);
            let mut add = |subst, symbol| {
                let mut row = item(id, cfg, CostKind::TaskSpawn, block.term_span);
                row.spawn = Some(workers.spawn(decls, target, subst, unsafe_).0);
                row.worker_symbol = symbol;
                items.push(row);
            };
            if let Some(instances) = callers.get(&cfg.key) {
                for instance in instances {
                    add(
                        Some(&instance.key.subst),
                        generic.then(|| instance.mangled.clone()),
                    );
                }
            } else {
                add((!generic).then_some(&empty), None);
            }
        }
    }
    items
}

fn item(id: CfgId, cfg: &Cfg, kind: CostKind, span: Span) -> CostItem {
    CostItem {
        kind,
        cfg: id,
        fn_name: cfg.name.clone(),
        file: cfg.file,
        span,
        through: None,
        bytes: None,
        allocator: None,
        spawn: None,
        worker: None,
        worker_symbol: None,
    }
}

fn add_copy(
    decls: &mut Declarations,
    id: CfgId,
    cfg: &Cfg,
    ty: TypeId,
    span: Span,
    sizes: &mut BTreeMap<TypeId, Option<u64>>,
    items: &mut Vec<CostItem>,
) {
    let size = *sizes.entry(ty).or_insert_with(|| {
        decls
            .layout_of(ty)
            .ok()
            .map(|l| l.size)
            .filter(|size| *size > COPY_THRESHOLD)
    });
    if let Some(bytes) = size {
        let mut item = item(id, cfg, CostKind::Copy, span);
        item.bytes = Some(bytes);
        items.push(item);
    }
}

fn add_call(
    decls: &mut Declarations,
    sema: &Sema,
    id: CfgId,
    cfg: &Cfg,
    target: &CallTarget,
    span: Span,
    items: &mut Vec<CostItem>,
) {
    let indirect = indirect_kind(decls, cfg, target);
    let mut alloc_def = None;
    let mut alloc_args: Vec<GenericArg> = Vec::new();
    match target {
        CallTarget::Fn { fn_ref, .. } => {
            alloc_def = Some(fn_ref.def);
            alloc_args = fn_ref.args.clone();
        }
        CallTarget::Value { .. } => {}
    }
    if let Some(through) = indirect {
        let mut item = item(id, cfg, CostKind::IndirectCall, span);
        item.through = Some(through);
        items.push(item);
    }
    if let Some(def) = alloc_def {
        if is_alloc_call(decls, sema, def) {
            let mut item = item(id, cfg, CostKind::Alloc, span);
            item.allocator = allocator_arg(decls, sema, def, &alloc_args);
            items.push(item);
        }
        if is_lock_call(decls, sema, def) {
            items.push(item(id, cfg, CostKind::Lock, span));
        }
    }
}

/// A call with the allocation failure contract, whether or not a request
/// is eventually made (e.g. an insertion into spare capacity).
pub fn is_alloc_call(decls: &Declarations, sema: &Sema, def: DefId) -> bool {
    decls
        .fn_sig(def)
        .and_then(|sig| sig.error)
        .is_some_and(|ty| is_alloc_error(decls, sema, ty))
}

/// True when `ty` is `std.mem.AllocErr` or `std.mem.AllocFail[T]`.
fn is_alloc_error(decls: &Declarations, sema: &Sema, ty: TypeId) -> bool {
    let alloc_err = item_in_module(sema, "std.mem", "AllocErr");
    let alloc_fail = item_in_module(sema, "std.mem", "AllocFail");
    match decls.types.kind(ty) {
        TyKind::Adt(def, _) => Some(*def) == alloc_err || Some(*def) == alloc_fail,
        _ => false,
    }
}

/// The callee's one generic argument whose parameter is bound by `Allocator`.
fn allocator_arg(
    decls: &mut Declarations,
    sema: &Sema,
    def: DefId,
    args: &[GenericArg],
) -> Option<String> {
    let allocator = item_in_module(sema, "std.mem", "Allocator")?;
    let generics = decls.generics_of(def).to_vec();
    let mut found = None;
    for (i, g) in generics.iter().enumerate() {
        let Some(bounds) = decls.param_bounds.get(&g.def) else {
            continue;
        };
        if !bounds
            .iter()
            .any(|b| matches!(b, Bound::Interface(iface, _) if *iface == allocator))
        {
            continue;
        }
        if let Some(GenericArg::Ty(ty)) = args.get(i) {
            if found.is_some() {
                return None;
            }
            found = Some(decls.types.display(sema, *ty));
        }
    }
    found
}

/// `fn`, `dyn` or `extern` when a call is indirect (§31), shared by `indirect_call`
/// and `park_point`.
fn indirect_kind(decls: &mut Declarations, cfg: &Cfg, target: &CallTarget) -> Option<&'static str> {
    match target {
        CallTarget::Fn { fn_ref, .. } => match &fn_ref.source {
            FnSource::Interface {
                via: InterfaceVia::Dyn,
                ..
            } => Some("dyn"),
            _ => None,
        },
        CallTarget::Value { kind, callee, .. } => match kind {
            ValueKind::FnPtr => {
                let through = match operand_type(decls, cfg, callee).map(|t| decls.types.kind(t)) {
                    Some(TyKind::FnPtr(sig)) if sig.ext => "extern",
                    _ => "fn",
                };
                Some(through)
            }
            ValueKind::DynFn => Some("dyn"),
            ValueKind::Closure(_) | ValueKind::Bound => None,
        },
    }
}

/// The lock functions of pipeline §8, recognized by path.
fn is_lock_call(decls: &Declarations, sema: &Sema, def: DefId) -> bool {
    lock_path(&source_path(decls, sema, def))
}

/// The path a function is written with: `std.sync.Mutex.lock` for a method of
/// `impl[T] Mutex[T]`, not the definition's own name, which runs through the `impl` item
/// (`std.sync.impl.lock`) and so never matched the paths of pipeline §8.
fn source_path(decls: &Declarations, sema: &Sema, def: DefId) -> String {
    let d = sema.def(def);
    if let Some(parent) = d.parent
        && sema.def(parent).kind == DefKind::Impl
        && let Some(sig) = decls.impl_sig(parent)
        && let TyKind::Adt(target, _) = decls.types.kind(sig.target)
    {
        return format!("{}.{}", sema.qualified_name(*target), d.name);
    }
    sema.qualified_name(def)
}

fn lock_path(q: &str) -> bool {
    matches!(
        q,
        "std.sync.Mutex.lock"
            | "std.sync.Mutex.try_lock"
            | "std.sync.RwLock.read"
            | "std.sync.RwLock.write"
            | "std.sync.RwLock.try_read"
            | "std.sync.RwLock.try_write"
    )
}

/// The runtime entries that park today, and a future `Task.join`.
fn parks_on_lock(q: &str) -> bool {
    matches!(
        q,
        "std.sync.Mutex.lock" | "std.sync.RwLock.read" | "std.sync.RwLock.write"
    )
}

pub(crate) fn park_call(decls: &Declarations, sema: &Sema, def: DefId) -> bool {
    let path = source_path(decls, sema, def);
    park_path(&path) || parks_on_lock(&path)
}

fn park_path(q: &str) -> bool {
    matches!(
        q,
        "std.sys.rt.park"
            | "std.par.try_each"
            | "std.par.sort"
            | "std.par.sort_by"
            | "std.sys.rt.park_channel"
            | "std.sys.rt.park_mutex"
            | "std.sync.Chan.send"
            | "std.sys.rt.park_io"
            | "std.sys.rt.park_read"
            | "std.sys.rt.park_transfer"
            | "std.io.Reader.read"
            | "std.io.LineReader.next"
            | "std.io.copy"
            | "std.fmt.Formatter.write"
            | "std.io.Writer.write_all"
            | "std.io.BufferedWriter.flush"
            | "std.io.BufferedWriter.finish"
            | "std.fs.File.read"
            | "std.fs.ReadAtFile.read_at"
            | "std.net.Net.connect"
            | "std.net.TcpListener.accept"
            | "std.net.TcpStream.read"
            | "std.net.TcpStream.write"
            | "std.task.Task.join"
    )
}

fn item_in_module(sema: &Sema, module: &str, name: &str) -> Option<DefId> {
    let m = sema.module_paths.get(module)?;
    sema.module(*m).types.get(name).copied()
}

/// Report scratch allocations and indirect calls after substitution.
/// Propagate possible parking through the phase 11a call graph.
pub fn instance_call_costs(
    decls: &mut Declarations,
    sema: &Sema,
    cfgs: &Cfgs,
    instances: &crate::instances::Instances,
    workers: &crate::worker::WorkerBodies<'_>,
) -> Vec<CostItem> {
    use std::collections::{BTreeSet, VecDeque};
    let mut direct = instances.par_for_callers.clone();
    let mut items = Vec::new();
    for (caller, span) in &instances.format_scratch {
        if let Some((id, cfg)) = cfg_for_key(cfgs, caller) {
            items.push(item(id, cfg, CostKind::Alloc, *span));
        }
    }
    // A generic bound or implicit printer can hide a dynamic call or
    // function pointer until the call site is instantiated.
    for (caller, span, through) in &instances.indirect_calls {
        direct.insert(caller.clone());
        if let Some((id, cfg)) = cfg_for_key(cfgs, caller) {
            let mut call = item(id, cfg, CostKind::IndirectCall, *span);
            call.through = Some(through);
            items.push(call);
            items.push(item(id, cfg, CostKind::ParkPoint, *span));
        }
    }
    for i in &instances.instances {
        let Some((id, cfg)) = cfg_for_key(cfgs, &i.key) else {
            continue;
        };
        if cfg_has_park(decls, sema, cfg, &i.key.subst) {
            direct.insert(i.key.clone());
        }
        for span in cfg.stream_formats() {
            direct.insert(i.key.clone());
            items.push(item(id, cfg, CostKind::ParkPoint, span));
        }
    }
    let mut park = direct;
    let mut queue: VecDeque<_> = park.iter().cloned().collect();
    while let Some(callee) = queue.pop_front() {
        for (caller, target, _) in &instances.call_edges {
            if *target == callee && park.insert(caller.clone()) {
                queue.push_back(caller.clone());
            }
        }
    }
    // Deterministic symbol order for multiple instances of a source call.
    for instance in &instances.instances {
        let key = &instance.key;
        if !park.contains(key) {
            continue;
        }
        let Some((id, cfg)) = cfg_for_key(cfgs, key) else {
            continue;
        };
        for block in &cfg.blocks {
            // Annotate direct traversal calls here before deduplicating the
            // transitive park row for the same call edge below.
            let worker = workers
                .split(decls, cfg, block, &key.subst)
                .map(|(plan, _)| plan.route.reason())
                .or_else(|| {
                    workers
                        .sort(decls, cfg, block, &key.subst)
                        .map(|(plan, _)| plan.reason)
                });
            if worker.is_some() || term_park(decls, sema, cfg, &key.subst, &block.term) {
                let mut row = item(id, cfg, CostKind::ParkPoint, block.term_span);
                row.worker = worker;
                if row.worker.is_some()
                    && matches!(block.term, Terminator::Call { .. })
                    && generic_owner(decls, sema, key.owner)
                {
                    row.worker_symbol = Some(instance.mangled.clone());
                }
                items.push(row);
            }
        }
    }
    for (caller, callee, span) in &instances.call_edges {
        if !park.contains(callee) {
            continue;
        }
        let Some((id, cfg)) = cfg_for_key(cfgs, caller) else {
            continue;
        };
        items.push(item(id, cfg, CostKind::ParkPoint, *span));
    }
    let mut seen = BTreeSet::new();
    // Each concrete route is reported once above. Still mark its source
    // span as seen so the unannotated call edge does not add a duplicate.
    items.retain(|i| {
        seen.insert((i.fn_name.clone(), i.file, i.span.start, i.kind, i.through))
            || i.worker_symbol.is_some()
    });
    items
}

fn cfg_for_key<'a>(
    cfgs: &'a Cfgs,
    key: &crate::instances::InstanceKey,
) -> Option<(CfgId, &'a Cfg)> {
    let want = key.cfg_key()?;
    cfgs.iter().find(|(_, cfg)| cfg.key == want)
}

fn cfg_has_park(decls: &mut Declarations, sema: &Sema, cfg: &Cfg, subst: &Subst) -> bool {
    cfg.blocks
        .iter()
        .any(|block| term_park(decls, sema, cfg, subst, &block.term))
}

fn term_park(
    decls: &mut Declarations,
    sema: &Sema,
    cfg: &Cfg,
    subst: &Subst,
    term: &Terminator,
) -> bool {
    match term {
        Terminator::ScopeWait { .. } | Terminator::Select { .. } | Terminator::ParFor { .. } => {
            true
        }
        Terminator::Dispatch { executor, .. } => {
            let ty = operand_type(decls, cfg, executor).map(|ty| decls.instantiate(ty, subst));
            ty.is_some_and(|ty| is_exec_par(decls, sema, ty))
        }
        Terminator::Call { target, .. } => {
            if let CallTarget::Fn { fn_ref, .. } = target
                && park_call(decls, sema, fn_ref.def)
            {
                return true;
            }
            indirect_kind(decls, cfg, target).is_some()
        }
        _ => false,
    }
}

fn is_exec_par(decls: &Declarations, sema: &Sema, ty: TypeId) -> bool {
    let ty = match decls.types.kind(ty) {
        TyKind::Ref(_, inner) => *inner,
        _ => ty,
    };
    let TyKind::Adt(def, _) = decls.types.kind(ty) else {
        return false;
    };
    let d = sema.def(*def);
    sema.module(d.module).path == "std.exec" && d.name == "Par"
}

pub(crate) fn operand_type(decls: &mut Declarations, cfg: &Cfg, op: &Operand) -> Option<TypeId> {
    match op {
        Operand::Place(p, _) => place_type(decls, cfg, p),
        Operand::Const(c) => const_type(decls, c),
    }
}

fn const_type(decls: &Declarations, c: &Const) -> Option<TypeId> {
    match c {
        Const::Int { ty, .. } | Const::Float { ty, .. } => Some(*ty),
        Const::Bool(_) => Some(decls.types.bool_),
        Const::Unit => Some(decls.types.void),
        Const::Str(_) | Const::CStr(_) => None,
        Const::Zero { ty, .. } | Const::Uninit { ty, .. } => Some(*ty),
        Const::Param { def, .. } => decls.param_const_ty.get(def).copied(),
        Const::Named { def, .. } => match decls.items.get(def) {
            Some(ItemSig::Const(c)) => Some(c.ty),
            _ => None,
        },
        Const::Lane { ty, .. } => Some(*ty),
        Const::Expr { .. } => Some(decls.types.i64_),
        Const::Fn { .. } => None,
    }
}

/// The `Rvalue` of every temporary local, so a source copy that lowering routed
/// through a temporary can be recognized.
fn temp_defs(cfg: &Cfg) -> BTreeMap<Local, Rvalue> {
    let mut defs = BTreeMap::new();
    for block in &cfg.blocks {
        for stmt in &block.stmts {
            if let StmtKind::Assign { place, value } = &stmt.kind
                && place.proj.is_empty()
                && let Some(local) = place.root()
                && cfg.local(local).kind == LocalKind::Temp
            {
                defs.insert(local, value.clone());
            }
        }
    }
    defs
}

/// A value written in the source: a user local, parameter or static place, possibly
/// reached through a compiler temporary that only copies that place.
fn source_value(cfg: &Cfg, defs: &BTreeMap<Local, Rvalue>, op: &Operand, depth: u32) -> bool {
    if depth > 32 {
        return false;
    }
    match op {
        Operand::Place(p, _) => match p.base {
            PlaceBase::Static(_) => true,
            PlaceBase::Local(l) => match cfg.local(l).kind {
                LocalKind::User | LocalKind::Param => true,
                LocalKind::Temp => match defs.get(&l) {
                    Some(Rvalue::Use(inner)) => source_value(cfg, defs, inner, depth + 1),
                    _ => false,
                },
                LocalKind::Scope => false,
            },
        },
        Operand::Const(_) => false,
    }
}

pub(crate) fn place_type(decls: &mut Declarations, cfg: &Cfg, place: &Place) -> Option<TypeId> {
    let mut ty = match place.base {
        PlaceBase::Local(l) => cfg.local(l).ty,
        PlaceBase::Static(d) => match decls.items.get(&d) {
            Some(ItemSig::Static(s)) => s.ty,
            _ => return None,
        },
    };
    for proj in &place.proj {
        ty = match proj {
            Projection::Field { index, .. } => {
                let TyKind::Adt(def, args) = decls.types.kind(ty).clone() else {
                    return None;
                };
                let sig = decls.struct_sig(def)?.clone();
                let s = decls.subst_for(def, &args);
                decls.types.subst(sig.fields.get(*index)?.ty, &s)
            }
            Projection::TupleField(i) => {
                let TyKind::Tuple(ts) = decls.types.kind(ty).clone() else {
                    return None;
                };
                *ts.get(*i)?
            }
            Projection::Index(_) => match decls.types.kind(ty).clone() {
                TyKind::Array(t, _) | TyKind::Slice(_, t) => t,
                _ => return None,
            },
            Projection::Deref | Projection::DerefRaw => match decls.types.kind(ty).clone() {
                TyKind::Ref(_, t)
                | TyKind::Slice(_, t)
                | TyKind::RawPtr(_, t)
                | TyKind::Optional(t) => t,
                _ => return None,
            },
            Projection::Payload { variant } => match decls.types.kind(ty).clone() {
                TyKind::Optional(t) if *variant == 1 => t,
                TyKind::Result(ok, err) => *[ok, err].get(*variant)?,
                TyKind::Adt(def, args) => {
                    let payload = decls.enum_sig(def)?.variants.get(*variant)?.payload?;
                    let s = decls.subst_for(def, &args);
                    decls.types.subst(payload, &s)
                }
                _ => return None,
            },
        };
    }
    Some(ty)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lock_functions_are_recognized_by_path() {
        for q in [
            "std.sync.Mutex.lock",
            "std.sync.Mutex.try_lock",
            "std.sync.RwLock.read",
            "std.sync.RwLock.write",
            "std.sync.RwLock.try_read",
            "std.sync.RwLock.try_write",
        ] {
            assert!(lock_path(q), "{q}");
        }
        assert!(!lock_path("app.Mutex.lock"));
        assert!(!lock_path("std.sync.Cell.lock"));
        assert!(parks_on_lock("std.sync.Mutex.lock"));
        assert!(parks_on_lock("std.sync.RwLock.read"));
        assert!(parks_on_lock("std.sync.RwLock.write"));
        assert!(!parks_on_lock("std.sync.Mutex.try_lock"));
        assert!(!parks_on_lock("std.sync.RwLock.try_read"));
        assert!(!parks_on_lock("std.sync.RwLock.try_write"));
    }

    #[test]
    fn park_entries_are_recognized_by_path() {
        assert!(park_path("std.sys.rt.park"));
        assert!(park_path("std.sys.rt.park_channel"));
        assert!(park_path("std.sys.rt.park_mutex"));
        assert!(park_path("std.sync.Chan.send"));
        assert!(!park_path("std.sync.Chan.try_send"));
        assert!(!park_path("std.sync.Chan.try_recv"));
        assert!(park_path("std.task.Task.join"));
        assert!(park_path("std.sys.rt.park_io"));
        assert!(park_path("std.sys.rt.park_read"));
        assert!(park_path("std.fs.ReadAtFile.read_at"));
        assert!(!park_path("std.fs.ReadAtFile.read_at_sync"));
        assert!(park_path("std.net.Net.connect"));
        assert!(!park_path("std.net.Net.listen"));
        assert!(park_path("std.net.TcpListener.accept"));
        assert!(park_path("std.net.TcpStream.read"));
        assert!(park_path("std.net.TcpStream.write"));
        assert!(!park_path("std.net.TcpListener.try_accept"));
        assert!(!park_path("std.net.TcpStream.try_read"));
        assert!(!park_path("std.net.TcpStream.try_write"));
        assert!(park_path("std.io.Reader.read"));
        assert!(park_path("std.io.Writer.write_all"));
        assert!(park_path("std.io.BufferedWriter.finish"));
        assert!(park_path("std.io.BufferedWriter.flush"));
        assert!(park_path("std.io.LineReader.next"));
        assert!(park_path("std.io.copy"));
        assert!(park_path("std.fs.File.read"));
        assert!(!park_path("std.fs.File.reader"));
        assert!(!park_path("std.io.BufferedWriter.discard"));
        assert!(!park_path("std.sync.Mutex.lock"));
    }
}
