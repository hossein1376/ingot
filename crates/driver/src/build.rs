//! The back-end half of `ingot build` and `ingot run`: code generation and linking.

use crate::pipeline::Analysis;
use ingot_codegen::{BuildError, BuildOptions};
use ingot_diag::timings::Timings;
use std::path::{Path, PathBuf};

/// An object or linked executable and the IR text it came from.
#[derive(Clone, Debug)]
pub struct Built {
    pub artifact: PathBuf,
    pub ir: String,
}

/// The default artifact: a package-relative build directory.
pub fn default_artifact(root: &Path, package: &str) -> PathBuf {
    root.join("target").join("ingot").join(package)
}

/// Generate and link the program in an analyzed package. The caller has already
/// printed diagnostics; this function only runs when the front end accepted.
pub fn build_analysis(
    analysis: &mut Analysis,
    root: &Path,
    output: Option<&Path>,
    fast: bool,
) -> Result<Built, BuildError> {
    build_analysis_as(analysis, root, output, fast, false)
}

fn package_name(analysis: &Analysis) -> Result<String, BuildError> {
    let Some(front) = analysis.front_end.as_ref() else {
        return Err(BuildError::Internal(
            "the front end produced no result to build".to_string(),
        ));
    };
    let package = front
        .resolved
        .sema
        .packages
        .get(front.checked)
        .map(|p| p.name.clone())
        .unwrap_or_else(|| "app".to_string());
    Ok(package)
}

/// Emit a relocatable. With no linking, no manifest libraries or runtime
/// assembly are added and no target SDK is needed.
pub fn build_object(
    analysis: &mut Analysis,
    root: &Path,
    output: Option<&Path>,
    fast: bool,
) -> Result<Built, BuildError> {
    build_timed(
        analysis,
        root,
        output,
        fast,
        Kind::Object,
        None,
        &mut Timings::default(),
    )
}

/// The default artifact of `ingot test`: next to the program's, under a name the
/// program's executable cannot have.
pub fn default_test_artifact(root: &Path, package: &str) -> PathBuf {
    default_artifact(root, &format!("{package}-test"))
}

/// With `tests` the executable runs the table selected by `Roots::Test`
/// or `Roots::Bench`. Otherwise build the package's normal entry point.
pub fn build_analysis_as(
    analysis: &mut Analysis,
    root: &Path,
    output: Option<&Path>,
    fast: bool,
    tests: bool,
) -> Result<Built, BuildError> {
    let kind = if tests { Kind::Test } else { Kind::Executable };
    build_timed(
        analysis,
        root,
        output,
        fast,
        kind,
        None,
        &mut Timings::default(),
    )
}

/// Build a normal application with execution counters and an exit snapshot.
pub fn build_profile(
    analysis: &mut Analysis,
    root: &Path,
    output: Option<&Path>,
    fast: bool,
) -> Result<Built, BuildError> {
    build_timed(
        analysis,
        root,
        output,
        fast,
        Kind::Profile,
        None,
        &mut Timings::default(),
    )
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Executable,
    Profile,
    Object,
    Test,
}

pub fn build_timed(
    analysis: &mut Analysis,
    root: &Path,
    output: Option<&Path>,
    fast: bool,
    kind: Kind,
    incremental: Option<&mut ingot_codegen::llvm::Incremental>,
    timings: &mut Timings,
) -> Result<Built, BuildError> {
    let package = package_name(analysis)?;
    let path = output.map(Path::to_path_buf).unwrap_or_else(|| match kind {
        Kind::Test => default_test_artifact(root, &package),
        Kind::Object => default_artifact(root, &format!("{package}.o")),
        Kind::Executable | Kind::Profile => default_artifact(root, &package),
    });
    if kind == Kind::Object {
        let result =
            ingot_codegen::build_object_timed(program(analysis, false)?, path, fast, timings)?;
        return Ok(Built {
            artifact: result.path,
            ir: result.ir,
        });
    }
    // Only std may name assembly sources. Resolve its manifest entries
    // relative to std even when the build runs in another package.
    let link = analysis
        .link
        .get(&analysis.target)
        .cloned()
        .unwrap_or_default();
    let mut std_asm = Vec::new();
    if !link.asm.is_empty() {
        let dir = crate::loader::std_root()
            .ok_or_else(|| BuildError::Io("cannot locate std assembly sources".into()))?;
        std_asm.extend(link.asm.iter().map(|source| dir.join(source)));
    }
    let options = BuildOptions {
        target: analysis.target.clone(),
        fast,
        profile: kind == Kind::Profile,
        output: path,
        std_asm,
        libs: link.libs,
        frameworks: link.frameworks,
        task_stack: analysis.task_stack,
    };
    let result = ingot_codegen::build_timed(
        program(analysis, kind == Kind::Test)?,
        &options,
        incremental,
        timings,
    )?;
    Ok(Built {
        artifact: result.path,
        ir: result.ir,
    })
}

/// The optimizer runs the same backend as a native build, without linking.
pub(crate) fn optimized_costs(
    analysis: &mut Analysis,
) -> Result<Vec<ingot_codegen::OptimizedCost>, BuildError> {
    let stack = analysis.task_stack;
    ingot_codegen::optimized_costs(program(analysis, false)?, stack)
}

pub fn assembly(analysis: &mut Analysis, name: &str) -> Result<String, String> {
    let stack = analysis.task_stack;
    let file = analysis
        .only_file
        .clone()
        .ok_or("asm requires a source file")?;
    ingot_codegen::optimized_assembly(
        program(analysis, false).map_err(|e| e.to_string())?,
        stack,
        &file,
        name,
    )
}

fn program(analysis: &mut Analysis, tests: bool) -> Result<ingot_codegen::Program<'_>, BuildError> {
    let front = analysis.front_end.as_mut().ok_or_else(|| {
        BuildError::Internal("the front end produced no result to build".to_string())
    })?;
    Ok(ingot_codegen::Program {
        sources: &analysis.sources,
        sema: &front.resolved.sema,
        decls: &mut front.declarations,
        cfgs: &analysis.removed_cfgs,
        packages: &front.resolved.packages,
        library: &mut analysis.library,
        instances: &analysis.instances,
        checked: front.checked,
        checked_packages: &front.checked_packages,
        target: &analysis.target,
        test_build: tests,
    })
}

/// The directory of the package `path` belongs to: `path` itself for a directory, the
/// nearest manifest's directory for a file, else the file's own directory.
pub fn package_root(path: &Path) -> PathBuf {
    if path.is_dir() {
        return path.to_path_buf();
    }
    let files = crate::files::Files::default();
    crate::loader::manifest_dir(path, &files)
        .unwrap_or_else(|| path.parent().unwrap_or(Path::new(".")).to_path_buf())
}
