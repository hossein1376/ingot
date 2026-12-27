//! The front-end pipeline (`docs/impl/pipeline.md`), as far as it is implemented.
//!
//! Phase 1 (load, with the package graph, manifest and package rules of E17xx), 2 and
//! 3 (lex and parse every file), 4 (`when`), 5 (name resolution), 6 (signatures, type
//! properties, layouts), 7 (type-checking bodies) and 8 (lowering to a CFG) run. Phase 9
//! runs Analysis A (moves and linear values), Analysis B (origin sets) and Analysis C
//! (loans, E1101–E1105 and E1403) and the task rules (E1401, E1402, E1407) on the
//! checked packages' CFGs. A `from` clause computed for E1201 is attached to that
//! diagnostic. Phase 10 removes the guaranteed checks, reports E0806 for a folded
//! operation that traps, and records the surviving checks for `ingot cost`. A constant
//! that phase 6 cannot evaluate is not accepted either. The command line exits with
//! status 2 instead of 0 when `not_implemented` is non-empty.
//!
//! "Checked" means every package of the graph but `std` (05 §33.2). The packages are
//! fed to phase 5 in dependency order, `std` first and the root last.

mod incremental;
pub(crate) use incremental::BodyCache;

use crate::files::{self, Files};
use crate::loader::{self, LoadOptions, LoadedGraph, LoadedPackage};
use ingot_cfg::instances::Roots;
use ingot_diag::diagnostic::{DEFAULT_TARGET, Diagnostic, sort_diagnostics};
use ingot_diag::source::{Source, Sources};
use ingot_diag::timings::{Phase, Timings};
use ingot_sema::{ModuleInput, PackageInput, Target};
use ingot_syntax::lexer::lex;
use ingot_syntax::parser::{check_operator_mixing, parse};
use std::collections::BTreeMap;
use std::io;
use std::path::Path;

/// What phase 6 alone leaves unchecked in a package that has bodies. Phase 7 checks
/// them, so it never appears in an `Analysis`.
pub const UNCHECKED: &str = ingot_sema::UNCHECKED_BODIES;

#[derive(Clone, Debug)]
pub struct Options {
    /// One of the recognized targets of spec section 24.
    pub target: String,
    pub load: LoadOptions,
    /// The roots phase 11a uses (pipeline §6a).
    pub roots: Roots,
    /// With `Roots::Test`: the display path of the one file whose tests are the roots
    /// (`ingot test FILE` or `ingot bench FILE`, tools.md §3). `analyze_path_with`
    /// fills it for a file in a package. `None` selects the root package.
    pub test_file: Option<String>,
    /// For a bench build, instantiate only matching benchmark roots.
    pub bench_filter: Option<String>,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            target: DEFAULT_TARGET.to_string(),
            load: LoadOptions::default(),
            roots: Roots::Check,
            test_file: None,
            bench_filter: None,
        }
    }
}

/// What phases 5 to 7 produced, kept for queries after `check` has printed its
/// diagnostics (L3). Nothing in `check` reads it.
pub struct FrontEnd {
    /// Phase 5's definitions and the HIR of every loaded package, std included.
    pub resolved: ingot_sema::Output,
    /// Phase 6's signatures, types and properties.
    pub declarations: ingot_sema::Declarations,
    /// Phase 7's typed bodies of the checked packages.
    pub bodies: ingot_sema::typed::Bodies,
    /// Index of the root package among `resolved.packages`: the package the command is
    /// about (a query runs against it).
    pub checked: usize,
    /// The checked packages among `resolved.packages` (every package but `std`).
    pub checked_packages: Vec<usize>,
}

