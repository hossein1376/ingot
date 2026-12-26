//! Source DWARF. A function owns its location cache so temporary
//! synthetic functions emitted during its lowering cannot change its scope.
use super::*;
use ingot_cfg::model::Local;

mod types;

pub(super) struct Scope {
    pub subprogram: usize,
    pub entry: usize,
    pub current: usize,
    pub prologue: bool,
    file: usize,
    lexical: usize,
    /// One scope per statement and terminator in the original CFG.
    scopes: Vec<Vec<usize>>,
    positions: BTreeMap<(usize, usize), usize>,
}

impl Scope {
    pub(super) fn select_lexical(&mut self, block: usize, statement: usize) {
        self.lexical = self.scopes[block][statement];
    }
}

impl Codegen<'_> {
    pub(super) fn metadata(&mut self, node: String) -> usize {
        let id = self.metadata.len();
        self.metadata.push(format!("!{id} = {node}"));
        id
    }

    fn debug_file(&mut self, file: usize) -> usize {
        if let Some(id) = self.debug_files.get(&file) {
            return *id;
        }
        // Only the package-relative spelling may enter a build artifact.
        let path = llvm_string(self.program.sources.get(file).path.as_bytes());
        let id = self.metadata(format!("!DIFile(filename: {path}, directory: \".\")"));
        self.debug_files.insert(file, id);
        id
    }

    pub(super) fn debug_scope(&mut self, body: &Body) -> Scope {
        let file = body.cfg.file;
        let source = self.program.sources.get(file);
        let pos = source.position(body.decl_span(self.program.sema).start);
        let file_id = self.debug_file(file);
        let unit = if let Some(id) = self.debug_unit {
            id
        } else {
            let unit = self.metadata(format!("distinct !DICompileUnit(language: DW_LANG_C, file: !{file_id}, producer: \"Ingot\", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)"));
            let dwarf = self.metadata("!{i32 2, !\"Dwarf Version\", i32 4}".into());
            let version = self.metadata("!{i32 2, !\"Debug Info Version\", i32 3}".into());
            self.metadata.push(format!("!llvm.dbg.cu = !{{!{unit}}}"));
            self.metadata
                .push(format!("!llvm.module.flags = !{{!{dwarf}, !{version}}}"));
            self.debug_unit = Some(unit);
            unit
        };
        let cfg = &body.cfg;
        let params = source_params(cfg)
            .map(|l| self.resolve_ty(cfg.local(l).ty))
            .collect::<Vec<_>>();
        let ret = self.resolve_ty(cfg.ret);
        let error = cfg.error.map(|t| self.resolve_ty(t));
        let ty = self.debug_signature(ret, error, &params);
        let line = pos.line;
        let name = llvm_string(body.cfg.name.as_bytes());
        // LLDB uses DW_AT_linkage_name as its *display* name. Leave it
        // implicit so breakpoints use the qualified source name directly.
        let flags = if body.sig.mods.export {
            "DISPFlagDefinition"
        } else {
            "DISPFlagDefinition | DISPFlagLocalToUnit"
        };
        let subprogram = self.metadata(format!("distinct !DISubprogram(name: {name}, scope: !{file_id}, file: !{file_id}, line: {line}, type: !{ty}, scopeLine: {line}, spFlags: {flags}, unit: !{unit})"));
        let entry = self.metadata(format!(
            "!DILocation(line: {line}, column: 0, scope: !{subprogram})"
        ));
        Scope {
            subprogram,
            entry,
            current: entry,
            prologue: false,
            positions: BTreeMap::new(),
            file: file_id,
            lexical: subprogram,
            scopes: Vec::new(),
        }
    }
}

impl Body {
    pub(super) fn decl_span(&self, sema: &Sema) -> Span {
        if self.sig.name_span.is_empty() {
            sema.def(self.cfg.key.owner).span
        } else {
            self.sig.name_span
        }
    }
}

impl FnGen<'_, '_> {
    /// Describe each source binding by the *existing*, fully unpacked storage,
    /// independent of argument splitting, sret and the size of ABI spill slots.
    /// Declarations describe addresses for LLVM to track through SROA/mem2reg.
    /// Their PC ranges come from lexical scopes on the instructions below.
    pub(super) fn describe_variables(&mut self) {
        let cfg = &self.body.cfg;
        let root = self.debug.subprogram;
        for (i, local) in source_params(cfg).enumerate() {
            self.describe_binding(local, root, Some(i + 1));
        }
        let mut scopes = BTreeMap::new();
        for (block, mut live) in cfg.blocks.iter().zip(entries(cfg)) {
            let mut locations = Vec::with_capacity(block.stmts.len() + 1);
            let mut scope = self.binding_scope(&live, &mut scopes);
            for stmt in &block.stmts {
                locations.push(scope);
                if transition(cfg, &stmt.kind, &mut live) {
                    scope = self.binding_scope(&live, &mut scopes);
                }
            }
            locations.push(scope);
            self.debug.scopes.push(locations);
        }
    }

