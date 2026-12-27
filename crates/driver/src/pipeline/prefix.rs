//! Build-time resolution of implicit std. An exact match replays the
//! target's first package only. The graph, declarations and all checks
//! that depend on other packages are still computed for this invocation.
mod codec;
use crate::loader::LoadedPackage;
use codec::{Data, bytes};
use ingot_sema::{Sema, Target, hir};

const IMAGE: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/std.bin"));

fn matches(std: &LoadedPackage, src: &mut &[u8]) -> Option<()> {
    if std.package_name != "std"
        || !std.diagnostics.is_empty()
        || !std.not_implemented.is_empty()
        || std.manifest_failed
        || std.sources.files.len() != usize::read(src)?
    {
        return None;
    }
    for file in std.sources.iter() {
        if bytes(src)? != file.path.as_bytes() || bytes(src)? != file.text.as_bytes() {
            return None;
        }
    }
    if std.modules.len() != usize::read(src)? {
        return None;
    }
    for m in &std.modules {
        if !m.valid_name
            || m.unreadable
            || usize::read(src)? != m.source_id
            || bytes(src)? != m.rel.as_bytes()
        {
            return None;
        }
    }
    Some(())
}

pub(super) fn restore(std: &LoadedPackage, target: &Target) -> Option<(Sema, hir::Package)> {
    let mut src = IMAGE;
    matches(std, &mut src)?;
    while !src.is_empty() {
        let arenas = bytes(&mut src)?;
        for _ in 0..usize::read(&mut src)? {
            let name = bytes(&mut src)?;
            let header = bytes(&mut src)?;
            if name == target.name.as_bytes() {
                return codec::decode(header, arenas);
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        files::Overlays,
        loader::{LoadOptions, load_dir},
        pipeline::{PIPELINE_STACK, parse::parse_file, parse_package},
    };
    use ingot_diag::source::Source;
    use ingot_sema::{ModuleInput, PackageInput, target::PROFILES};
    use std::path::Path;

    fn library(overlays: Overlays) -> LoadedPackage {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std");
        load_dir(
            &dir,
            LoadOptions {
                overlays,
                ..Default::default()
            },
            "std/",
        )
        .unwrap()
    }

    #[test]
    fn std_reuse_needs_exact_sources_and_module_order() {
        let target = &PROFILES[0];
        let mut std = library(Overlays::default());
        assert!(restore(&std, target).is_some());
        let mut overlays = Overlays::default();
        let path = &std.sources.get(1).absolute;
        overlays.insert(path, "fn edited() { _ = 1 + 2 * 3; }".into());
        assert!(restore(&library(overlays), target).is_none());
        std.modules.swap(0, 1);
        assert!(restore(&std, target).is_none());
        std.modules.swap(0, 1);
        let saved = std.modules.pop().unwrap();
        assert!(restore(&std, target).is_none());
        std.modules.push(saved);
        std.sources
            .set_text(0, format!("{}\n", std.sources.get(0).text));
        assert!(restore(&std, target).is_none());
    }

    #[test]
    fn resumed_resolution_matches_fresh_for_every_profile() {
        std::thread::Builder::new()
            .stack_size(PIPELINE_STACK)
            .spawn(|| {
                let std = library(Overlays::default());
                for (i, target) in PROFILES.iter().enumerate() {
                    let mut files = std.sources.clone();
                    let mut diags = Vec::new();
                    let parsed = parse_package(&std, &files, 0, &mut diags, None);
                    assert!(diags.is_empty());
                    let mut inputs = vec![PackageInput {
                        name: parsed.name,
                        modules: parsed.modules,
                        deps: Vec::new(),
                    }];
                    // The builtin declarations must follow every source in this graph.
                    for _ in 0..i {
                        files.add(Source::new("extra", ""));
                    }
                    let mut tail = Vec::new();
                    for (name, text, deps) in [
                        (
                            "dep",
                            "pub fn pair(v: i32x4) -> i32x4 { return v; }",
                            vec![],
                        ),
                        (
                            "app",
                            "import dep.pair; fn f(v: i32x4) -> i32x4 { return pair(v); }",
                            vec!["dep".into()],
                        ),
                    ] {
                        let file = files.add(Source::new(name, text));
                        let ast = parse_file(files.get(file)).ast.unwrap();
                        for dst in [&mut inputs, &mut tail] {
                            dst.push(PackageInput {
                                name: name.into(),
                                deps: deps.clone(),
                                modules: vec![ModuleInput {
                                    path: name.into(),
                                    file,
                                    ast: Some(ast.clone()),
                                }],
                            });
                        }
                    }
                    let mut replay_files = files.clone();
                    let restored = restore(&std, target).expect("shipped std should match");
                    let replay =
                        ingot_sema::resolve_after_std(&mut replay_files, tail, target, restored);
                    let fresh = ingot_sema::resolve(&mut files, inputs, target);
                    assert!(fresh.diagnostics.is_empty(), "{:?}", fresh.diagnostics);
                    assert_eq!(replay.diagnostics, fresh.diagnostics);
                    assert_eq!(replay.not_implemented, fresh.not_implemented);
                    assert_eq!(replay_files, files);
                    assert!(format!("{:?}", replay.sema) == format!("{:?}", fresh.sema));
                    assert!(format!("{:?}", replay.packages) == format!("{:?}", fresh.packages));
                }
            })
            .unwrap()
            .join()
            .unwrap();
    }
}
