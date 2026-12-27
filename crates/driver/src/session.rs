//! Check and query requests in one editor share the last analysis of each
//! recently used package and target. Always load first: an unopened module,
//! a dependency or std may change on disk without an overlay notification.

use crate::files;
use crate::loader::{LoadedGraph, LoadedPackage};
use crate::pipeline::{self, Analysis, BodyCache, Options};
use ingot_diag::timings::{Phase, Timings};
use std::collections::VecDeque;
use std::io;
use std::path::{Path, PathBuf};

// Fits an all-target check and the current package. A project with many open
// packages may miss more often, but editing cannot retain unbounded revisions.
const CAPACITY: usize = ingot_sema::target::TARGETS.len() + 1;

struct Entry {
    path: PathBuf,
    graph: LoadedGraph,
    std: Option<LoadedPackage>,
    bodies: BodyCache,
    analysis: Analysis,
}

#[derive(Default)]
pub(crate) struct Cache {
    entries: VecDeque<Entry>,
    parses: pipeline::ParseCache,
    #[cfg(test)]
    hits: usize,
    #[cfg(test)]
    misses: usize,
}

/// The CLI always uses the one-shot pipeline. Editor requests may borrow
/// the retained analysis, using the same output code in either case.
pub(crate) enum Session {
    Once(Option<Box<Analysis>>),
    Editor(Cache),
}

impl Default for Session {
    fn default() -> Self {
        Self::Editor(Cache::default())
    }
}

impl Session {
    pub(crate) fn analyze(&mut self, path: &Path, options: &Options) -> io::Result<&mut Analysis> {
        self.analyze_timed(path, options, None, &mut Timings::default())
    }

    /// A multi-target CLI check shares only the parse tree across targets.
    /// Editor requests use the longer-lived cache on their own session.
    pub(crate) fn analyze_timed(
        &mut self,
        path: &Path,
        options: &Options,
        batch: Option<&mut pipeline::ParseCache>,
        timings: &mut Timings,
    ) -> io::Result<&mut Analysis> {
        match self {
            Self::Once(slot) => {
                *slot = None;
                Ok(slot.insert(Box::new(pipeline::analyze_path_cached(
                    path, options, batch, timings,
                )?)))
            }
            Self::Editor(cache) => cache.analyze(path, options, timings),
        }
    }
}

impl Cache {
    /// A query may populate the declaration table's memoized type properties.
    /// Its speculative edits must use a separate, one-shot analysis.
    fn analyze(
        &mut self,
        path: &Path,
        options: &Options,
        timings: &mut Timings,
    ) -> io::Result<&mut Analysis> {
        debug_assert_eq!(options.roots, ingot_cfg::instances::Roots::Check);
        timings.enter(Phase::Load);
        let (graph, only) = pipeline::load_path(path, options)?;
        let std = pipeline::load_std_for_graph(&graph, options)?;
        timings.enter(Phase::Cache);
        let path = files::normalize(path);
        let previous = self
            .entries
            .iter()
            .position(|e| e.path == path && e.analysis.target == options.target)
            .and_then(|i| self.entries.remove(i));

        let entry = match previous {
            Some(entry)
                if entry.graph == graph && entry.std == std && entry.analysis.only_file == only =>
            {
                #[cfg(test)]
                {
                    self.hits += 1;
                }
                entry
            }
            previous => {
                #[cfg(test)]
                {
                    self.misses += 1;
                }
                let mut bodies = previous
                    .filter(|old| old.std == std && same_packages(&old.graph, &graph))
                    .map(|e| e.bodies)
                    .unwrap_or_default();
                let mut analysis = pipeline::analyze_graph_incremental(
                    graph.clone(),
                    std.clone(),
                    options,
                    &mut bodies,
                    &mut self.parses,
                    timings,
                )?;
                timings.enter(Phase::Cache);
                pipeline::select_file(&mut analysis, options, only);
                // Queries read the front end. BodyCache already owns the
                // graphs needed for the next revision.
                analysis.cfgs = Default::default();
                analysis.removed_cfgs = Default::default();
                analysis.library = Default::default();
                analysis.cost = Vec::new();
                analysis.instances = Vec::new();
                Entry {
                    path,
                    graph,
                    std,
                    bodies,
                    analysis,
                }
            }
        };
        self.entries.truncate(CAPACITY - 1);
        self.entries.push_front(entry);
        timings.enter(Phase::Other);
        Ok(&mut self.entries.front_mut().unwrap().analysis)
    }
}