#[derive(Default)]
pub struct Analysis {
    pub sources: Sources,
    pub diagnostics: Vec<Diagnostic>,
    /// Reasons the result cannot be reported as an acceptance although no
    /// diagnostic was found: parts of the language the compiler does not check yet.
    pub not_implemented: Vec<String>,
    pub target: String,
    /// The number of `.ingot` files of the build's packages (not the standard
    /// library's), each counted once.
    pub files: usize,
    /// Phase 8's CFGs for the checked packages, one per function and test body and one
    /// per closure and `par for` body. Phase 10 does not change these: the dump and
    /// its goldens are phase 8's output.
    pub cfgs: ingot_cfg::Cfgs,
    /// Phase 10's CFGs with the removed check statements gone.
    pub removed_cfgs: ingot_cfg::Cfgs,
    /// The checks that survived phase 10, in `ingot cost` order.
    pub cost: Vec<ingot_cfg::removal::CostItem>,
    /// When `PATH` was one file of a package, that file's display path. `check` and
    /// `cost` print only what belongs to it.
    pub only_file: Option<String>,
    /// The front end, kept when phases 5 to 7 ran.
    pub front_end: Option<FrontEnd>,
    /// Phase 11a: the instances of the checked packages, sorted by mangled name.
    pub instances: Vec<ingot_cfg::instances::Instance>,
    /// Bodies of `std` the back end links but the checked packages do not own.
    /// They are lowered by `lower_for_eval` and are not part of `cfgs`, so phase 9,
    /// phase 10 for checked packages do not see them. Discovery can follow calls
    /// through them to an impl or closure in a checked package.
    pub extra_cfgs: Vec<ingot_cfg::Cfg>,
    /// The `[link]` tables of the build's packages, unioned in package order.
    pub link: BTreeMap<String, crate::manifest::Link>,
    /// Unlike link inputs, this is set only by the executable's own package.
    pub task_stack: Option<u64>,
    /// A workspace root that is not a package: `check` runs over its members, but
    /// `build` is a named failure (05 §33.2).
    pub workspace_root_without_package: bool,
}

impl Analysis {
    /// True when the package was found to be correct: no diagnostics, and nothing was
    /// left unchecked.
    pub fn accepted(&self) -> bool {
        self.diagnostics.is_empty() && self.not_implemented.is_empty()
    }
}

/// A package whose files have been lexed and parsed.
struct Parsed {
    name: String,
    modules: Vec<ModuleInput>,
}

/// The parse tree is independent of the target. Resolution consumes it, so
/// keep one pristine copy of each file from the last loaded source list.
/// File indices may change when the graph changes. Compare the whole Source
/// (including the path used by diagnostics) before a tree can be reused.
#[derive(Default)]
pub(crate) struct ParseCache {
    files: BTreeMap<usize, (Source, ParsedFile)>,
    #[cfg(test)]
    pub(crate) parsed: usize,
}

#[derive(Clone)]
struct ParsedFile {
    ast: Option<ingot_syntax::ast::Module>,
    diagnostics: Vec<Diagnostic>,
}

fn parse_file(source: &Source) -> ParsedFile {
    let (tokens, mut diagnostics) = lex(source);
    let (ast, parse_diags) = parse(source, tokens);
    diagnostics.extend(parse_diags);
    diagnostics.extend(check_operator_mixing(&ast, source));
    ParsedFile {
        ast: diagnostics.is_empty().then_some(ast),
        diagnostics,
    }
}

/// Lex and parse the files of `package`, whose sources start at `base` in `all`.
fn parse_package(
    package: &LoadedPackage,
    all: &Sources,
    base: usize,
    diagnostics: &mut Vec<Diagnostic>,
    mut parses: Option<&mut ParseCache>,
) -> Parsed {
    let mut modules = Vec::new();
    for module in &package.modules {
        let file = base + module.source_id;
        let source = all.get(file);
        let parsed = match parses.as_deref_mut() {
            Some(cache) => {
                let (_, parsed) = cache.files.entry(file).or_insert_with(|| {
                    #[cfg(test)]
                    {
                        cache.parsed += 1;
                    }
                    (source.clone(), parse_file(source))
                });
                parsed.clone()
            }
            None => parse_file(source),
        };
        diagnostics.extend(parsed.diagnostics);
        modules.push(ModuleInput {
            path: package.module_path(module),
            file,
            ast: if module.unreadable { None } else { parsed.ast },
        });
    }
    Parsed {
        name: package.package_name.clone(),
        modules,
    }
}

