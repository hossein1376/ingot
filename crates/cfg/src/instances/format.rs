//! Printing is an implicit call, including inside a structural printer.
//! Reach the typed runtime adapter (and hence its concrete method) before
//! per-instance checks and scheduler selection, just like an explicit call.
use super::*;
use crate::model::{BuiltinArg, Const, Rvalue, StmtKind};
use ingot_sema::consteval::ConstState;
use ingot_sema::format::{self, Alignment, Part, Spec};
use ingot_sema::sigs::Tri;
use ingot_sema::ty::IntTy;

/// The same decision is used when emitting the printer. A failed bound
/// leaves the ordinary structural form, and no impl is inferred for &T.
pub fn custom_format_key(
    sema: &Sema,
    decls: &mut Declarations,
    ty: TypeId,
) -> Result<Option<InstanceKey>, &'static str> {
    let Some(iface) = decls.builtins.format else {
        return Ok(None);
    };
    let erased = matches!(decls.types.kind(ty), TyKind::Dyn(_, i, _) if *i == iface);
    if !erased
        && !decls
            .interface_impls(ty)
            .iter()
            .any(|(i, _, m)| *i == iface && decls.impl_bounds_hold(m) == Tri::Yes)
    {
        return Ok(None);
    }
    let missing = "user-defined Format requires std.sys.rt.format_custom[T]";
    let module = *sema.module_paths.get("std.sys.rt").ok_or(missing)?;
    let owner = *sema
        .module(module)
        .values
        .get("format_custom")
        .ok_or(missing)?;
    let mut subst = Subst::new();
    subst.insert(
        decls.generics_of(owner).first().ok_or(missing)?.def,
        GenericArg::Ty(ty),
    );
    Ok(Some(InstanceKey {
        owner,
        body: InstanceBody::Item,
        subst,
    }))
}

// Shrinking generic arguments (e.g. Wrapper[Wrapper[T]]) need no bound.
fn contains(decls: &Declarations, outer: TypeId, inner: TypeId) -> bool {
    let mut seen = BTreeSet::new();
    let mut work = vec![outer];
    while let Some(ty) = work.pop() {
        if ty == inner {
            return true;
        }
        if seen.insert(ty) {
            work.extend(decls.types.children(ty));
        }
    }
    false
}

impl Discovery<'_> {
    pub(super) fn format_edges(
        &mut self,
        key: &InstanceKey,
        cfg: &Cfg,
        edges: &mut Vec<(InstanceKey, Span)>,
    ) {
        let owner = self.sema.def(key.owner);
        let from = owner.module;
        let test = key.body == InstanceBody::Item && matches!(owner.kind, DefKind::Test { .. });
        let mut work = Vec::new();
        let package = self.sema.module(from).package.0 as usize;
        if key.body == InstanceBody::Item
            && owner.name == "main"
            && self.root.is_none_or(|r| r == package)
            && self.sema.packages[package].root == Some(from)
            && let Some(err) = cfg.error
        {
            work.push((err, owner.span, None));
        }
        for block in &cfg.blocks {
            if test
                && let Terminator::Return {
                    value: Some(op),
                    is_error: true,
                    ..
                } = &block.term
                && let Some(ty) = crate::cost::operand_type(self.decls, cfg, op)
            {
                work.push((ty, block.term_span, None));
            }
            for stmt in &block.stmts {
                let StmtKind::Assign {
                    value: Rvalue::Builtin { name, args, .. },
                    ..
                } = &stmt.kind
                else {
                    continue;
                };
                for (ty, spec) in format_operands(self.decls, cfg, name, args) {
                    work.push((ty, stmt.span, spec));
                }
            }
        }
        let mut seen = BTreeSet::new();
        for (ty, span, spec) in work {
            let ty = self.decls.instantiate(ty, &key.subst);
            if may_need_scratch(self.sema, self.decls, ty, spec) {
                self.format_scratch.push((key.clone(), span));
            }
            let mut pending = vec![(ty, 0)];
            let mut ancestors = Vec::new();
            while let Some((ty, depth)) = pending.pop() {
                // A recursive type needs one visit per call site. Distinct
                // uses of the same printer can each be a park point.
                if !seen.insert((span.start, ty)) {
                    continue;
                }
                match custom_format_key(self.sema, self.decls, ty) {
                    Ok(Some(child)) => {
                        if matches!(self.decls.types.kind(ty), TyKind::Dyn(..)) {
                            self.indirect_calls.push((key.clone(), span, "dyn"));
                        }
                        self.call_edges.push((key.clone(), child.clone(), span));
                        edges.push((child, span));
                        continue;
                    }
                    Ok(None) => {}
                    Err(reason) => {
                        self.not_implemented.push(reason.into());
                        return;
                    }
                }
                // Ordinary recursion through a slice stops at "seen". Bound
                // only repeated, non-shrinking generic expansion on one path.
                ancestors.truncate(depth);
                if let TyKind::Adt(def, args) = self.decls.types.kind(ty)
                    && !args.is_empty()
                {
                    if let Some(&(_, outer)) =
                        ancestors.iter().rev().filter(|(d, _)| d == def).nth(63)
                        && !contains(self.decls, outer, ty)
                    {
                        self.not_implemented
                            .push("expanding recursive structural printer".into());
                        return;
                    }
                    ancestors.push((*def, ty));
                }
                let mut add = |t| pending.push((t, ancestors.len()));
                match self.decls.types.kind(ty).clone() {
                    TyKind::Optional(t) | TyKind::Array(t, _) | TyKind::Slice(_, t) => add(t),
                    TyKind::Result(ok, err) => {
                        add(ok);
                        add(err);
                    }
                    TyKind::Tuple(ts) => ts.into_iter().for_each(add),
                    TyKind::Adt(def, args) => {
                        let subst = self.decls.subst_for(def, &args);
                        let module = self.sema.def(def).module;
                        match self.decls.item(def).cloned() {
                            Some(ItemSig::Struct(sig)) => {
                                for f in sig.fields {
                                    if self.sema.field_visible(module, from, f.public, f.pkg) {
                                        add(self.decls.instantiate(f.ty, &subst));
                                    }
                                }
                            }
                            Some(ItemSig::Enum(sig)) => {
                                for t in sig.variants.iter().filter_map(|v| v.payload) {
                                    add(self.decls.instantiate(t, &subst));
                                }
                            }
                            _ => {}
                        }
                    }
                    _ => {}
                }
            }
        }
    }
}

