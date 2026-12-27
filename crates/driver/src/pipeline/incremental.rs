//! Reuse of independent function checks in editor and build sessions. Resolution, declarations
//! and instance discovery run on the current graph. No ids from an old check
//! may escape unless their arena is unchanged or they have been relocated.

use ingot_cfg::removal::{CostItem, Removal};
use ingot_cfg::{BodyKey, Cfg, CfgId, Cfgs, StmtKind, Terminator};
use ingot_diag::diagnostic::Diagnostic;
use ingot_diag::source::{Sources, Span};
use ingot_sema::hir::{self, FnArenas, LocalId};
use ingot_sema::typed::{
    Bodies, BodyRoot, Callee, ExprRes, ForKind, StmtInfo, TypedBody, ValueCall,
};
use ingot_sema::{BodyOutput, Declarations, DefId, DefKind, ModuleId, Output, TypeTable, Vis};
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Range;

#[derive(Default)]
pub(crate) struct BodyCache {
    // Native builds must intern every type and lower every body afresh,
    // in the same order as a cold build, for deterministic code generation.
    ownership_only: bool,
    previous: Option<Snapshot>,
    #[cfg(test)]
    work: BodyWork,
    #[cfg(test)]
    pub(crate) ownership_prefix: usize,
}

#[cfg(test)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct BodyWork {
    pub checked: usize,
    pub reused: usize,
}

struct Snapshot {
    inputs: Inputs,
    types: TypeTable,
    evaluated: BTreeSet<DefId>,
    entries: BTreeMap<DefId, Entry>,
    age: u8,
    clean: bool,
}

struct Inputs {
    target: String,
    // The enclosing server session already checked manifests, file identity,
    // module paths, dependency edges, the std snapshot and package order.
    // Match every non-function byte too, including imports, impl headers,
    // constant initializers, type aliases, inactive branches and attributes.
    context: Vec<Vec<String>>,
    definitions: Vec<(DefKind, ModuleId, Option<DefId>, Vis, String)>,
    functions: BTreeMap<DefId, Function>,
}

struct Function {
    package: usize,
    file: usize,
    span: Span,
    arenas: Range<FnArenas>,
    block: hir::BlockId,
    header: String,
    body: String,
    free_signature: bool,
    references: BTreeSet<DefId>,
}

struct Entry {
    typed: TypedBody,
    raw: Cfg,
    removed: Cfg,
    costs: Vec<CostItem>,
    diagnostics: Vec<Diagnostic>,
}

/// Temporary state for one invocation. The CfgId assigned by lowering is
/// used in both CFG sets, even if an earlier function gained subgraphs.
#[derive(Default)]
pub(super) struct Pass {
    inputs: Option<Inputs>,
    age: u8,
    entries: BTreeMap<DefId, Entry>,
    pub typed: Bodies,
    pub slots: BTreeMap<DefId, Option<CfgId>>,
    ownership_prefix: usize,
    native_types: Option<TypeTable>,
    dirty: BTreeSet<DefId>,
}

impl Inputs {
    fn new(sources: &Sources, output: &Output, target: &str, checked: &[usize]) -> Option<Self> {
        let mut functions = BTreeMap::new();
        let mut ranges = BTreeMap::<usize, Vec<Span>>::new();
        for &pkg in checked {
            let p = &output.packages[pkg];
            for (&id, item) in &p.items {
                let hir::Item::Fn(f) = item else { continue };
                let def = output.sema.def(id);
                let (Some(block), Some(file)) = (f.body, def.file) else {
                    continue;
                };
                // A waitable function also supplies the preparation result
                // type. Kernel safety depends on the helper graph.
                if f.mods.waitable || f.mods.kernel {
                    continue;
                }
                let text = &sources.get(file).text;
                let start = p.block(block).span.start;
                let references = p
                    .exprs
                    .get(f.arenas.start.expr.index()..f.arenas.end.expr.index())?
                    .iter()
                    .filter_map(|expr| match &expr.kind {
                        hir::ExprKind::Path(path) if let hir::Res::Def(d) = path.res => Some(d),
                        _ => None,
                    })
                    .collect();
                functions.insert(
                    id,
                    Function {
                        package: pkg,
                        file,
                        span: f.span,
                        block,
                        arenas: f.arenas.clone(),
                        header: text.get(f.span.start..start)?.into(),
                        body: text.get(start..f.span.end)?.into(),
                        free_signature: def.parent.is_none() && f.generics.is_empty(),
                        references,
                    },
                );
                ranges.entry(file).or_default().push(f.span);
            }
        }
        let mut context = Vec::new();
        for &pkg in checked {
            for m in &output.sema.packages[pkg].modules {
                let Some(file) = output.sema.module(*m).file else {
                    continue;
                };
                let text = &sources.get(file).text;
                let mut pos = 0;
                let mut pieces = Vec::new();
                let spans = ranges.entry(file).or_default();
                spans.sort_by_key(|s| s.start);
                for span in spans {
                    pieces.push(text.get(pos..span.start)?.into());
                    pos = span.end;
                }
                pieces.push(text.get(pos..)?.into());
                context.push(pieces);
            }
        }
        let definitions = output
            .sema
            .defs
            .iter()
            .map(|d| (d.kind, d.module, d.parent, d.vis, d.name.clone()))
            .collect();
        Some(Self {
            target: target.into(),
            context,
            definitions,
            functions,
        })
    }