/// The stack the pipeline runs on. Constant evaluation nests (a body it pulls forward
/// can evaluate its own constants), up to the 1024-deep call limit of pipeline section
/// 4.6, and each level uses host stack for typing, lowering and evaluation. A thread
/// stack is virtual memory: only the pages reached are resident.
pub const PIPELINE_STACK: usize = 256 * 1024 * 1024;

/// Lex, parse, apply `when` and resolve every file of a loaded build. Runs on its own
/// thread with [`PIPELINE_STACK`], so every caller (the binary, the conformance runner,
/// the language server) gets the stack the evaluation limits assume.
pub fn analyze_graph_with(graph: LoadedGraph, options: &Options) -> io::Result<Analysis> {
    let std = load_std_for_graph(&graph, options)?;
    run_pipeline(graph, std, options, None, None, &mut Timings::default())
}

pub(crate) fn load_std_for_graph(
    graph: &LoadedGraph,
    options: &Options,
) -> io::Result<Option<LoadedPackage>> {
    if graph
        .root
        .is_some_and(|index| graph.packages[index].package_name == "std")
    {
        Ok(None)
    } else {
        loader::load_std(&options.load).map(Some)
    }
}

pub(crate) fn analyze_graph_incremental(
    graph: LoadedGraph,
    std: Option<LoadedPackage>,
    options: &Options,
    cache: &mut BodyCache,
    parses: &mut ParseCache,
    timings: &mut Timings,
) -> io::Result<Analysis> {
    run_pipeline(graph, std, options, Some(cache), Some(parses), timings)
}

fn run_pipeline(
    graph: LoadedGraph,
    std: Option<LoadedPackage>,
    options: &Options,
    cache: Option<&mut BodyCache>,
    parses: Option<&mut ParseCache>,
    timings: &mut Timings,
) -> io::Result<Analysis> {
    timings.enter(Phase::Other);
    std::thread::scope(|s| {
        let worker = std::thread::Builder::new()
            .name("ingot-pipeline".to_string())
            .stack_size(PIPELINE_STACK)
            .spawn_scoped(s, || {
                analyze_here(graph, std, options, cache, parses, timings)
            })?;
        worker
            .join()
            .unwrap_or_else(|panic| std::panic::resume_unwind(panic))
    })
}

/// Analyze `std` alone, for a report whose current directory is no package: a dotted
/// path `std...` still resolves, and the builtin declarations exist (tools.md §4).
pub fn analyze_std(options: &Options) -> io::Result<Analysis> {
    let std = loader::load_std(&options.load)?;
    let graph = LoadedGraph {
        packages: vec![std],
        root: Some(0),
        checked: vec![0],
        order: vec![0],
        deps: vec![Vec::new()],
        ..LoadedGraph::default()
    };
    analyze_graph_with(graph, options)
}

/// `analyze_graph_with` for one package with no dependencies: the fix engine's entry.
pub fn analyze_with(package: LoadedPackage, options: &Options) -> io::Result<Analysis> {
    let graph = LoadedGraph {
        packages: vec![package],
        root: Some(0),
        checked: vec![0],
        order: vec![0],
        deps: vec![Vec::new()],
        ..LoadedGraph::default()
    };
    analyze_graph_with(graph, options)
}

