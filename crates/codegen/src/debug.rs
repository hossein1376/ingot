//! Source-only DWARF. A function owns its location cache so temporary
//! synthetic functions emitted during its lowering cannot change its scope.
use super::*;

pub(super) struct Scope {
    pub subprogram: usize,
    pub entry: usize,
    pub current: usize,
    positions: BTreeMap<usize, usize>,
}

impl Codegen<'_> {
    pub(super) fn metadata(&mut self, node: String) -> usize {
        let id = self.metadata.len();
        self.metadata.push(format!("!{id} = {node}"));
        id
    }

    pub(super) fn debug_scope(&mut self, body: &Body) -> Scope {
        let file = body.cfg.file;
        let source = self.program.sources.get(file);
        let pos = source.position(body.decl_span(self.program.sema).start);
        let file_id = if let Some(id) = self.debug_files.get(&file) {
            *id
        } else {
            // Only the package-relative spelling may enter a build artifact.
            let path = llvm_string(source.path.as_bytes());
            let id = self.metadata(format!("!DIFile(filename: {path}, directory: \".\")"));
            self.debug_files.insert(file, id);
            id
        };
        let (unit, ty) = if let Some(ids) = self.debug_unit {
            ids
        } else {
            let unit = self.metadata(format!("distinct !DICompileUnit(language: DW_LANG_C, file: !{file_id}, producer: \"Ingot\", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)"));
            let ty = self.metadata("!DISubroutineType(types: !{})".into());
            let dwarf = self.metadata("!{i32 2, !\"Dwarf Version\", i32 4}".into());
            let version = self.metadata("!{i32 2, !\"Debug Info Version\", i32 3}".into());
            self.metadata.push(format!("!llvm.dbg.cu = !{{!{unit}}}"));
            self.metadata
                .push(format!("!llvm.module.flags = !{{!{dwarf}, !{version}}}"));
            self.debug_unit = Some((unit, ty));
            (unit, ty)
        };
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
            positions: BTreeMap::new(),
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
    pub(super) fn at(&mut self, span: Span) {
        self.debug.current = if span.is_empty() {
            self.debug.entry
        } else {
            *self.debug.positions.entry(span.start).or_insert_with(|| {
                let source = self.cg.program.sources.get(self.body.cfg.file);
                let pos = source.position(span.start);
                // LLVM DILocation has 16 column bits; zero means unknown.
                let col = u16::try_from(pos.col).unwrap_or(0);
                self.cg.metadata(format!(
                    "!DILocation(line: {}, column: {col}, scope: !{})",
                    pos.line, self.debug.subprogram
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
