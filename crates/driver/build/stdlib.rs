//! Prepare the package that always precedes every application. Only clean
//! phase 2–5 results go in the compiler. A missing or erroneous std can
//! still be diagnosed by the normal pipeline.
use crate::loader::{self, LoadedPackage};
use ingot_sema::{ModuleInput, PackageInput, target::PROFILES};
use std::collections::BTreeMap;
use std::path::Path;

#[allow(dead_code)]
#[path = "../src/pipeline/prefix/codec.rs"]
mod codec;
#[path = "../src/pipeline/parse.rs"]
mod parse;
use codec::Data;

pub fn embed(dir: &Path) {
    let image = loader::load_dir(dir, Default::default(), "std/")
        .ok()
        .and_then(prepare)
        .unwrap_or_default();
    let dest = std::env::var_os("OUT_DIR").unwrap();
    std::fs::write(Path::new(&dest).join("std.bin"), image).unwrap();
}

fn prepare(std: LoadedPackage) -> Option<Vec<u8>> {
    // Don't track std/target. A new source missing from this list always
    // causes a cache miss, including when Cargo hasn't rerun this script.
    for file in std.sources.iter() {
        println!("cargo:rerun-if-changed={}", file.absolute.display());
    }
    if std.package_name != "std" || !std.diagnostics.is_empty() || !std.not_implemented.is_empty() {
        return None;
    }
    let mut image = Vec::new();
    std.sources.files.len().write(&mut image);
    for file in std.sources.iter() {
        file.path.write(&mut image);
        file.text.write(&mut image);
    }
    std.modules.len().write(&mut image);
    // Keep the pristine trees shared across targets, just as in a multi-target check.
    let mut trees = Vec::with_capacity(std.modules.len());
    for m in &std.modules {
        m.source_id.write(&mut image);
        m.rel.write(&mut image);
        let parsed = parse::parse_file(std.sources.get(m.source_id));
        if !parsed.diagnostics.is_empty() {
            return None;
        }
        trees.push(parsed.ast?);
    }
    let mut profiles = BTreeMap::new();
    for target in PROFILES {
        let modules = std
            .modules
            .iter()
            .zip(&trees)
            .map(|(m, tree)| ModuleInput {
                path: std.module_path(m),
                file: m.source_id,
                ast: Some(tree.clone()),
            })
            .collect();
        let input = PackageInput {
            name: std.package_name.clone(),
            deps: Vec::new(),
            modules,
        };
        let out = ingot_sema::resolve(&mut std.sources.clone(), vec![input], &target);
        if !out.diagnostics.is_empty() || !out.not_implemented.is_empty() {
            continue;
        }
        // SIMD profiles often differ only in aliases. Share the large
        // body arenas when (and only when) all their bytes are identical.
        let (header, arenas) = codec::encode(&out.sema, &out.packages[0]);
        profiles
            .entry(arenas)
            .or_insert_with(Vec::new)
            .push((target.name.to_string(), header));
    }
    for (arenas, targets) in profiles {
        arenas.len().write(&mut image);
        image.extend(arenas);
        targets.len().write(&mut image);
        for (name, header) in targets {
            name.write(&mut image);
            header.len().write(&mut image);
            image.extend(header);
        }
    }
    Some(image)
}