fn analyze_here(
    graph: LoadedGraph,
    std: Option<LoadedPackage>,
    options: &Options,
    cache: Option<&mut BodyCache>,
    mut parses: Option<&mut ParseCache>,
    timings: &mut Timings,
) -> io::Result<Analysis> {
    let target = Target::by_name(&options.target)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "unknown target"))?;
    let mut diagnostics = graph.diagnostics.clone();
    let mut not_implemented = Vec::new();
    for package in &graph.packages {
        diagnostics.extend(package.diagnostics.iter().cloned());
        not_implemented.extend(package.not_implemented.iter().cloned());
    }
    // A graph error that stopped loading leaves names unresolved; reporting every one
    // of them as E0301 would bury the error that stopped it.
    let load_failed = graph.packages.iter().any(|package| package.manifest_failed)
        || diagnostics
            .iter()
            .any(|d| d.code == "E0303" || d.code.starts_with("E17"));

    let mut link: BTreeMap<String, crate::manifest::Link> = BTreeMap::new();
    let merge = |link: &mut BTreeMap<String, crate::manifest::Link>,
                 manifest: &crate::manifest::Manifest| {
        for (target, table) in &manifest.link {
            let entry = link.entry(target.clone()).or_default();
            for framework in &table.frameworks {
                if !entry.frameworks.contains(framework) {
                    entry.frameworks.push(framework.clone());
                }
            }
            for lib in &table.libs {
                if !entry.libs.contains(lib) {
                    entry.libs.push(lib.clone());
                }
            }
            for asm in &table.asm {
                if !entry.asm.contains(asm) {
                    entry.asm.push(asm.clone());
                }
            }
        }
    };
    if let Some(std) = &std
        && let Some(manifest) = &std.manifest
    {
        merge(&mut link, manifest);
    }
    for package in &graph.packages {
        if let Some(manifest) = &package.manifest {
            merge(&mut link, manifest);
        }
    }

    // One list of sources, std first, then the build's packages in dependency order.
    let mut all = Sources::default();
    let mut inputs = Vec::new();
    let mut feed_of: BTreeMap<usize, usize> = BTreeMap::new();
    let mut std_base = None;
    if let Some(std) = &std {
        std_base = Some(all.files.len());
        for source in &std.sources.files {
            all.add(source.clone());
        }
    }
    for source in &graph.extra_sources.files {
        all.add(source.clone());
    }
    let order = graph.dependency_order(graph.root);
    let mut package_bases = Vec::new();
    for &index in &order {
        let base = all.files.len();
        for source in &graph.packages[index].sources.files {
            all.add(source.clone());
        }
        package_bases.push((index, base));
    }

    if let Some(cache) = parses.as_deref_mut() {
        timings.enter(Phase::Cache);
        cache
            .files
            .retain(|&i, (source, _)| all.files.get(i) == Some(source));
        #[cfg(test)]
        {
            cache.parsed = 0;
        }
    }
    timings.enter(Phase::Parse);
    // Parse std first, as the pipeline always feeds it first.
    if let (Some(std), Some(base)) = (&std, std_base) {
        diagnostics.extend(std.diagnostics.iter().cloned());
        not_implemented.extend(std.not_implemented.iter().cloned());
        let parsed = parse_package(std, &all, base, &mut diagnostics, parses.as_deref_mut());
        inputs.push(PackageInput {
            name: parsed.name,
            deps: Vec::new(),
            modules: parsed.modules,
        });
    }
    let std_feed = if std_base.is_some() { Some(0) } else { None };
    let first = std_feed.map_or(0, |_| 1);
    for (position, (index, base)) in package_bases.iter().enumerate() {
        let parsed = parse_package(
            &graph.packages[*index],
            &all,
            *base,
            &mut diagnostics,
            parses.as_deref_mut(),
        );
        feed_of.insert(*index, first + position);
        inputs.push(PackageInput {
            name: parsed.name,
            deps: graph.deps[*index]
                .iter()
                .map(|dep| graph.packages[*dep].package_name.clone())
                .collect(),
            modules: parsed.modules,
        });
    }
    timings.enter(Phase::Other);
    let offset = first;
    // Every package of the graph but std is checked (05 §33.2).
    let checked_feed: Vec<usize> = (offset..inputs.len()).collect();
    let root_feed = graph
        .root
        .map(|index| feed_of[&index])
        .or_else(|| checked_feed.last().copied())
        .unwrap_or(offset);

    let mut cfgs = ingot_cfg::Cfgs::default();
    let mut extra_cfgs = Vec::new();
    let mut removed_cfgs = ingot_cfg::Cfgs::default();
    let mut cost = Vec::new();
    let mut front_end = None;
    let mut instances = Vec::new();
    if !load_failed && !inputs.is_empty() {
        timings.enter(Phase::Resolve);
        let output = ingot_sema::resolve(&mut all, inputs, &target);
        // Phase 6 finishes for every item of every package (std included) before
        // anything later; nothing in a body is looked at.
        timings.enter(Phase::Declarations);
        let evaluator = ingot_cfg::eval::EvaluatorFactory::default();
        let mut declarations =
            ingot_sema::check_declarations(&all, &output, &target, &checked_feed, Some(&evaluator));
        let mut cache = cache.filter(|_| options.roots == Roots::Check);
        let mut reuse = cache
            .as_deref_mut()
            .map(|cache| {
                timings.enter(Phase::Cache);
                cache.begin(
                    &all,
                    &output,
                    &options.target,
                    &checked_feed,
                    &mut declarations,
                )
            })
            .unwrap_or_default();
        // Phase 7 checks the bodies of every checked package against those
        // signatures.
        timings.enter(Phase::Typecheck);
        let mut bodies = ingot_sema::check_bodies_reusing(
            &all,
            &output,
            declarations,
            &target,
            &checked_feed,
            Some(&evaluator),
            std::mem::take(&mut reuse.typed),
        );
        // Reused owners have no nested CFGs. Keep their indices occupied
        // until ownership and check removal finish on the other bodies.
        reuse.reserve(&bodies);
        timings.enter(Phase::Cfg);
        let lowered = ingot_cfg::lower_package_reusing(
            &all,
            &output.sema,
            &output.packages,
            &mut bodies.declarations,
            &bodies.bodies,
            &mut reuse.slots,
        );
        let lowered_not_implemented = lowered.not_implemented;
        cfgs = lowered.cfgs;
        // A build links the runtime core, whose bodies are `std`'s and are not a
        // checked package's. Type them here and lower every body phase 7 accepted
        // for the back end; reachability picks what is emitted. `ingot check`
        // types just the library bodies reached by instance discovery below.
        if options.roots != Roots::Check
            && let Some(std_feed) = std_feed
        {
            timings.enter(Phase::StdTypecheck);
            let std_checked = ingot_sema::check_bodies(
                &all,
                &output,
                bodies.declarations,
                &target,
                &[std_feed],
                Some(&evaluator),
            );
            if let Some(counts) = timings.std_bodies_mut() {
                counts.typed = std_checked.bodies.bodies.len();
            }
            bodies.declarations = std_checked.declarations;
            diagnostics.extend(std_checked.diagnostics);
            not_implemented.extend(std_checked.not_implemented);
            timings.enter(Phase::StdCfg);
            let mut extra_set = ingot_cfg::Cfgs::default();
            for typed in std_checked.bodies.bodies.values() {
                if typed.failed {
                    continue;
                }
                match ingot_cfg::lower_for_eval(
                    &all,
                    &output.sema,
                    &output.packages,
                    &mut bodies.declarations,
                    typed,
                ) {
                    Ok(found) => {
                        if let Some(counts) = timings.std_bodies_mut() {
                            counts.lowered += 1;
                        }
                        for cfg in found.into_vec() {
                            extra_set.push(cfg);
                        }
                    }
                    Err(what) => not_implemented.push(format!("lowering: {what}")),
                }
            }
            if !extra_set.is_empty() {
                timings.enter(Phase::StdRemoval);
                let removal =
                    ingot_cfg::removal::remove_checks(&bodies.declarations, &all, &extra_set);
                if let Some(counts) = timings.std_bodies_mut() {
                    counts.removal = removal
                        .cfgs
                        .iter()
                        .filter(|(_, cfg)| cfg.key.body == ingot_cfg::model::BodyKey::Item)
                        .count();
                }
                diagnostics.extend(removal.diagnostics);
                not_implemented.extend(removal.not_implemented);
                extra_cfgs.extend(removal.cfgs.into_vec());
            }
        }
        timings.enter(Phase::Other);
        diagnostics.extend(output.diagnostics.iter().cloned());
        diagnostics.extend(bodies.declarations.diagnostics.iter().cloned());
        diagnostics.extend(bodies.diagnostics.iter().cloned());
        // A bare variant name that E0603 reports is not also an unused binding (E0311);
        // the binding error is made in phase 4, before the pattern is typed.
        let pattern_errors: std::collections::BTreeSet<(String, usize, usize)> = diagnostics
            .iter()
            .filter(|d| d.code == "E0603")
            .map(|d| (d.file.clone(), d.span.start, d.span.end))
            .collect();
        diagnostics.retain(|d| {
            !(d.code == "E0311"
                && pattern_errors.contains(&(d.file.clone(), d.span.start, d.span.end)))
        });
        not_implemented.extend(output.not_implemented.iter().cloned());
        // Phase 7 does what phase 6 reports as unchecked.
        not_implemented.extend(
            bodies
                .declarations
                .not_implemented
                .iter()
                .filter(|m| *m != UNCHECKED)
                .cloned(),
        );
        not_implemented.extend(bodies.not_implemented.iter().cloned());
        not_implemented.extend(lowered_not_implemented);
        // Phase 9, analyses A, B and C, plus the task rules. Constant-evaluation
        // CFGs are not in `cfgs`.
        // E1201 was copied out of the declarations above; attach the clause here.
        timings.enter(Phase::Ownership);
        let owned =
            ingot_cfg::check::check_ownership(&output.sema, &mut bodies.declarations, &all, &cfgs);
        ingot_cfg::check::attach_from_fixes(&mut diagnostics, &owned.from_fixes);
        let phase9 = diagnostics.len();
        diagnostics.extend(owned.diagnostics);
        not_implemented.extend(owned.not_implemented);
        // Phase 10: the guaranteed removals, E0806 for a folded operation that traps,
        // and the surviving checks `ingot cost` reports.
        timings.enter(Phase::Removal);
        let mut removal = ingot_cfg::removal::remove_checks(&bodies.declarations, &all, &cfgs);
        if let Some(cache) = cache {
            timings.enter(Phase::Cache);
            reuse.restore(&mut cfgs, &mut removal);
            if not_implemented.is_empty() && removal.not_implemented.is_empty() {
                cache.finish(
                    reuse,
                    &bodies,
                    &cfgs,
                    &removal,
                    &diagnostics[phase9..],
                    &all,
                );
            }
        }
        timings.enter(Phase::Other);
        diagnostics.extend(removal.diagnostics);
        not_implemented.extend(removal.not_implemented);
        removed_cfgs = removal.cfgs;
        cost = removal.items;
        // Record allocations, indirect calls and copies from the checked CFG.
        // Spawn routes need the caller instances discovered in phase 11a.
        cost.extend(ingot_cfg::cost::cost_items(
            &mut bodies.declarations,
            &output.sema,
            &removed_cfgs,
        ));
        // `ingot test FILE`: the module of that file, whose tests are the roots.
        let test_module = options.test_file.as_deref().and_then(|file| {
            output.sema.modules.iter().find_map(|module| {
                let source = all.files.get(module.file?)?;
                (source.path == file).then_some(module.id)
            })
        });
        // A generic std function can call back into a checked package. For
        // check, reuse the interpreter's on-demand typing and body cache
        // instead of eagerly lowering the whole library.
        timings.enter(Phase::Specialization);
        let mut load_body = |owner: ingot_sema::DefId, decls: &mut ingot_sema::Declarations| {
            use ingot_sema::interp::Host;
            let std = std_feed?;
            let def = output.sema.def(owner);
            if options.roots != Roots::Check
                || def.kind != ingot_sema::DefKind::Fn
                || output.sema.module(def.module).package.0 as usize != std
            {
                return None;
            }
            timings.enter(Phase::StdTypecheck);
            let mut cx = ingot_sema::lowering::Cx::resume(
                std::mem::take(decls),
                &output.sema,
                &output.packages,
                &all,
                &target,
                &[std],
                Some(&evaluator),
            );
            let first_diag = cx.d.diagnostics.len();
            let first_gap = cx.d.not_implemented.len();
            let body = cx.typed_body(owner);
            diagnostics.extend(cx.d.diagnostics.drain(first_diag..));
            not_implemented.extend(cx.d.not_implemented.drain(first_gap..));
            *decls = cx.d;
            timings.enter(Phase::Specialization);
            body.filter(|b| !b.failed)
        };
        // Phase 11a: instance discovery, depth (E0809) and mangled names. Later
        // per-instance checks run on this set (part 2).
        let root = graph.root.map(|index| feed_of[&index]);
        let mut discover = |roots| {
            ingot_cfg::instances::discover(
                &all,
                &output.sema,
                &mut bodies.declarations,
                &bodies.bodies,
                &output.packages,
                &cfgs,
                &extra_cfgs,
                &mut load_body,
                roots,
                root,
                test_module,
                options.bench_filter.as_deref(),
            )
        };
        // Both cost pipelines must analyze the same source call graph (in
        // particular for park_point). For native measurements use only the
        // program a build would emit, or retain concrete library functions
        // when there is no main. Tests and initializers are not functions.
        let (discovered, native) = if options.roots == Roots::Cost {
            let executable = output
                .sema
                .packages
                .get(root_feed)
                .and_then(|pkg| pkg.root)
                .is_some_and(|m| output.sema.module(m).values.contains_key("main"));
            let checked = discover(Roots::Check);
            let native = discover(if executable {
                Roots::Build
            } else {
                Roots::Cost
            });
            (checked, Some(native.instances))
        } else {
            (discover(options.roots), None)
        };
        for d in &discovered.diagnostics {
            let duplicate = diagnostics.iter().any(|e| {
                e.code == d.code && e.file == d.file && e.span == d.span && e.message == d.message
            });
            if !duplicate {
                diagnostics.push(d.clone());
            }
        }
        not_implemented.extend(discovered.not_implemented.iter().cloned());
        // Per-instance checks that need typed bodies or the interpreter (E0810,
        // E0521, E0515, E1502, E1504, E1514).
        let scopes: Vec<ingot_sema::InstanceArgs> = discovered
            .instances
            .iter()
            .filter(|i| matches!(i.key.body, ingot_cfg::instances::InstanceBody::Item))
            .map(|i| ingot_sema::InstanceArgs {
                owner: i.key.owner,
                subst: i.key.subst.clone(),
                labels: i.labels.clone(),
            })
            .collect();
        let checked = ingot_sema::check_instances(
            &all,
            &output,
            bodies.declarations,
            &bodies.bodies,
            &target,
            &checked_feed,
            Some(&evaluator),
            &scopes,
        );
        bodies.declarations = checked.declarations;
        diagnostics.extend(checked.diagnostics);
        not_implemented.extend(
            checked
                .not_implemented
                .into_iter()
                .filter(|m| m != UNCHECKED),
        );
        let workers = ingot_cfg::worker::WorkerBodies::new(
            &output.sema,
            &checked_feed,
            removed_cfgs.iter().map(|(_, cfg)| cfg),
        );
        cost.extend(ingot_cfg::cost::spawn_costs(
            &mut bodies.declarations,
            &output.sema,
            &removed_cfgs,
            &workers,
            &discovered.instances,
        ));
        cost.extend(ingot_cfg::cost::instance_call_costs(
            &mut bodies.declarations,
            &output.sema,
            &removed_cfgs,
            &discovered,
            &workers,
        ));
        timings.enter(Phase::Other);
        cost.sort_by(|a, b| {
            (a.fn_name.clone(), a.file, a.span.start, a.span.end, a.kind).cmp(&(
                b.fn_name.clone(),
                b.file,
                b.span.start,
                b.span.end,
                b.kind,
            ))
        });
        instances = native.unwrap_or(discovered.instances);
        front_end = Some(FrontEnd {
            resolved: output,
            declarations: bodies.declarations,
            bodies: bodies.bodies,
            checked: root_feed,
            checked_packages: checked_feed.clone(),
        });
    }
    not_implemented.dedup();
    sort_diagnostics(&mut diagnostics);
    let mut seen = std::collections::BTreeSet::new();
    let files = graph
        .packages
        .iter()
        .flat_map(|package| package.sources.iter())
        .filter(|source| source.path.ends_with(".ingot"))
        .filter(|source| seen.insert(files::normalize(&source.absolute)))
        .count();
    Ok(Analysis {
        sources: all,
        diagnostics,
        not_implemented,
        target: options.target.clone(),
        files,
        cfgs,
        removed_cfgs,
        cost,
        only_file: None,
        front_end,
        instances,
        extra_cfgs,
        link,
        task_stack: graph
            .root
            .and_then(|i| graph.packages[i].manifest.as_ref()?.task_stack),
        workspace_root_without_package: graph.workspace.is_some() && graph.root.is_none(),
    })
}

