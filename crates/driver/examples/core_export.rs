//! Observe a guarded read before and after check removal. Export does not prove the contract.
#[path = "../tests/core_export/export.rs"]
mod export;
#[path = "../tests/support/graph.rs"]
mod graph;

use ingot_cfg::BodyKey;
use ingot_driver::{files, loader, pipeline};
use ingot_sema::defs::DefKind;
use std::io::{self, Write};
use std::path::Path;
use std::process::ExitCode;

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let [file, function] = args.as_slice() else {
        return Err("usage: core_export <file.ingot> <function>".into());
    };
    let path = Path::new(file);
    if !path.is_file() || path.extension().is_none_or(|ext| ext != "ingot") {
        return Err(format!("expected an .ingot file: {}", path.display()).into());
    }
    let name = function.to_str().ok_or("expected a UTF-8 function name")?;

    // Keep diagnostics from the whole package, including imported modules.
    let mut options = pipeline::Options::default();
    options.load.target = Some(options.target.clone());
    let loaded = loader::load_graph(path, options.load.clone())?;
    let a = pipeline::analyze_graph_with(loaded, &options)?;
    if let Some(d) = a.diagnostics.first() {
        return Err(d.to_human(&a.sources).into());
    }
    if let Some(reason) = a.not_implemented.first() {
        return Err(format!("incomplete analysis: {reason}").into());
    }
    let front = a.front_end.as_ref().ok_or("missing front end")?;
    let requested = files::normalize(path);
    let mut matches = a.cfgs.iter().filter(|(_, cfg)| {
        let def = front.resolved.sema.def(cfg.key.owner);
        cfg.key.body == BodyKey::Item
            && def.kind == DefKind::Fn
            && def.parent.is_none()
            && def.name == name
            && files::normalize(&a.sources.get(cfg.file).absolute) == requested
    });
    let (id, before) = matches
        .next()
        .ok_or_else(|| format!("no free function `{name}` in {}", path.display()))?;
    if matches.next().is_some() {
        return Err(format!("ambiguous free function `{name}`").into());
    }
    if !a.removed_cfgs.has(id) {
        return Err("missing phase 10 graph".into());
    }
    let [before, after] = export::pair(&a, before, a.removed_cfgs.get(id))?;
    writeln!(
        io::stdout().lock(),
        "[{},{}]",
        before.trim_end(),
        after.trim_end()
    )?;
    Ok(())
}

fn main() -> ExitCode {
    if let Err(error) = run() {
        eprintln!("core_export: {error}");
        return ExitCode::FAILURE;
    }
    ExitCode::SUCCESS
}
