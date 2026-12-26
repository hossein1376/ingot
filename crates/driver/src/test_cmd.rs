//! `ingot test [PATH] [--filter TEXT] [--seed N] [--opt] [--json]` (tools.md section 3).
//! Also runs `ingot bench`, with the same isolation and a distinct optimized harness.
//!
//! The package's `test` blocks are built into one executable whose generated entry
//! hands them to `std.sys.rt.test_start` as a table. The harness runs that executable
//! once per selected test, with the test's index and a temporary directory it made, and
//! maps the process's end to a status: exit 0 is `ok`, 1 `failed`, 101 `trapped`, and
//! anything else `crashed`.

use crate::build;
use crate::commands;
use crate::conformance::{TrapLine, parse_trap};
use crate::pipeline::{self, Analysis};
use ingot_diag::diagnostic::{json_string, write_span};
use ingot_diag::source::Span;
use ingot_sema::defs::DefId;
use std::hash::{BuildHasher, Hasher};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

/// What the command line asked for.
#[derive(Clone, Debug)]
pub struct Options {
    pub path: PathBuf,
    pub filter: Option<String>,
    pub seed: Option<u64>,
    /// `--opt`: the optimizing pipeline instead of `--fast`.
    pub opt: bool,
    pub json: bool,
    /// A benchmark build repeats the selected block this many times.
    pub iterations: Option<i64>,
}

impl Options {
    fn command(&self) -> &'static str {
        if self.iterations.is_some() {
            "bench"
        } else {
            "test"
        }
    }
}

/// One test of the executable's table.
struct Test {
    /// Its index in the table.
    index: usize,
    name: String,
    /// The full path of its module.
    module: String,
    file: String,
    span: Span,
}

/// How a test's process ended.
enum Outcome {
    Ok,
    Failed {
        error: String,
    },
    Trapped {
        trap: TrapLine,
    },
    Crashed {
        exit: Option<i32>,
        signal: Option<i32>,
    },
}

/// What running one test produced.
struct Ran {
    outcome: Outcome,
    measurement: Option<Measurement>,
    ms: f64,
    stdout: String,
    stderr: String,
}

/// Private transport, separate from arbitrary output written by a block.
struct Measurement {
    iterations: i64,
    ns: f64,
    cycles: Option<f64>,
    instructions: Option<f64>,
}
impl Measurement {
    fn read(path: &Path, iterations: i64) -> Result<Self, String> {
        let data =
            std::fs::read_to_string(path).map_err(|e| format!("reading benchmark result: {e}"))?;
        Self::parse(&data, iterations)
    }

    fn parse(data: &str, iterations: i64) -> Result<Self, String> {
        let mut fields = data.split_ascii_whitespace().map(|f| f.parse::<u64>());
        let (Some(Ok(ns)), Some(Ok(cycles)), Some(Ok(instructions)), None) =
            (fields.next(), fields.next(), fields.next(), fields.next())
        else {
            return Err("malformed benchmark result".into());
        };
        let per_iter = |n: u64| n as f64 / iterations as f64;
        Ok(Self {
            iterations,
            ns: per_iter(ns),
            cycles: (cycles != 0).then(|| per_iter(cycles)),
            instructions: (instructions != 0).then(|| per_iter(instructions)),
        })
    }
}

#[test]
fn benchmark_totals_are_averaged_and_missing_counters_are_independent() {
    let m = Measurement::parse("101 0 315\n", 2).unwrap();
    assert_eq!(m.ns, 50.5);
    assert_eq!(m.cycles, None);
    assert_eq!(m.instructions, Some(157.5));
    let m = Measurement::parse("120 68 0", 4).unwrap();
    assert_eq!(m.cycles, Some(17.0));
    assert_eq!(m.instructions, None);
    for bad in ["", "1 2", "-1 2 3", "1 2 3 4"] {
        assert!(Measurement::parse(bad, 1).is_err(), "{bad}");
    }
}