/// Discovery and profiling must agree on the static operand type, including
/// which untyped literals advance the field index without introducing a cost.
pub fn format_operands<'a>(
    decls: &'a mut Declarations,
    cfg: &'a Cfg,
    name: &str,
    args: &'a [BuiltinArg],
) -> impl Iterator<Item = (TypeId, Option<Spec>)> + 'a {
    let args = match name {
        "format" => args.get(1..).unwrap_or_default(),
        "debug" => args,
        _ => &[],
    };
    let mut fields = field_specs(args.first());
    args.iter().skip(1).filter_map(move |arg| {
        let spec = fields.next();
        let ty = match arg {
            BuiltinArg::Place(p) => crate::cost::place_type(decls, cfg, p),
            BuiltinArg::Value(op) => crate::cost::operand_type(decls, cfg, op),
        };
        Some((ty?, spec))
    })
}

// Only explicit right alignment needs a size check. Keep fields in order
// even for untyped CFG operands like a literal before a padded value.
fn field_specs(literal: Option<&BuiltinArg>) -> impl Iterator<Item = Spec> {
    let parts = match literal {
        Some(BuiltinArg::Value(Operand::Const(Const::Str(bytes)))) if bytes.contains(&b'>') => {
            format::parse(bytes).unwrap_or_default()
        }
        _ => Vec::new(),
    };
    parts.into_iter().filter_map(|part| match part {
        Part::Literal(_) => None,
        Part::Field { spec, .. } => Some(spec),
    })
}

/// Whether this field can require a temporary mapping.
pub fn may_need_scratch(sema: &Sema, decls: &Declarations, ty: TypeId, spec: Option<Spec>) -> bool {
    let Some(Spec {
        alignment: Some(Alignment::Right),
        width,
        ..
    }) = spec
    else {
        return false;
    };
    // Numbers and byte slices know their size before writing. The
    // remaining fixed markers and booleans always fit inline.
    match decls.types.kind(ty) {
        TyKind::Int(_)
        | TyKind::Float(_)
        | TyKind::Bool
        | TyKind::Void
        | TyKind::Never
        | TyKind::RawPtr(..)
        | TyKind::FnPtr(_)
        | TyKind::Closure(..)
        | TyKind::DynFn(..) => return false,
        TyKind::Slice(_, elem) if matches!(decls.types.kind(*elem), TyKind::Int(IntTy::U8)) => {
            return false;
        }
        TyKind::Dyn(_, iface, _) if Some(*iface) != decls.builtins.format => return false,
        _ => {}
    }
    // The byte that reaches width goes straight downstream. At most
    // width - 1 bytes can be pending. Read the actual runtime limit.
    let inline = sema
        .module_paths
        .get("std.io")
        .and_then(|m| sema.module(*m).values.get("format_inline"))
        .and_then(|d| decls.consts.get(d));
    match inline {
        Some(ConstState::Done(Ok(ConstValue::Int { value, .. }))) => i128::from(width) - 1 > *value,
        _ => width > 1,
    }
}