    fn invalidated(
        &self,
        old: &Snapshot,
        decls: &Declarations,
    ) -> Option<(BTreeSet<DefId>, usize)> {
        if self.target != old.inputs.target
            || self.context != old.inputs.context
            || self.definitions != old.inputs.definitions
            || !self.functions.keys().eq(old.inputs.functions.keys())
            || !old.types.extends(&decls.types)
        {
            return None;
        }
        let mut signatures = BTreeSet::new();
        let mut dirty = BTreeSet::new();
        for (&id, f) in &self.functions {
            let prior = &old.inputs.functions[&id];
            if f.file != prior.file || f.package != prior.package {
                return None;
            }
            if f.header != prior.header {
                // A method or generic signature can affect implicit lookup,
                // implementation selection, or a declaration's bounds.
                if !f.free_signature || !prior.free_signature {
                    return None;
                }
                signatures.insert(id);
            }
            if f.header != prior.header || f.body != prior.body {
                // Code executed during checking can affect any declaration,
                // even one with no textual reference to this function.
                if old.evaluated.contains(&id) || decls.bodies.contains_key(&id) {
                    return None;
                }
                dirty.insert(id);
            }
        }
        for (&id, f) in &self.functions {
            let prior = &old.inputs.functions[&id];
            if !f.references.is_disjoint(&signatures) || !prior.references.is_disjoint(&signatures)
            {
                if old.evaluated.contains(&id) || decls.bodies.contains_key(&id) {
                    return None;
                }
                dirty.insert(id);
            }
        }
        // Test bodies, generic functions and nested CFGs can depend on
        // facts not retained by Entry. Their *empty ownership report*
        // needs no relocation when the whole package and all preceding
        // packages are byte-identical. Never extend this to a signature
        // edit: the per-function reference lists need not cover them.
        let prefix = if old.clean && signatures.is_empty() {
            dirty
                .iter()
                .map(|id| self.functions[id].package)
                .min()
                .unwrap_or(0)
        } else {
            0
        };
        Some((dirty, prefix))
    }
}

impl BodyCache {
    pub(crate) fn ownership_only() -> Self {
        Self {
            ownership_only: true,
            ..Self::default()
        }
    }

    #[cfg(test)]
    pub(crate) fn work(&self) -> BodyWork {
        self.work
    }

    pub(super) fn begin(
        &mut self,
        all: &Sources,
        output: &Output,
        target: &str,
        checked: &[usize],
        decls: &mut Declarations,
    ) -> Pass {
        let Some(inputs) = Inputs::new(all, output, target, checked) else {
            self.previous = None;
            return Pass::default();
        };
        #[cfg(test)]
        {
            self.ownership_prefix = 0;
            self.work = BodyWork {
                checked: inputs.functions.len(),
                reused: 0,
            };
        }
        let mut pass = Pass::default();
        if let Some(old) = self.previous.take()
            && let Some((dirty, prefix)) = inputs.invalidated(&old, decls)
        {
            // Bound the history of interned types, including keys from
            // deleted code. Only the function entries need those old IDs.
            if self.ownership_only {
                pass.native_types = Some(old.types);
            } else if old.age < 16 {
                for (id, mut entry) in old.entries {
                    if dirty.contains(&id) || decls.bodies.contains_key(&id) {
                        continue;
                    }
                    let old_fn = &old.inputs.functions[&id];
                    let new_fn = &inputs.functions[&id];
                    if entry.relocate(old_fn, new_fn).is_some() {
                        pass.entries.insert(id, entry);
                    }
                }
                if !pass.entries.is_empty() {
                    decls.types = old.types;
                    pass.age = old.age + 1;
                }
            }
            if checked.first().is_some_and(|&first| first < prefix) {
                pass.ownership_prefix = prefix;
                pass.dirty = dirty;
            }
        }
        for (&owner, entry) in &pass.entries {
            pass.typed.bodies.insert(owner, entry.typed.clone());
        }
        pass.inputs = Some(inputs);
        pass
    }