/// Run the command; the return value is the exit status (tools.md section 1). A named
/// failure that stops the command before it does its work is `Err`, which the caller
/// prints as `{"type":"error"}` and a summary under `--json`.
pub fn run(options: &Options) -> Result<u8, String> {
    let started = Instant::now();
    let seed = if options.iterations.is_some() {
        0
    } else {
        options.seed.unwrap_or_else(draw_seed)
    };
    let mut load = pipeline::Options {
        roots: if options.iterations.is_some() {
            ingot_cfg::instances::Roots::Bench
        } else {
            ingot_cfg::instances::Roots::Test
        },
        bench_filter: options.iterations.and(options.filter.clone()),
        ..pipeline::Options::default()
    };
    load.load.cache = crate::cache::default_cache();
    let mut analysis =
        pipeline::analyze_path_with(&options.path, &load).map_err(|e| e.to_string())?;
    // Diagnostics, as `check` prints them.
    for d in &analysis.diagnostics {
        if options.json {
            println!("{}", d.to_json_for(&analysis.sources, &analysis.target));
        } else {
            print!("{}", d.to_human(&analysis.sources));
        }
    }
    if analysis.workspace_root_without_package {
        return Err(format!(
            "this workspace root is not a package; {} one of its members",
            options.command()
        ));
    }
    if !analysis.diagnostics.is_empty() {
        if options.json {
            let errors = analysis.diagnostics.len();
            summary(options, false, errors, 0, 0, seed, started);
        }
        return Ok(1);
    }
    if !analysis.not_implemented.is_empty() {
        if options.iterations.is_some() {
            return Err(format!(
                "not implemented: {}",
                analysis.not_implemented.join(", ")
            ));
        }
        for what in &analysis.not_implemented {
            eprintln!("ingot: not implemented: {what}");
        }
        // No tests ran, so the text form has no count to give.
        if options.json {
            summary(options, false, 0, 0, 0, seed, started);
        }
        return Ok(2);
    }
    let tests = list_tests(&analysis);
    if tests.is_empty() {
        // Nothing to build or run.
        summary(options, true, 0, 0, 0, seed, started);
        return Ok(0);
    }
    let root = build::package_root(&options.path);
    // A private artifact prevents concurrent invocations from exchanging
    // test/bench tables between selection and execution.
    let staging = options.iterations.map(|_| make_temp_dir()).transpose()?;
    let artifact = staging.as_ref().map(|dir| dir.0.join("bench"));
    let built = match build::build_analysis_as(
        &mut analysis,
        &root,
        artifact.as_deref(),
        !options.opt,
        true,
    ) {
        Ok(built) => built,
        Err(e) => {
            // The compiler's own failure, as `build` reports one (exit 2).
            if options.json {
                for line in commands::failure_lines(options.command(), &e.to_string(), started) {
                    println!("{line}");
                }
            } else {
                eprintln!("ingot: {e}");
            }
            return Ok(2);
        }
    };
    let mut passed = 0usize;
    let mut failed = 0usize;
    for test in &tests {
        if let Some(filter) = &options.filter
            && !test.name.contains(filter.as_str())
        {
            continue;
        }
        let ran = run_one(&built.artifact, test.index, seed, options.iterations)?;
        let ok = matches!(ran.outcome, Outcome::Ok);
        if ok {
            passed += 1;
        } else {
            failed += 1;
        }
        if options.json {
            println!(
                "{}",
                test_line(&analysis, test, &ran, seed, options.command())
            );
        } else {
            print_test(test, &ran);
        }
    }
    summary(options, failed == 0, 0, passed, failed, seed, started);
    Ok(if failed == 0 { 0 } else { 1 })
}

/// A seed from the operating system's entropy: `RandomState` is seeded from it. It
/// stays below 2^32 so that every JSON reader holds it exactly.
fn draw_seed() -> u64 {
    let state = std::collections::hash_map::RandomState::new();
    state.build_hasher().finish() >> 32
}

/// The tests of the executable, in the order of its table.
fn list_tests(analysis: &Analysis) -> Vec<Test> {
    let Some(front) = &analysis.front_end else {
        return Vec::new();
    };
    let sema = &front.resolved.sema;
    ingot_codegen::test_items(sema, &analysis.instances)
        .into_iter()
        .enumerate()
        .map(|(index, def)| {
            let d = sema.def(def);
            Test {
                index,
                name: d.name.clone(),
                module: sema.module(d.module).path.clone(),
                file: d
                    .file
                    .map(|f| analysis.sources.get(f).path.clone())
                    .unwrap_or_default(),
                span: item_span(front, def),
            }
        })
        .collect()
}

/// The whole `test` item: from the keyword to the closing brace.
fn item_span(front: &pipeline::FrontEnd, def: DefId) -> Span {
    for package in &front.resolved.packages {
        if let Some(ingot_sema::hir::Item::Test(t)) = package.items.get(&def) {
            return t.span;
        }
    }
    front.resolved.sema.def(def).span
}

