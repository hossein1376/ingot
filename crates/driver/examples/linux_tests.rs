//! Cross-build the focused test tables for scripts/test_linux.sh. The normal
//! ingot test command always builds and runs for the host in one invocation.
use ingot_cfg::instances::Roots;
use ingot_driver::{build, pipeline};
use std::path::Path;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let dest = std::env::args_os()
        .nth(1)
        .ok_or("expected output directory")?;
    let opts = pipeline::Options {
        roots: Roots::Test,
        target: "x86_64-linux-baseline".into(),
        ..Default::default()
    };
    for file in [
        "std/sys/posix.ingot",
        "std/fs.ingot",
        "std/io.ingot",
        "std/mem.ingot",
        "std/net.ingot",
        "crates/driver/tests/data/rooted.ingot",
    ] {
        let path = Path::new(file);
        let mut analysis = pipeline::analyze_path_with(path, &opts)?;
        if let Some(d) = analysis.diagnostics.first() {
            return Err(d.to_human(&analysis.sources).into());
        }
        if !analysis.not_implemented.is_empty() {
            return Err(analysis.not_implemented.join(", ").into());
        }
        let sema = &analysis
            .front_end
            .as_ref()
            .ok_or("missing front end")?
            .resolved
            .sema;
        let count = ingot_codegen::test_items(sema, &analysis.instances).len();
        assert_ne!(count, 0, "no tests selected in {file}");
        let name = path.file_stem().unwrap().to_str().unwrap();
        let out = Path::new(&dest).join(name);
        build::build_analysis_as(
            &mut analysis,
            &build::package_root(path),
            Some(&out),
            true,
            true,
        )
        .map_err(|e| format!("building {file}: {e:?}"))?;
        println!("{name} {count}");
    }
    Ok(())
}