    pub(super) fn finish(
        &mut self,
        pass: Pass,
        bodies: &BodyOutput,
        raw: &Cfgs,
        removal: &Removal,
        diagnostics: &[Diagnostic],
        all: &Sources,
    ) {
        let Some(inputs) = pass.inputs else {
            return;
        };
        #[cfg(test)]
        {
            self.ownership_prefix = pass.ownership_prefix;
            self.work.reused = pass.slots.values().flatten().count();
            self.work.checked -= self.work.reused;
        }
        let d = &bodies.declarations;
        if d.gave_up {
            return;
        }
        let mut next = Snapshot {
            inputs,
            types: d.types.clone(),
            evaluated: d.bodies.keys().copied().collect(),
            entries: BTreeMap::new(),
            age: pass.age,
            clean: false,
        };
        if self.ownership_only {
            self.previous = Some(next);
            return;
        }
        // The cold path owns these side tables. Do not reuse a body which
        // populated one of them, or one with nested CFG ids to relocate.
        let mut skip: BTreeSet<_> = d.generic_types.iter().filter_map(|c| c.owner).collect();
        skip.extend(&bodies.observed_bodies);
        skip.extend(d.lanes.keys().map(|k| k.0));
        skip.extend(d.expr_bodies.keys().map(|k| k.0));
        skip.extend(d.bodies.keys().copied());
        skip.extend(d.closure_sigs.keys().map(|k| k.0));
        skip.extend(
            raw.iter()
                .filter(|(_, c)| c.key.body != BodyKey::Item)
                .map(|(_, c)| c.key.owner),
        );

        let entries = &mut next.entries;
        for (index, cfg) in raw.iter() {
            let id = cfg.key.owner;
            let Some(f) = next.inputs.functions.get_mut(&id) else {
                continue;
            };
            if skip.contains(&id) {
                continue;
            }
            let typed = &bodies.bodies.bodies[&id];
            if !f.independent(typed) {
                continue;
            }
            let file = &all.get(f.file).path;
            let local = |diag: &Diagnostic| &diag.file == file && f.contains(diag.span);
            // Phase 6 fixes and nonlocal diagnostics must be regenerated
            // with all their provenance. Keep only wholly local outputs.
            if d.diagnostics.iter().any(local) || bodies.diagnostics.iter().any(local) {
                continue;
            }
            let diags: Vec<_> = diagnostics
                .iter()
                .chain(&removal.diagnostics)
                .filter(|e| local(e))
                .cloned()
                .collect();
            if diags.iter().any(|d| {
                d.related
                    .iter()
                    .any(|r| &r.file != file || !f.contains(r.span))
                    || d.fixes
                        .iter()
                        .flat_map(|fix| &fix.edits)
                        .any(|e| &e.file != file || !f.contains(e.span))
            }) {
                continue;
            }
            entries.insert(
                id,
                Entry {
                    typed: typed.clone(),
                    raw: cfg.clone(),
                    removed: removal.cfgs.get(index).clone(),
                    costs: Vec::new(),
                    diagnostics: diags,
                },
            );
        }
        for item in &removal.items {
            if let Some(entry) = entries.get_mut(&raw.get(item.cfg).key.owner) {
                entry.costs.push(item.clone());
            }
        }
        self.previous = Some(next);
    }

    pub(super) fn certify(&mut self) {
        if let Some(snapshot) = &mut self.previous {
            snapshot.clean = true;
        }
    }
}

impl Pass {
    /// Rechecking declarations rules out changed impls and global inputs.
    /// Phase 7 can also ask the interpreter to evaluate a changed body.
    pub(super) fn ownership_prefix(&mut self, decls: &Declarations, clean: bool) -> usize {
        // Native code generation must also see every type a fresh
        // ownership walk would intern, in the same order.
        if !clean
            || decls.gave_up
            || self.dirty.iter().any(|id| decls.bodies.contains_key(id))
            || self
                .native_types
                .take()
                .is_some_and(|prior| !decls.types.extends(&prior))
        {
            self.ownership_prefix = 0;
        }
        self.ownership_prefix
    }

    pub(super) fn reserve(&mut self, checked: &BodyOutput) {
        // An edited function may have reached an otherwise reusable item
        // for the first time through the interpreter during phase 7.
        for &id in self.entries.keys() {
            if !checked.declarations.bodies.contains_key(&id)
                && checked
                    .bodies
                    .bodies
                    .get(&id)
                    .is_some_and(|body| !body.failed)
            {
                self.slots.insert(id, None);
            }
        }
    }

    pub(super) fn restore(&mut self, raw: &mut Cfgs, removal: &mut Removal) {
        for (id, mut entry) in std::mem::take(&mut self.entries) {
            let Some(&Some(index)) = self.slots.get(&id) else {
                continue;
            };
            raw.fill(index, entry.raw);
            removal.cfgs.fill(index, entry.removed);
            for item in &mut entry.costs {
                item.cfg = index;
            }
            removal.items.extend(entry.costs);
            removal.diagnostics.extend(entry.diagnostics);
        }
    }
}

