//! The back-end half of `ingot build` and `ingot run`: code generation and linking.

use crate::loader::{LoadedGraph, LoadedPackage};
use crate::pipeline::{self, Analysis, BodyCache};
use ingot_codegen::{BuildError, BuildOptions};
use ingot_diag::timings::Phase;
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
    mut incremental: Option<&mut Session>,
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
        incremental.as_deref_mut().map(|s| &mut s.llvm),
        timings,
    )?;
    if let Some(session) = incremental {
        session.ready = Some(Summary::new(analysis, result.path.clone()));
    }
    Ok(Built {
        artifact: result.path,
        ir: result.ir,
    })
}

/// One fixed build command. Retain one source graph, a certificate for
/// clean ownership checks, and the matching successful output metadata.
pub struct Session {
    inputs: Option<(LoadedGraph, Option<LoadedPackage>)>,
    ready: Option<Summary>,
    bodies: BodyCache,
    parses: pipeline::ParseCache,
    pub llvm: ingot_codegen::llvm::Incremental,
}

#[derive(Clone)]
pub struct Summary {
    pub target: String,
    pub files: usize,
    pub link: crate::manifest::Link,
    pub artifact: PathBuf,
}

impl Summary {
    pub fn new(analysis: &Analysis, artifact: PathBuf) -> Self {
        Self {
            target: analysis.target.clone(),
            files: analysis.files,
            link: analysis
                .link
                .get(&analysis.target)
                .cloned()
                .unwrap_or_default(),
            artifact,
        }
    }
}

pub enum Prepared {
    Analyzed(Box<Analysis>),
    Relinked(Summary),
}

/// This exact Darwin source uses neither preprocessor features nor
/// external assembler inputs. A changed source takes the full driver
/// path until reviewed. Never embed or trust the local compiler checkout.
fn verified_switch(path: &Path) -> Option<Vec<u8>> {
    let metadata = std::fs::metadata(path).ok()?;
    if !metadata.is_file() || metadata.len() != 1330 {
        return None;
    }
    let bytes = std::fs::read(path).ok()?;
    let digest = crate::sha256::hex(&crate::sha256::digest(&bytes));
    (digest == "9c3705a1e2a97f0d7b4e8992dd6c2c3f339d90860f72fd32e65cf31ac7c23502").then_some(bytes)
}

impl Default for Session {
    fn default() -> Self {
        Self {
            inputs: None,
            ready: None,
            bodies: BodyCache::ownership_only(),
            parses: pipeline::ParseCache::default(),
            llvm: ingot_codegen::llvm::Incremental::with_switch_verifier(verified_switch),
        }
    }
}

impl Session {
    pub fn prepare(
        &mut self,
        path: &Path,
        options: &pipeline::Options,
        timings: &mut Timings,
    ) -> Result<Prepared, String> {
        debug_assert_eq!(options.roots, ingot_cfg::instances::Roots::Build);
        timings.enter(Phase::Load);
        let (graph, only) = pipeline::load_path(path, options).map_err(|e| e.to_string())?;
        let std = pipeline::load_std_for_graph(&graph, options).map_err(|e| e.to_string())?;
        timings.enter(Phase::Cache);
        // Invalidate the association before anything can replace the
        // object snapshot, including a build that later fails to link.
        let ready = self.ready.take();
        if let Some((prior, library)) = &self.inputs
            && *library == std
            && crate::session::same_packages(prior, &graph)
        {
            if let Some(report) = ready
                && report.target == options.target
                && *prior == graph
                && let Some(result) = self.llvm.relink(timings)
            {
                result.map_err(|e| BuildError::from(e).to_string())?;
                self.ready = Some(report.clone());
                return Ok(Prepared::Relinked(report));
            }
        } else {
            self.bodies = BodyCache::ownership_only();
        }
        self.inputs = Some((graph.clone(), std.clone()));
        let mut analysis = pipeline::analyze_graph_incremental(
            graph,
            std,
            options,
            &mut self.bodies,
            &mut self.parses,
            timings,
        )
        .map_err(|e| e.to_string())?;
        pipeline::select_file(&mut analysis, options, only);
        Ok(Prepared::Analyzed(Box::new(analysis)))
    }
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn native_edits_reuse_only_clean_dependency_ownership() {
        let root =
            std::env::temp_dir().join(format!("ingot-build-ownership-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        fs::create_dir(root.join("lib")).unwrap();
        fs::write(
            root.join("ingot.toml"),
            "name = \"app\"\n[deps]\nlib = { path = \"lib\" }\n",
        )
        .unwrap();
        fs::write(root.join("lib/ingot.toml"), "name = \"lib\"\n").unwrap();
        let options = pipeline::Options {
            roots: ingot_cfg::instances::Roots::Build,
            ..Default::default()
        };
        let mut session = Session::default();
        let mut check = |status: u8, closes: usize, prefix, error| {
            let close = "f.close() catch _ => {};".repeat(closes);
            let dep = format!("import std.fs.File; pub fn finish(f: File) {{ {close} }}");
            fs::write(root.join("lib/main.ingot"), dep).unwrap();
            let app =
                format!("import std.Env; pub fn main(env: &Env) -> u8 {{ return {status}; }}");
            fs::write(root.join("main.ingot"), app).unwrap();
            let fresh = pipeline::analyze_path_with(&root, &options).unwrap();
            let Prepared::Analyzed(edited) = session
                .prepare(&root, &options, &mut Timings::default())
                .unwrap()
            else {
                panic!("a changed source must run analysis")
            };
            assert_eq!(edited.diagnostics, fresh.diagnostics);
            assert_eq!(edited.diagnostics.first().map(|d| d.code), error);
            assert_eq!(session.bodies.ownership_prefix, prefix);
            assert_eq!(session.bodies.work().reused, 0);
        };
        // Order is std, lib, app. An error in lib must survive the next app edit.
        check(1, 1, 0, None);
        check(2, 1, 2, None);
        check(2, 2, 0, Some("E1001"));
        check(3, 2, 0, Some("E1001"));
        check(3, 1, 0, None);
        check(4, 1, 2, None);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn shipped_switch_assembly_is_self_contained() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std/sys/switch.s");
        assert!(
            verified_switch(&path).is_some(),
            "Review the changed switch source for external assembler inputs or preprocessing before updating verified_switch"
        );
    }
}
