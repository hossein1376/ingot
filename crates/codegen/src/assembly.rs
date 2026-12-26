//! Inspect optimized native assembly without retaining unrelated library functions.
use super::*;

/// CFG names use `module.impl.method` for every implementation. Also
/// recognize the type spelling users see at a call site (`Type.method`).
fn source_name(cg: &Codegen<'_>, cfg: &Cfg) -> String {
    let sema = cg.program.sema;
    let def = sema.def(cfg.key.owner);
    if cfg.key.body == ingot_cfg::model::BodyKey::Item
        && let Some(parent) = def.parent
        && let Some(sig) = cg.program.decls.impl_sig(parent)
    {
        let types = &cg.program.decls.types;
        let target = match types.kind(sig.target) {
            TyKind::Adt(owner, _) => sema.qualified_name(*owner),
            _ => format!(
                "{}.{}",
                sema.module(def.module).path,
                types.display(sema, sig.target)
            ),
        };
        return format!("{target}.{}", def.name);
    }
    cfg.name.clone()
}

fn matches(source: &str, name: &str) -> bool {
    source == name
        || source
            .strip_suffix(name)
            .is_some_and(|prefix| prefix.ends_with('.'))
}

/// The exact native bodies LLVM emits for a source function. Keep the
/// executable's ordinary entry roots (including inlining and elimination).
/// In a library retain just the requested instances for inspection.
pub fn optimized_assembly(
    program: Program<'_>,
    task_stack: Option<u64>,
    file: &str,
    name: &str,
) -> Result<String, String> {
    let mut cg = lower(program, task_stack, OutputKind::Report).map_err(|e| e.to_string())?;
    let mut selected = BTreeMap::new();
    for (_, cfg) in cg.program.cfgs.iter() {
        if cg.program.sources.get(cfg.file).path == file
            && cg.program.sema.def(cfg.key.owner).kind == DefKind::Fn
        {
            let source = source_name(&cg, cfg);
            if matches(&source, name) || matches(&cfg.name, name) {
                selected.insert(cfg.key, source);
            }
        }
    }
    if selected.len() > 1 {
        let mut names = selected.into_values().collect::<Vec<_>>();
        names.sort();
        return Err(format!(
            "ambiguous function `{name}` in {file}: {}",
            names.join(", ")
        ));
    }
    // An exact linkage name selects a single generic specialization.
    let mut symbols = BTreeMap::new();
    for (symbol, b) in &cg.bodies {
        let cfg = &b.cfg;
        if cg.program.sources.get(cfg.file).path != file
            || cg.program.sema.def(cfg.key.owner).kind != DefKind::Fn
        {
            continue;
        }
        let mut add = |symbol: String| {
            if selected.contains_key(&cfg.key) || symbol == name {
                symbols.insert(symbol, source_name(&cg, cfg));
            }
        };
        add(symbol.clone());
        if b.sig.mods.waitable && cg.program.decls.wait_types.contains_key(&b.sig.def) {
            add(format!("{symbol}.prepare"));
        }
    }
    if symbols.is_empty() {
        if selected.is_empty() {
            return Err(format!("no function `{name}` in {file}"));
        }
        return Ok(format!(
            "; {name}: no code (unreachable or not instantiated)\n"
        ));
    }
    cost::retain_library(&mut cg, symbols.keys());
    let text = emit(cg).map_err(|e| e.to_string())?;
    Ok(extract(&text, &symbols))
}

fn emit(cg: Codegen<'_>) -> Result<String, BuildError> {
    let clang = llvm::find().map_err(BuildError::Toolchain)?;
    let work = llvm::Work::new(&std::env::temp_dir())?;
    let target = cg.target;
    let ir = cg.finish()?;
    Ok(work.assembly(&clang, ir.as_bytes(), target)?)
}

fn extract(text: &str, symbols: &BTreeMap<String, String>) -> String {
    // LLVM 22's verbose assembly output brackets each function and its
    // literal pool. Linkage names here are independent of platform mangling (no
    // platform underscore or quoted label to strip).
    let mut bodies = BTreeMap::<&str, String>::new();
    let mut current = None;
    for line in text.lines() {
        if let Some((_, symbol)) = line
            .split_once("; -- Begin function ")
            .or_else(|| line.split_once("# -- Begin function "))
        {
            current = symbols.get_key_value(symbol).map(|(key, _)| key.as_str());
        }
        if let Some(key) = current {
            let body = bodies.entry(key).or_default();
            body.push_str(line);
            body.push('\n');
        }
        if matches!(line.trim(), "; -- End function" | "# -- End function") {
            current = None;
        }
    }
    let mut out = String::new();
    for (symbol, source) in symbols {
        out.push_str(&format!("; {source} ({symbol})\n"));
        match bodies.get(symbol.as_str()) {
            Some(body) => out.push_str(body),
            None => out.push_str("; no standalone code (inlined or optimized away)\n"),
        }
    }
    out
}