impl Function {
    /// Retain phase-7 selections in addition to lexical paths (e.g. an
    /// imported module qualified call). Nested bodies and dispatches store
    /// other arena-local ids which we deliberately do not relocate.
    fn independent(&mut self, typed: &TypedBody) -> bool {
        if !typed.closures.is_empty() {
            return false;
        }
        for e in typed.exprs.values() {
            if e.in_lane_index {
                return false;
            }
            let r = match &e.res {
                ExprRes::Dispatch(_) | ExprRes::Closure => return false,
                ExprRes::Fn(r) => r,
                ExprRes::Call(c) => match &c.callee {
                    Callee::Fn(r) => r,
                    Callee::Value(ValueCall::Closure(_)) => return false,
                    _ => continue,
                },
                _ => continue,
            };
            self.references.insert(r.def);
        }
        for stmt in typed.stmts.values() {
            match stmt {
                StmtInfo::Dispatch(_) => return false,
                StmtInfo::For(info) => {
                    if let ForKind::Iter { next, .. } = &info.kind {
                        self.references.insert(next.def);
                    }
                }
                _ => {}
            }
        }
        true
    }

    fn contains(&self, span: Span) -> bool {
        self.span.start <= span.start && span.end <= self.span.end
    }
}

impl Entry {
    /// Equal bytes are insufficient: an edit earlier in a module can
    /// independently change each HIR arena base and the source position.
    fn relocate(&mut self, old: &Function, new: &Function) -> Option<()> {
        let a = old.arenas.start;
        let b = new.arenas.start;
        let lengths = |r: &Range<FnArenas>| {
            (
                r.end.expr.0 - r.start.expr.0,
                r.end.stmt.0 - r.start.stmt.0,
                r.end.pat.0 - r.start.pat.0,
                r.end.local.0 - r.start.local.0,
            )
        };
        if lengths(&old.arenas) != lengths(&new.arenas) {
            return None;
        }
        let local = |l: LocalId| LocalId(b.local.0 + (l.0 - a.local.0));
        let t = &mut self.typed;
        t.root = BodyRoot::Block(new.block);
        for l in &mut t.params {
            *l = local(*l);
        }
        t.locals = std::mem::take(&mut t.locals)
            .into_iter()
            .map(|(l, info)| (local(l), info))
            .collect();
        t.pats = std::mem::take(&mut t.pats)
            .into_iter()
            .map(|(p, info)| (hir::PatId(b.pat.0 + (p.0 - a.pat.0)), info))
            .collect();
        t.stmts = std::mem::take(&mut t.stmts)
            .into_iter()
            .map(|(s, info)| (hir::StmtId(b.stmt.0 + (s.0 - a.stmt.0)), info))
            .collect();
        t.exprs = std::mem::take(&mut t.exprs)
            .into_iter()
            .map(|(e, mut info)| {
                if let ExprRes::Local(l) = &mut info.res {
                    *l = local(*l);
                }
                (hir::ExprId(b.expr.0 + (e.0 - a.expr.0)), info)
            })
            .collect();

        let span = |s: &mut Span| {
            if *s != Span::default() {
                if !old.contains(*s) {
                    return None;
                }
                s.start = new.span.start + (s.start - old.span.start);
                s.end = new.span.start + (s.end - old.span.start);
            }
            Some(())
        };
        for cfg in [&mut self.raw, &mut self.removed] {
            for l in &mut cfg.locals {
                l.source = l.source.map(local);
                span(&mut l.span)?;
                span(&mut l.decl_span)?;
            }
            for (_, _, s) in &mut cfg.loop_points {
                span(s)?;
            }
            for block in &mut cfg.blocks {
                span(&mut block.term_span)?;
                if let Terminator::Select { ops } = &mut block.term {
                    for op in ops {
                        span(&mut op.span)?;
                    }
                }
                for stmt in &mut block.stmts {
                    span(&mut stmt.span)?;
                    if let Some(read) = &mut stmt.read_span {
                        span(read)?;
                    }
                    if let Some(d) = &mut stmt.defer {
                        span(&mut d.defer_span)?;
                        span(&mut d.exit_span)?;
                    }
                    if let StmtKind::Check(check) = &mut stmt.kind {
                        span(&mut check.span)?;
                    }
                }
            }
        }
        for c in &mut self.costs {
            span(&mut c.span)?;
        }
        for d in &mut self.diagnostics {
            span(&mut d.span)?;
            for r in &mut d.related {
                span(&mut r.span)?;
            }
            for edit in d.fixes.iter_mut().flat_map(|f| &mut f.edits) {
                span(&mut edit.span)?;
            }
        }
        Some(())
    }
}

#[cfg(test)]
mod tests;