/// `analyze_graph_with` for the default options.
pub fn analyze(package: LoadedPackage) -> Analysis {
    analyze_with(package, &Options::default()).unwrap_or_else(|e| internal_failure(&e))
}

fn internal_failure(error: &io::Error) -> Analysis {
    Analysis {
        not_implemented: vec![format!("the standard library is unavailable: {error}")],
        target: DEFAULT_TARGET.to_string(),
        ..Analysis::default()
    }
}

/// Load the package at `path` (a directory, a file inside a package, or a workspace
/// root) and analyze it.
pub fn analyze_path(path: &Path) -> io::Result<Analysis> {
    analyze_path_with(path, &Options::default())
}

pub fn analyze_path_with(path: &Path, options: &Options) -> io::Result<Analysis> {
    analyze_path_timed(path, options, &mut Timings::default())
}

pub fn analyze_path_timed(
    path: &Path,
    options: &Options,
    timings: &mut Timings,
) -> io::Result<Analysis> {
    timings.enter(Phase::Load);
    let (graph, only) = load_path(path, options)?;
    let mut scoped;
    let options = if only.is_some() && matches!(options.roots, Roots::Test | Roots::Bench) {
        scoped = options.clone();
        scoped.test_file = only.clone();
        &scoped
    } else {
        options
    };
    let std = load_std_for_graph(&graph, options)?;
    let mut analysis = run_pipeline(graph, std, options, None, None, timings)?;
    select_file(&mut analysis, options, only);
    Ok(analysis)
}