/// Run the test executable for the test at `index`: a fresh temporary directory
/// made before and removed after, whatever the outcome; standard input null; output
/// captured.
fn run_one(
    artifact: &Path,
    index: usize,
    seed: u64,
    iterations: Option<i64>,
) -> Result<Ran, String> {
    let dir = make_temp_dir()?;
    let mut cmd = Command::new(artifact);
    cmd.arg(index.to_string());
    let measurement = dir.0.join("measurement");
    if let Some(n) = iterations {
        // Only the nested directory is visible through the TestEnv.
        let root = dir.0.join("work");
        std::fs::create_dir(&root).map_err(|e| format!("creating benchmark directory: {e}"))?;
        cmd.arg(root).arg(n.to_string()).arg(&measurement);
    } else {
        cmd.arg(&dir.0).arg(seed.to_string());
    }
    let started = Instant::now();
    let output = cmd
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output();
    let ms = started.elapsed().as_secs_f64() * 1000.0;
    let output = output.map_err(|e| format!("could not run {}: {e}", artifact.display()))?;
    let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
    let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
    let outcome = match output.status.code() {
        Some(0) => Outcome::Ok,
        Some(1) => Outcome::Failed {
            error: error_of(&stderr),
        },
        Some(101) => match stderr.lines().rev().find_map(parse_trap) {
            Some(trap) => Outcome::Trapped { trap },
            // Status 101 without a trap line is not a trap: `trapped` promises one.
            None => Outcome::Crashed {
                exit: Some(101),
                signal: None,
            },
        },
        Some(code) => Outcome::Crashed {
            exit: Some(code),
            signal: None,
        },
        None => Outcome::Crashed {
            exit: None,
            signal: signal_of(&output.status),
        },
    };
    let measurement = match iterations {
        Some(n) if matches!(outcome, Outcome::Ok) => Some(Measurement::read(&measurement, n)?),
        Some(_) if output.status.code() == Some(2) => return Err("benchmark harness failed".into()),
        _ => None,
    };
    Ok(Ran {
        outcome,
        measurement,
        ms,
        stdout,
        stderr,
    })
}

#[cfg(unix)]
fn signal_of(status: &std::process::ExitStatus) -> Option<i32> {
    use std::os::unix::process::ExitStatusExt;
    status.signal()
}

#[cfg(not(unix))]
fn signal_of(_status: &std::process::ExitStatus) -> Option<i32> {
    None
}

/// The error of a failed test: what follows `error: ` on its line of standard error.
/// A test that exits 1 without one (it cannot, today) reports its whole standard error.
fn error_of(stderr: &str) -> String {
    stderr
        .lines()
        .find_map(|line| line.strip_prefix("error: "))
        .map(str::to_string)
        .unwrap_or_else(|| stderr.trim_end().to_string())
}

struct TempDir(PathBuf);
impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// A new empty directory under the system temporary directory.
fn make_temp_dir() -> Result<TempDir, String> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    for _ in 0..100 {
        let dir = std::env::temp_dir().join(format!(
            "ingot-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::SeqCst)
        ));
        #[cfg(unix)]
        let created = {
            use std::os::unix::fs::DirBuilderExt;
            // Only the owner should have access from the moment we
            // create the directory backing the test's Fs capability.
            std::fs::DirBuilder::new().mode(0o700).create(&dir)
        };
        #[cfg(not(unix))]
        let created = std::fs::create_dir(&dir);
        match created {
            Ok(()) => return Ok(TempDir(dir)),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(format!(
                    "could not create the temporary directory {}: {e}",
                    dir.display()
                ));
            }
        }
    }
    Err("could not find an unused temporary directory name".to_string())
}

/// The offset of `line:col` (1-based; the column counts bytes) in `text`, kept inside
/// the text.
fn offset_of(text: &str, line: u32, col: u32) -> usize {
    let mut start = 0;
    for _ in 1..line {
        match text[start..].find('\n') {
            Some(at) => start += at + 1,
            None => break,
        }
    }
    (start + col.saturating_sub(1) as usize).min(text.len())
}

/// The span a trap line names. The line carries a position and nothing else, so the
/// span is empty: `end` equals `start`, the byte the line and column name.
fn trap_span(analysis: &Analysis, trap: &TrapLine) -> Span {
    match analysis.sources.iter().find(|s| s.path == trap.file) {
        Some(source) => {
            let at = offset_of(&source.text, trap.line, trap.col);
            Span::new(at, at)
        }
        None => Span::new(0, 0),
    }
}