    fn binding_scope(
        &mut self,
        live: &[Local],
        scopes: &mut BTreeMap<(usize, Local), usize>,
    ) -> usize {
        let mut parent = self.debug.subprogram;
        for &local in live {
            parent = *scopes
                .entry((parent, local))
                .or_insert_with(|| self.describe_binding(local, parent, None));
        }
        parent
    }

    fn describe_binding(&mut self, id: Local, parent: usize, arg: Option<usize>) -> usize {
        let cfg = &self.body.cfg;
        let local = cfg.local(id);
        let Some(name) = &local.name else {
            return parent;
        };
        let ty = self.cg.resolve_ty(local.ty);
        if name == "_" || !matches!(self.cg.program.decls.layout_of(ty), Ok(l) if l.size > 0) {
            return parent;
        }
        let ty = self.cg.debug_type(ty);
        let name = llvm_string(name.as_bytes());
        let file = self.debug.file;
        let pos = self
            .cg
            .program
            .sources
            .get(cfg.file)
            .position(local.span.start);
        let line = pos.line;
        let col = u16::try_from(pos.col).unwrap_or(0);
        let (arg, scope) = match arg {
            Some(n) => (format!(", arg: {n}"), parent),
            None => (String::new(), self.cg.metadata(format!("distinct !DILexicalBlock(scope: !{parent}, file: !{file}, line: {line}, column: {col})"))),
        };
        let var = self.cg.metadata(format!("!DILocalVariable(name: {name}{arg}, scope: !{scope}, file: !{file}, line: {line}, type: !{ty})"));
        let loc = self.cg.metadata(format!(
            "!DILocation(line: {line}, column: {col}, scope: !{scope})"
        ));
        self.blocks[self.cur].lines.push(format!(
            "#dbg_declare(ptr %l{id}, !{var}, !DIExpression(), !{loc})"
        ));
        scope
    }

    pub(super) fn at(&mut self, span: Span) {
        self.debug.current = if span.is_empty() {
            self.debug.entry
        } else {
            *self
                .debug
                .positions
                .entry((self.debug.lexical, span.start))
                .or_insert_with(|| {
                    let source = self.cg.program.sources.get(self.body.cfg.file);
                    let pos = source.position(span.start);
                    // LLVM DILocation has 16 column bits; zero means unknown.
                    let col = u16::try_from(pos.col).unwrap_or(0);
                    self.cg.metadata(format!(
                        "!DILocation(line: {}, column: {col}, scope: !{})",
                        pos.line, self.debug.lexical
                    ))
                })
        };
    }
}

/// The destination temporary spans the original call, whereas the terminator
/// can cover its enclosing statement (including several calls on one line).
pub(super) fn term_span(cfg: &Cfg, block: &BlockData) -> Span {
    if let Terminator::Call { dest: Some(p), .. } = &block.term
        && p.proj.is_empty()
        && let Some(id) = p.root()
    {
        let local = cfg.local(id);
        if local.kind == LocalKind::Temp && !local.span.is_empty() {
            return local.span;
        }
    }
    block.term_span
}

fn source_params(cfg: &Cfg) -> impl Iterator<Item = Local> + '_ {
    cfg.params
        .iter()
        .copied()
        .filter(|&l| cfg.local(l).source.is_some())
}

/// Declarations enter scope *after* initialization, not at the entry-block
/// alloca or while evaluating the initializer. The CFG also marks exits
/// through break, continue, match alternatives, catches and copied defers.
fn transition(cfg: &Cfg, stmt: &StmtKind, live: &mut Vec<Local>) -> bool {
    match stmt {
        StmtKind::Assign { place, .. } if place.proj.is_empty() => {
            if let Some(l) = place.root()
                && cfg.local(l).kind == LocalKind::User
                && !live.contains(&l)
            {
                live.push(l);
                return true;
            }
        }
        StmtKind::StorageEnd(l) if cfg.local(*l).kind == LocalKind::User => {
            if let Some(i) = live.iter().rposition(|id| id == l) {
                live.remove(i);
                return true;
            }
        }
        _ => {}
    }
    false
}

/// Blocks can be emitted before their predecessors. At a join only keep
/// the common enclosing scopes, never a binding from just one path.
fn entries(cfg: &Cfg) -> Vec<Vec<Local>> {
    if cfg.blocks.is_empty() {
        return vec![];
    }
    let mut entries = vec![None; cfg.blocks.len()];
    let mut todo = vec![cfg.entry];
    entries[cfg.entry as usize] = Some(Vec::new());
    while let Some(b) = todo.pop() {
        let mut live = entries[b as usize].clone().unwrap();
        let block = cfg.block(b);
        for stmt in &block.stmts {
            transition(cfg, &stmt.kind, &mut live);
        }
        for next in ingot_cfg::validate::successors(&block.term) {
            let entry = &mut entries[next as usize];
            if let Some(prev) = entry {
                let common = prev.iter().zip(&live).take_while(|(a, b)| a == b).count();
                if common == prev.len() {
                    continue;
                }
                prev.truncate(common);
            } else {
                *entry = Some(live.clone());
            }
            todo.push(next);
        }
    }
    entries.into_iter().map(Option::unwrap_or_default).collect()
}