pub(crate) fn load_path(
    path: &Path,
    options: &Options,
) -> io::Result<(LoadedGraph, Option<String>)> {
    let mut load = options.load.clone();
    load.target = Some(options.target.clone());
    let graph = loader::load_graph(path, load)?;
    let only = if Files::new(options.load.overlays.clone()).is_file(path) {
        source_display_path(&graph, path)
    } else {
        None
    };
    Ok((graph, only))
}

pub(crate) fn select_file(analysis: &mut Analysis, options: &Options, only: Option<String>) {
    analysis.only_file = only.clone();
    // Only that file's source diagnostics: a manifest or command-line diagnostic is
    // about the whole package and is always printed. `build` and `test` keep every
    // diagnostic: an error anywhere in the package stops them (tools.md section 1).
    if let Some(file) = only
        && options.roots == Roots::Check
    {
        analysis
            .diagnostics
            .retain(|d| d.file == file || !d.file.ends_with(".ingot"));
    }
}

/// The display path of the file `path` in the loaded build: `name/rel` for a
/// dependency, the workspace-relative path for a member.
fn source_display_path(graph: &LoadedGraph, path: &Path) -> Option<String> {
    let key = files::normalize(path);
    for package in &graph.packages {
        for source in package.sources.iter() {
            if files::normalize(&source.absolute) == key {
                return Some(source.path.clone());
            }
        }
    }
    graph
        .extra_sources
        .iter()
        .find(|source| files::normalize(&source.absolute) == key)
        .map(|source| source.path.clone())
}

/// A source for a diagnostic that has no file: the command line.
pub fn command_line_source(text: &str) -> Source {
    Source::new("<command line>", text)
}