/// The JSON line of one test.
fn test_line(analysis: &Analysis, test: &Test, ran: &Ran, seed: u64, command: &str) -> String {
    let mut out = format!("{{\"type\":\"{command}\",\"name\":");
    json_string(&mut out, &test.name);
    out.push_str(",\"module\":");
    json_string(&mut out, &test.module);
    out.push_str(",\"span\":");
    write_span(&mut out, &analysis.sources, &test.file, test.span);
    out.push_str(",\"status\":");
    match &ran.outcome {
        Outcome::Ok => out.push_str("\"ok\""),
        Outcome::Failed { error } => {
            out.push_str("\"failed\",\"error\":");
            json_string(&mut out, error);
        }
        Outcome::Trapped { trap } => {
            out.push_str("\"trapped\",\"trap\":{\"code\":");
            json_string(&mut out, &trap.code);
            out.push_str(",\"text\":");
            json_string(&mut out, &trap.text);
            out.push_str(",\"span\":");
            write_span(
                &mut out,
                &analysis.sources,
                &trap.file,
                trap_span(analysis, trap),
            );
            out.push('}');
        }
        Outcome::Crashed { exit, signal } => {
            out.push_str("\"crashed\"");
            if let Some(code) = exit {
                out.push_str(&format!(",\"exit\":{code}"));
            }
            if let Some(signal) = signal {
                out.push_str(&format!(",\"signal\":{signal}"));
            }
        }
    }
    if let Some(m) = &ran.measurement {
        out.push_str(&format!(
            ",\"iterations\":{},\"ns_per_iter\":{}",
            m.iterations, m.ns
        ));
        if let Some(value) = m.cycles {
            out.push_str(&format!(",\"cycles_per_iter\":{value}"));
        }
        if let Some(value) = m.instructions {
            out.push_str(&format!(",\"instructions_per_iter\":{value}"));
        }
    } else {
        out.push_str(&format!(",\"ms\":{:.3}", ran.ms));
    }
    if command == "test" && !matches!(ran.outcome, Outcome::Ok) {
        out.push_str(&format!(",\"seed\":{seed}"));
    }
    out.push('}');
    out
}

/// The text form of one test: its line, and for a test that did not pass the output
/// it wrote.
fn print_test(test: &Test, ran: &Ran) {
    if let Some(m) = &ran.measurement {
        print!("{} {}: {:.3} ns/iter", test.module, test.name, m.ns);
        if let Some(value) = m.cycles {
            print!(", {value:.3} cycles/iter");
        }
        if let Some(value) = m.instructions {
            print!(", {value:.3} instructions/iter");
        }
        println!(" ({} iterations)", m.iterations);
        return;
    }
    let how = match &ran.outcome {
        Outcome::Ok => "ok".to_string(),
        Outcome::Failed { error } => format!("FAILED  error: {error}"),
        Outcome::Trapped { trap } => format!("TRAPPED {}: {}", trap.code, trap.text),
        Outcome::Crashed {
            exit: Some(code), ..
        } => format!("CRASHED exit {code}"),
        Outcome::Crashed {
            signal: Some(signal),
            ..
        } => format!("CRASHED signal {signal}"),
        Outcome::Crashed { .. } => "CRASHED".to_string(),
    };
    println!("{} {}: {how} ({:.1} ms)", test.module, test.name, ran.ms);
    if !matches!(ran.outcome, Outcome::Ok) {
        for (label, text) in [("stderr", &ran.stderr), ("stdout", &ran.stdout)] {
            for line in text.lines() {
                println!("    {label}: {line}");
            }
        }
    }
}

fn summary(
    options: &Options,
    ok: bool,
    errors: usize,
    passed: usize,
    failed: usize,
    seed: u64,
    started: Instant,
) {
    let command = options.command();
    if options.json {
        let replay = if command == "test" {
            format!(",\"seed\":{seed}")
        } else {
            String::new()
        };
        println!(
            "{{\"type\":\"summary\",\"command\":\"{command}\",\"ok\":{ok},\"protocol\":1,\"errors\":{errors},\"passed\":{passed},\"failed\":{failed}{replay},\"ms\":{}}}",
            started.elapsed().as_millis()
        );
    } else if command == "bench" {
        println!("{passed} measured, {failed} failed");
    } else {
        println!("{passed} passed, {failed} failed (seed {seed})");
    }
}