// Body reuse is limited to edits within a stable package graph. Every
// manifest, module set, dependency edge and file identity must still agree.
// The body cache separately checks the resolved declarations and uses.
pub(crate) fn same_packages(old: &LoadedGraph, new: &LoadedGraph) -> bool {
    old.root == new.root
        && old.workspace == new.workspace
        && old.checked == new.checked
        && old.order == new.order
        && old.diagnostics == new.diagnostics
        && old.extra_sources == new.extra_sources
        && old.deps == new.deps
        && old.root_manifest == new.root_manifest
        && old.root_manifest_source == new.root_manifest_source
        && old.packages.len() == new.packages.len()
        && old.packages.iter().zip(&new.packages).all(|(a, b)| {
            a.root == b.root
                && a.package_name == b.package_name
                && a.manifest == b.manifest
                && a.modules == b.modules
                && !a.manifest_failed
                && !b.manifest_failed
                && a.sources.files.len() == b.sources.files.len()
                && a.sources.iter().zip(b.sources.iter()).all(|(a, b)| {
                    a.absolute == b.absolute
                        && a.path == b.path
                        && (a.path.ends_with(".ingot") || a.text == b.text)
                })
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{commands, files::Overlays, query};
    use std::fs;
    use std::time::Instant;

    fn fixture(label: &str) -> PathBuf {
        let root =
            std::env::temp_dir().join(format!("ingot-session-{}-{label}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        fs::write(root.join("ingot.toml"), "name = \"app\"\n").unwrap();
        fs::write(
            root.join("main.ingot"),
            "fn identity(value: i64) -> i64 { return value; }\n",
        )
        .unwrap();
        fs::write(
            root.join("other.ingot"),
            "fn other() -> i64 { return 1; }\n",
        )
        .unwrap();
        root.canonicalize().unwrap()
    }

    fn cache(session: &Session) -> &Cache {
        let Session::Editor(cache) = session else {
            unreachable!()
        };
        cache
    }

    #[test]
    fn checks_and_editor_queries_share_one_verified_analysis() {
        let dir = fixture("editor");
        let file = dir.join("main.ingot");
        let at = format!("{}:1:13", file.display());
        let mut session = Session::default();
        let mut overlays = Overlays::default();
        let check = |session: &mut Session, overlays: &Overlays| {
            commands::check_in(
                session,
                &dir,
                None,
                false,
                overlays,
                &mut Timings::default(),
            )
            .exit
        };
        assert_eq!(check(&mut session, &overlays), 0);
        assert!(cache(&session).parses.parsed >= 2);
        for kind in ["type", "def", "refs", "complete", "symbols"] {
            let result = query::run_in(
                &mut session,
                kind,
                Some(&at),
                file.to_str(),
                None,
                &overlays,
                Instant::now(),
            );
            assert_eq!(result.exit, 0, "{kind}: {:?}", result.lines);
        }
        let rename = query::rename_in(
            &mut session,
            &at,
            Some("x"),
            &overlays,
            true,
            Instant::now(),
        );
        assert_eq!(rename.exit, 0, "{:?}", rename.lines);
        // A preview never replaces the actual document's analysis.
        overlays.insert(&dir.with_extension("ingot"), "fn unrelated(".into());
        assert_eq!(check(&mut session, &overlays), 0);
        assert_eq!((cache(&session).hits, cache(&session).misses), (7, 1));

        // Equal-length changes to an unopened sibling must invalidate even
        // if the filesystem reports the same mtime.
        let sibling = dir.join("other.ingot");
        fs::write(&sibling, "fn other() -> i64 { return x; }\n").unwrap();
        assert_eq!(check(&mut session, &overlays), 1);
        assert_eq!(cache(&session).parses.parsed, 1);
        assert_eq!((cache(&session).hits, cache(&session).misses), (7, 2));
        overlays.insert(&sibling, "fn other() -> i64 { return 1; }\n".into());
        assert_eq!(check(&mut session, &overlays), 0);
        assert_eq!(cache(&session).parses.parsed, 1);

        overlays.insert(
            &file,
            "fn identity(value: i64) -> i64 { let result = value + 2; return result; }\n".into(),
        );
        assert_eq!(check(&mut session, &overlays), 0);
        let work = cache(&session).entries[0].bodies.work();
        assert_eq!((work.checked, work.reused), (1, 1));
        assert_eq!(cache(&session).parses.parsed, 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn dependency_ownership_reuse_stops_at_the_first_edit() {
        let dir = fixture("ownership");
        let package = |name: &str, deps: &[&str], src: &str| {
            let path = dir.join(name);
            fs::create_dir(&path).unwrap();
            let mut manifest = format!("name = \"{name}\"\n[deps]\n");
            for dep in deps {
                manifest.push_str(&format!("{dep} = {{ path = \"../{dep}\" }}\n"));
            }
            fs::write(path.join("ingot.toml"), manifest).unwrap();
            fs::write(path.join("main.ingot"), src).unwrap();
            path
        };
        let leaf = r#"pub fn value() -> i64 { return 4; }
linear struct Token { id: i64 }
test "consume" {
    let add = fn [](n: i64) -> i64 { return n + 1; };
    let t = Token.{ id: value() };
    @assert(add(t.id) == 5);
    let Token.{ id: _ } = t;
}"#;
        let shared = package("shared", &[], leaf).join("main.ingot");
        package(
            "left",
            &["shared"],
            r#"import shared.value;
pub fn sized[const n: i64]() -> i64 {
    @static_assert(n > 0, "positive");
    return value() + n;
}"#,
        );
        let branch = "import shared.value; import std.fs.File;
pub fn get() -> i64 { return value() + 1; }
pub fn close(f: File) { f.close() catch _ => {}; }";
        let right = package("right", &["shared"], branch).join("main.ingot");
        let source =
            "import left.sized; import right.get; fn run() -> i64 { return sized.[2]() + get(); }";
        let app = package("app", &["left", "right"], source);
        let file = app.join("main.ingot");
        let mut session = Session::default();
        let mut opts = Options {
            target: "aarch64-macos-m4".into(),
            ..Options::default()
        };
        let mut verify = |options: &Options, prefix: usize, error: Option<&str>| {
            let fresh = pipeline::analyze_path_with(&app, options).unwrap();
            let edited = session.analyze(&app, options).unwrap();
            assert_eq!(edited.diagnostics, fresh.diagnostics);
            assert_eq!(edited.not_implemented, fresh.not_implemented);
            assert_eq!(edited.diagnostics.first().map(|d| d.code), error);
            let bodies = &cache(&session).entries[0].bodies;
            assert_eq!(bodies.ownership_prefix, prefix);
            bodies.work().reused
        };
        // Semantic order is std, shared, left, right, app. A different
        // instantiation still runs its static assertions in phase 11.
        verify(&opts, 0, None);
        // The 17th edit drops the old type table and function entries,
        // but the empty ownership report has no arena IDs to relocate.
        for edit in 1..=18 {
            opts.load
                .overlays
                .insert(&file, source.replace("[2]", &format!("[{}]", edit + 2)));
            assert_eq!(verify(&opts, 4, None) == 0, edit == 17);
        }
        fs::write(&right, branch.replace("+ 1", "+ 2")).unwrap();
        verify(&opts, 3, None);
        // Keep an ownership error in the changed branch across an
        // unrelated app edit, then rebuild a clean prefix.
        let close = "f.close() catch _ => {};";
        opts.load
            .overlays
            .insert(&right, branch.replace(close, &close.repeat(2)));
        verify(&opts, 3, Some("E1001"));
        opts.load.overlays.remove(&file);
        verify(&opts, 0, Some("E1001"));
        opts.load.overlays.remove(&right);
        verify(&opts, 0, None);
        opts.load
            .overlays
            .insert(&file, source.replace("[2]", "[0]"));
        verify(&opts, 4, Some("E0810"));
        opts.load.overlays.remove(&file);
        verify(&opts, 0, None);
        // The shared test is not in the independent-function cache.
        opts.load
            .overlays
            .insert(&shared, leaf.replace("let Token.{ id: _ } = t;", ""));
        verify(&opts, 0, Some("E1003"));
        opts.load.overlays.remove(&shared);
        verify(&opts, 0, None);
        opts.load
            .overlays
            .insert(&file, source.replace("[2]", "[3]"));
        verify(&opts, 4, None);
        opts.load.overlays.insert(
            &file,
            source
                .replace("run()", "run(input: i64)")
                .replace("return sized", "return input + sized"),
        );
        verify(&opts, 0, None);
        opts.load.overlays.remove(&file);
        opts.target = "x86_64-linux-baseline".into();
        verify(&opts, 0, None);
        let manifest = dir.join("right/ingot.toml");
        let text = fs::read_to_string(&manifest).unwrap();
        fs::write(&manifest, text + "left = { path = \"../left\" }\n").unwrap();
        opts.load
            .overlays
            .insert(&file, source.replace("[2]", "[4]"));
        verify(&opts, 0, None);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn target_batch_reuses_only_pristine_parses_and_rechecks_dependencies() {
        let dir = fixture("targets");
        let dep = fixture("dep");
        fs::write(
            dir.join("ingot.toml"),
            format!(
                "name = \"app\"\n[deps]\ndep = {{ path = \"../{}\" }}\n",
                dep.file_name().unwrap().to_string_lossy(),
            ),
        )
        .unwrap();
        fs::write(dep.join("ingot.toml"), "name = \"dep\"\n").unwrap();
        let file = dep.join("main.ingot");
        let good = "pub fn get() -> i64 { return 1; }\n";
        fs::write(&file, good).unwrap();
        fs::write(
            dir.join("main.ingot"),
            concat!(
                "import dep.get;\n",
                "when @target.os == .linux { fn item() -> i64 { return missing; } }\n",
                "fn f() { when @target.os == .linux { no_such_fn(); } _ = get(); }\n",
            ),
        )
        .unwrap();
        let mut parses = pipeline::ParseCache::default();
        let mut options = Options {
            target: "aarch64-macos-m4".into(),
            ..Options::default()
        };
        let mut check = |opts: &Options, count: Option<usize>, errors: usize| {
            let fresh = pipeline::analyze_path_with(&dir, opts).unwrap();
            let batch = pipeline::analyze_path_cached(
                &dir,
                opts,
                Some(&mut parses),
                &mut Timings::default(),
            )
            .unwrap();
            if let Some(count) = count {
                assert_eq!(parses.parsed, count);
            }
            assert_eq!(batch.diagnostics, fresh.diagnostics);
            assert_eq!(batch.not_implemented, fresh.not_implemented);
            assert_eq!(batch.diagnostics.len(), errors, "{:?}", batch.diagnostics);
        };
        check(&options, None, 0);
        options.target = "x86_64-linux-baseline".into();
        check(&options, Some(0), 2);
        options.target = "aarch64-macos-m4".into();
        check(&options, Some(0), 0);
        fs::write(&file, good.replace("return 1", "return x")).unwrap();
        check(&options, Some(1), 1);
        options.load.overlays.insert(&file, good.into());
        check(&options, Some(1), 0);
        fs::remove_dir_all(dir).unwrap();
        fs::remove_dir_all(dep).unwrap();
    }

    #[test]
    fn cache_eviction_and_target_separation() {
        let dir = fixture("eviction");
        let mut session = Session::default();
        let overlays = Overlays::default();
        let all = |session: &mut Session| {
            commands::check_in(
                session,
                &dir,
                None,
                true,
                &overlays,
                &mut Timings::default(),
            )
        };
        assert_eq!(all(&mut session).exit, 0);
        assert_eq!(all(&mut session).exit, 0);
        let count = ingot_sema::target::TARGETS.len();
        assert_eq!(
            (cache(&session).hits, cache(&session).misses),
            (count, count)
        );
        for name in ["main.ingot", "other.ingot"] {
            assert_eq!(
                commands::check_in(
                    &mut session,
                    &dir.join(name),
                    None,
                    false,
                    &overlays,
                    &mut Timings::default()
                )
                .exit,
                0
            );
        }
        let c = cache(&session);
        assert_eq!(c.entries.len(), CAPACITY);
        assert_eq!(c.misses, count + 2);
        assert!(
            c.entries
                .iter()
                .all(|e| e.path != dir || e.analysis.target != ingot_sema::target::TARGETS[0])
        );
        fs::remove_dir_all(dir).unwrap();
    }
}
