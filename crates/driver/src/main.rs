use ingot_diag::timings::Timings;
use ingot_driver::build;
use ingot_driver::commands;
use ingot_driver::conformance;
use ingot_driver::files::Overlays;
use ingot_driver::fix;
use ingot_driver::pipeline;
use ingot_driver::query;
use ingot_driver::serve;
use std::io::{BufRead, IsTerminal, Write};
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Instant;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let started = Instant::now();
    let mut timings = Timings::new(
        matches!(args.first().map(String::as_str), Some("check" | "build"))
            && has_flag(&args, "--timings"),
    );
    let result = run(&args, &mut timings);
    ExitCode::from(complete(&args, result, started, &timings))
}

fn complete(
    args: &[String],
    result: Result<u8, String>,
    started: Instant,
    timings: &Timings,
) -> u8 {
    let json = has_flag(driver_args(args), "--json");
    let code = match result {
        Ok(code) => code,
        Err(message) => {
            // tools.md §1 "Failures": with --json a named failure writes an `error` line
            // and its summary, with the command word as given (none: the empty string).
            if json {
                let mut lines = commands::failure_lines(&command_word(args), &message, started);
                commands::add_timings(&mut lines, timings);
                for line in lines {
                    println!("{line}");
                }
            } else {
                eprintln!("ingot: {message}");
            }
            2
        }
    };
    if !json {
        let rows = timings.rows();
        if !rows.is_empty() {
            eprintln!("Compiler timings (ms)");
            for (name, ns) in rows {
                eprintln!("  {name:<16} {:>12.3}", ns as f64 / 1_000_000.0);
                if name == "llvm" {
                    for (step, part) in timings.llvm_rows(ns) {
                        eprintln!("    {step:<14} {:>12.3}", part as f64 / 1_000_000.0);
                    }
                }
            }
        }
        if let Some(b) = timings.std_bodies() {
            eprintln!(
                "Implicit std bodies: {} typed, {} lowered, {} processed for check removal, {} needed by native code",
                b.typed, b.lowered, b.removal, b.needed
            );
        }
    }
    code
}

const USAGE: &str = "usage: ingot <check|fix|fmt|query|rename|api|cost|asm|audit|explain|layout|targets|deps|build|profile|run|test|bench|serve|conformance> [options] [path]";
const RENAME: &str = "ingot rename FILE:LINE:COL NEW [--dry-run] [--json]";
const REFS: &str = "ingot query refs FILE:LINE:COL [--json]";
const CHECK: &str = "ingot check [--target NAME | --all-targets] [--timings] [--json] [PATH]";
const BUILD: &str = "ingot build [--target NAME] [--emit=obj|--profile|--incremental] [--fast] [--timings] [--json] [-o OUTPUT] [PATH]";
const PROFILE: &str = "ingot profile FILE [--json]";
const CONFORMANCE: &str = "ingot conformance [--list] [PATH]";
const ASM: &str = "ingot asm FILE --fn NAME";
const BENCH: &str = "ingot bench [PATH] [--filter TEXT] [--iterations N] [--json]";

/// Arguments after `run --` belong to the program, even when they look
/// like compiler options.
fn driver_args(args: &[String]) -> &[String] {
    if args.first().is_some_and(|a| a == "run")
        && let Some(i) = args.iter().position(|a| a == "--")
    {
        return &args[..i];
    }
    args
}

fn run(args: &[String], timings: &mut Timings) -> Result<u8, String> {
    let Some(command) = args.first().map(String::as_str) else {
        return Err(USAGE.into());
    };
    if matches!(command, "help" | "--help" | "-h") {
        println!(
            "{USAGE}\n  {CHECK}\n  {BUILD}\n  {PROFILE}\n  {ASM}\n  {BENCH}\n  {REFS}\n  {RENAME}\n  {CONFORMANCE}"
        );
        return Ok(0);
    }
    let options = driver_args(args);
    if !matches!(command, "check" | "build") && has_flag(options, "--timings") {
        return Err("`--timings` is only supported by `ingot check` and `ingot build`".into());
    }
    if command != "build" && has_flag(options, "--incremental") {
        return Err("`--incremental` is only supported by `ingot build`".into());
    }
    if command != "build" && has_flag(options, "--profile") {
        return Err("`--profile` is only supported by `ingot build`".into());
    }
    if command != "build"
        && options
            .iter()
            .any(|a| a == "--emit" || a.starts_with("--emit="))
    {
        return Err("`--emit=obj` is only supported by `ingot build`".into());
    }
    let json = has_flag(options, "--json");
    match command {
        "check" => {
            let all_targets = has_flag(args, "--all-targets");
            if all_targets && has_flag(args, "--target") {
                return Err("use either `--target` or `--all-targets`, not both".to_string());
            }
            let path = positional(args, &["--target"]).unwrap_or_else(|| PathBuf::from("."));
            let target = flag_value(args, "--target")?;
            let mut output = commands::check_timed(
                &path,
                target.as_deref(),
                all_targets,
                &Overlays::default(),
                timings,
            );
            if json {
                commands::add_timings(&mut output.lines, timings);
                for line in &output.lines {
                    println!("{line}");
                }
            } else {
                print!("{}", output.human);
                if let Some(message) = &output.error {
                    eprintln!("ingot: {message}");
                }
                if output.exit == 0 {
                    eprintln!("ok: no diagnostics");
                }
            }
            for what in &output.not_implemented {
                eprintln!("ingot: not implemented: {what}");
            }
            Ok(output.exit)
        }
        "fix" => {
            let path = path_arg(args, &[])?;
            let dry_run = has_flag(args, "--dry-run");
            let started = Instant::now();
            let outcome = fix::fix_path(&path).map_err(|e| e.to_string())?;
            let ok = outcome.diagnostics.is_empty();
            if json {
                for edit in &outcome.edits {
                    println!("{}", edit.to_json());
                }
                for d in &outcome.diagnostics {
                    println!("{}", d.to_json(&outcome.sources));
                }
                println!(
                    "{{\"type\":\"summary\",\"command\":\"fix\",\"ok\":{ok},\"protocol\":1,\"applied\":{},\"rounds\":{},\"errors\":{},\"ms\":{}}}",
                    outcome.edits.len(),
                    outcome.rounds,
                    outcome.diagnostics.len(),
                    started.elapsed().as_millis()
                );
            } else {
                for d in &outcome.diagnostics {
                    print!("{}", d.to_human(&outcome.sources));
                }
                eprintln!(
                    "fixed {} edit(s) in {} round(s), {} error(s) remain",
                    outcome.edits.len(),
                    outcome.rounds,
                    outcome.diagnostics.len()
                );
            }
            if !dry_run {
                fix::write_back(&outcome).map_err(|e| e.to_string())?;
            }
            Ok(if ok { 0 } else { 1 })
        }
        "fmt" => {
            let started = Instant::now();
            if has_flag(args, "--stdin") {
                let (text, exit) = ingot_driver::fmt::stdin(started);
                print!("{text}");
                return Ok(exit);
            }
            let path = path_arg(args, &[])?;
            let check = has_flag(args, "--check");
            let output = ingot_driver::fmt::run(&path, check, started);
            print_output(&output, json);
            Ok(output.exit)
        }
        "explain" => {
            let started = Instant::now();
            let all = has_flag(args, "--all");
            let code = positional_from(args, 1, &[]);
            if all && code.is_some() {
                return Err("use either `explain CODE` or `explain --all`".to_string());
            }
            let output = match (all, code) {
                (true, _) => ingot_driver::reports::explain::explain_all(started),
                (false, Some(code)) => ingot_driver::reports::explain::explain(&code, started),
                (false, None) => {
                    return Err("`explain` needs a CODE, or `--all`".to_string());
                }
            };
            print_output(&output, json);
            Ok(output.exit)
        }
        "api" => {
            let started = Instant::now();
            let pkg = has_flag(args, "--pkg");
            let target = flag_value(args, "--target")?;
            let argument = positional(args, &["--target"]);
            let (path, dotted) = match &argument {
                Some(path) if path.exists() => (Some(path.as_path()), None),
                Some(path) => (None, Some(path.to_string_lossy().into_owned())),
                None => (None, None),
            };
            let dotted = dotted.as_deref();
            let output =
                ingot_driver::reports::api::api(path, dotted, pkg, target.as_deref(), started);
            print_output(&output, json);
            Ok(output.exit)
        }
        "audit" => {
            let started = Instant::now();
            let path = positional(args, &[]);
            let output = ingot_driver::reports::audit::audit(path.as_deref(), started);
            print_output(&output, json);
            Ok(output.exit)
        }
        "layout" => {
            let started = Instant::now();
            let target = flag_value(args, "--target")?;
            let Some(text) = positional_from(args, 1, &["--target"]) else {
                return Err("`layout` needs a TYPE".to_string());
            };
            let output = ingot_driver::reports::layout::layout(&text, target.as_deref(), started);
            print_output(&output, json);
            Ok(output.exit)
        }
        "targets" => {
            let started = Instant::now();
            let output = ingot_driver::reports::targets::targets(started);
            print_output(&output, json);
            Ok(output.exit)
        }
        "rename" => {
            if args.len() == 2 && args[1] == "--help" {
                println!(
                    "{RENAME}\n  Preview with --dry-run or update the checked package in place."
                );
                return Ok(0);
            }
            let mut values = Vec::new();
            for arg in &args[1..] {
                match arg.as_str() {
                    "--dry-run" | "--json" => {}
                    other if other.starts_with('-') => {
                        return Err(format!("unknown option `{other}` for ingot rename"));
                    }
                    other => values.push(other),
                }
            }
            let [at, new] = values.as_slice() else {
                return Err(format!("usage: {RENAME}"));
            };
            let output = query::rename(
                at,
                Some(new),
                &Overlays::default(),
                has_flag(args, "--dry-run"),
                Instant::now(),
            );
            print_output(&output, json);
            Ok(output.exit)
        }
        "query" => {
            let kind = args.get(1).map(String::as_str).unwrap_or("");
            if kind == "refs" && args.len() == 3 && args[2] == "--help" {
                println!(
                    "{REFS}\n  Find resolved uses across the workspace. Lines and byte columns start at 1."
                );
                return Ok(0);
            }
            let started = Instant::now();
            let outcome = if has_flag(args, "--name") {
                query::failure(kind, "not implemented: `query --name`".to_string(), started)
            } else {
                let at = positional_from(args, 2, &[]);
                let path = positional_from(args, 2, &["--match"]);
                let match_text = flag_value(args, "--match")?;
                query::run(
                    kind,
                    at.as_deref(),
                    path.as_deref(),
                    match_text.as_deref(),
                    &Overlays::default(),
                    started,
                )
            };
            if json {
                for line in &outcome.lines {
                    println!("{line}");
                }
            } else {
                print!("{}", outcome.human);
                if let Some(message) = &outcome.error {
                    eprintln!("ingot: {message}");
                }
            }
            Ok(outcome.exit)
        }
        "serve" => {
            let stdin = std::io::stdin();
            let mut input = stdin.lock();
            let stdout = std::io::stdout();
            let mut output = stdout.lock();
            let mut server = serve::Server::new();
            let mut line = String::new();
            loop {
                line.clear();
                let read = input.read_line(&mut line).map_err(|e| e.to_string())?;
                // End of input is a shutdown (tools.md §6): exit 0 with nothing written.
                if read == 0 {
                    break;
                }
                let request = line.trim_end_matches(['\n', '\r']);
                for response in server.handle(request) {
                    writeln!(output, "{response}").map_err(|e| e.to_string())?;
                }
                output.flush().map_err(|e| e.to_string())?;
                if server.shutdown_requested() {
                    break;
                }
            }
            Ok(0)
        }
        "deps" => {
            let positional: Vec<&String> = args
                .iter()
                .skip(1)
                .filter(|arg| !arg.starts_with('-'))
                .collect();
            let sub = positional.first().map(|arg| arg.as_str()).unwrap_or("");
            let output = match sub {
                "fetch" => ingot_driver::deps::fetch(&PathBuf::from("."), &Overlays::default()),
                "update" => {
                    let rev = flag_value(args, "--rev")?;
                    let name = positional
                        .get(1)
                        .map(|name| (*name).clone())
                        .unwrap_or_default();
                    if name.is_empty() || name.starts_with('-') {
                        return Err("`deps update` needs a package NAME".to_string());
                    }
                    ingot_driver::deps::update(
                        &PathBuf::from("."),
                        &name,
                        rev.as_deref(),
                        &Overlays::default(),
                    )
                }
                "" => ingot_driver::deps::list(&PathBuf::from("."), &Overlays::default()),
                other => {
                    return Err(format!("unknown `deps` command `{other}`"));
                }
            };
            if json {
                for line in &output.lines {
                    println!("{line}");
                }
            } else {
                print!("{}", output.human);
                if let Some(message) = &output.error {
                    eprintln!("ingot: {message}");
                }
            }
            Ok(output.exit)
        }
        "cost" => {
            let path = path_arg(args, &["--fn"])?;
            let function = flag_value(args, "--fn")?;
            let output = commands::cost(
                &path,
                function.as_deref(),
                has_flag(args, "--fast"),
                &Overlays::default(),
            );
            if json {
                for line in &output.lines {
                    println!("{line}");
                }
            } else {
                print!("{}", output.human);
                if let Some(message) = &output.error {
                    eprintln!("ingot: {message}");
                }
            }
            for what in &output.not_implemented {
                eprintln!("ingot: not implemented: {what}");
            }
            Ok(output.exit)
        }
        "profile" => {
            validate_options(args, &[], &["--json"])?;
            let file = positional(args, &[]).ok_or(PROFILE)?;
            let stdout = std::io::stdout();
            ingot_driver::reports::profile::report(&file, json, &mut stdout.lock())?;
            Ok(0)
        }
        "build" => {
            validate_options(
                args,
                &["--target", "-o"],
                &[
                    "--fast",
                    "--emit=obj",
                    "--profile",
                    "--incremental",
                    "--timings",
                    "--json",
                ],
            )?;
            if has_flag(args, "--profile") && has_flag(args, "--emit=obj") {
                return Err(
                    "`--profile` requires an executable, incompatible with `--emit=obj`".into(),
                );
            }
            let target = flag_value(args, "--target")?;
            if let Some(name) = &target
                && ingot_sema::Target::by_name(name).is_none()
            {
                return Err(format!("`{name}` is not a target"));
            }
            let output = flag_value(args, "-o")?;
            let fast = has_flag(args, "--fast");
            let path = path_arg(args, &["--target", "-o"])?;
            let kind = if has_flag(args, "--emit=obj") {
                build::Kind::Object
            } else if has_flag(args, "--profile") {
                build::Kind::Profile
            } else {
                build::Kind::Executable
            };
            let request = BuildCommand {
                path,
                target,
                output: output.map(PathBuf::from),
                kind,
                fast,
                json,
            };
            if !has_flag(args, "--incremental") {
                return build_command(&request, None, timings);
            }
            if kind != build::Kind::Executable {
                return Err(
                    "`--incremental` cannot be combined with `--emit=obj` or `--profile`".into(),
                );
            }
            if !json && std::io::stdin().is_terminal() {
                eprintln!("Press Enter to build, or Ctrl-D to end the session.");
            }
            // Independent timing and diagnostics per request; never include stdin idle time.
            *timings = Timings::default();
            let mut cache = build::Session::default();
            let mut last = 0;
            for line in std::io::stdin().lock().lines() {
                let line = line.map_err(|e| e.to_string())?;
                let started = Instant::now();
                let mut clock = Timings::new(has_flag(args, "--timings"));
                let result = match line.trim() {
                    "" | "build" => build_command(&request, Some(&mut cache), &mut clock),
                    _ => Err("expected a `build` or empty line on stdin".into()),
                };
                last = complete(args, result, started, &clock);
                std::io::stdout().flush().map_err(|e| e.to_string())?;
            }
            Ok(last)
        }
        "run" => {
            if has_flag(options, "--target") {
                return Err("`run` has no `--target`; it builds for the host target".to_string());
            }
            let fast = has_flag(options, "--fast");
            let mut options = pipeline::Options {
                roots: ingot_cfg::instances::Roots::Build,
                ..pipeline::Options::default()
            };
            options.load.cache = ingot_driver::cache::default_cache();
            let path = PathBuf::from(".");
            let mut analysis =
                pipeline::analyze_path_with(&path, &options).map_err(|e| e.to_string())?;
            print_analysis(&analysis, false);
            if analysis.workspace_root_without_package {
                eprintln!("ingot: this workspace root is not a package; run one of its members");
                return Ok(2);
            }
            if !analysis.diagnostics.is_empty() {
                return Ok(1);
            }
            if !analysis.not_implemented.is_empty() {
                for what in &analysis.not_implemented {
                    eprintln!("ingot: not implemented: {what}");
                }
                return Ok(2);
            }
            let root = package_root(&path);
            let built = match build::build_analysis(&mut analysis, &root, None, fast) {
                Ok(built) => built,
                Err(ingot_codegen::BuildError::NoEntryPoint) => {
                    print_no_entry(&analysis, false, timings);
                    return Ok(1);
                }
                Err(e) => {
                    eprintln!("ingot: {e}");
                    return Ok(2);
                }
            };
            let mut rest = Vec::new();
            if let Some(i) = args.iter().position(|a| a == "--") {
                rest.extend_from_slice(&args[i + 1..]);
            }
            let status = std::process::Command::new(&built.artifact)
                .args(&rest)
                .status()
                .map_err(|e| format!("could not run {}: {e}", built.artifact.display()))?;
            Ok(process_status(status))
        }
        "asm" => {
            if args.len() == 2 && args[1] == "--help" {
                println!(
                    "{ASM}\n  Show optimized native assembly for all matching instances or one exact symbol."
                );
                return Ok(0);
            }
            if json {
                return Err("ingot asm has no --json mode".into());
            }
            validate_options(args, &["--fn"], &[])?;
            let path = path_arg(args, &["--fn"])?;
            let name = flag_value(args, "--fn")?
                .filter(|n| !n.is_empty())
                .ok_or_else(|| format!("usage: {ASM}"))?;
            if !path.is_file() {
                return Err(format!("usage: {ASM}"));
            }
            let mut options = pipeline::Options {
                roots: ingot_cfg::instances::Roots::Cost,
                ..Default::default()
            };
            options.load.cache = ingot_driver::cache::default_cache();
            let mut analysis =
                pipeline::analyze_path_with(&path, &options).map_err(|e| e.to_string())?;
            print_analysis(&analysis, false);
            if !analysis.diagnostics.is_empty() {
                return Ok(1);
            }
            if !analysis.not_implemented.is_empty() {
                return Err(format!(
                    "not implemented: {}",
                    analysis.not_implemented.join(", ")
                ));
            }
            print!("{}", build::assembly(&mut analysis, &name)?);
            Ok(0)
        }
        "bench" => {
            if args.len() == 2 && args[1] == "--help" {
                println!(
                    "{BENCH}\n  Repeats each matching block N times (default 1000), optimized."
                );
                return Ok(0);
            }
            validate_options(args, &["--filter", "--iterations"], &["--json"])?;
            let filter = flag_value(args, "--filter")?;
            let iterations = match flag_value(args, "--iterations")? {
                Some(n) => n
                    .parse::<i64>()
                    .ok()
                    .filter(|&v| v > 0 && n.bytes().all(|b| b.is_ascii_digit()))
                    .ok_or_else(|| {
                        "--iterations needs a positive decimal integer up to i64::MAX".to_string()
                    })?,
                None => 1000,
            };
            ingot_driver::test_cmd::run(&ingot_driver::test_cmd::Options {
                path: path_arg(args, &["--filter", "--iterations"])?,
                filter,
                seed: None,
                opt: true,
                json,
                iterations: Some(iterations),
            })
        }
        "test" => {
            validate_options(args, &["--filter", "--seed"], &["--json", "--opt"])?;
            let filter = flag_value(args, "--filter")?;
            let seed =
                match flag_value(args, "--seed")? {
                    Some(text) => Some(text.parse::<u64>().map_err(|_| {
                        format!("`--seed` needs a non-negative integer, not `{text}`")
                    })?),
                    None => None,
                };
            let path = path_arg(args, &["--filter", "--seed"])?;
            ingot_driver::test_cmd::run(&ingot_driver::test_cmd::Options {
                path,
                filter,
                seed,
                iterations: None,
                opt: has_flag(args, "--opt"),
                json,
            })
        }
        "conformance" => {
            if args.len() == 2 && matches!(args[1].as_str(), "--help" | "-h") {
                println!(
                    "{CONFORMANCE}\n  Run one file or a directory (default conformance).\n  --list prints expectations and paths without running any cases."
                );
                return Ok(0);
            }
            validate_options(args, &[], &["--list"])?;
            let root = positional(args, &[]).unwrap_or_else(|| PathBuf::from("conformance"));
            if has_flag(args, "--list") {
                return list_conformance(&root);
            }
            let report = conformance::run(&root);
            for (path, reason) in &report.skips {
                eprintln!("SKIP {}: {reason}", path.display());
            }
            for f in &report.failures {
                eprintln!("FAIL {}: {}", f.path.display(), f.message);
            }
            eprintln!(
                "{} passed, {} failed, {} skipped",
                report.passed, report.failed, report.skipped
            );
            Ok(if report.failed == 0 { 0 } else { 1 })
        }
        other => Err(format!("unknown command `{other}`")),
    }
}

fn list_conformance(root: &std::path::Path) -> Result<u8, String> {
    use conformance::Expect;
    let cases = conformance::discover(root);
    if cases.is_empty() {
        eprintln!("FAIL {}: no conformance cases found", root.display());
        return Ok(1);
    }
    // Validate the entire selection before printing a usable inventory.
    let mut inventory = String::new();
    for case in cases {
        if !case.errors.is_empty() {
            eprintln!("FAIL {}: {}", case.path.display(), case.errors.join(", "));
            return Ok(1);
        }
        let kind = match case.expect {
            Expect::Accept => "accept",
            Expect::Reject => "reject",
            Expect::Run => "run",
            Expect::Trap => "trap",
            Expect::Cost => "cost",
        };
        inventory.push_str(&format!("{kind}\t{}\n", case.path.display()));
    }
    match std::io::stdout().write_all(inventory.as_bytes()) {
        Ok(()) => Ok(0),
        Err(e) if e.kind() == std::io::ErrorKind::BrokenPipe => Ok(0),
        Err(e) => Err(e.to_string()),
    }
}

/// Print a command's lines, or its text, exactly as the one-shot CLI does for the
/// commands that share this shape.
fn print_output(output: &commands::Output, json: bool) {
    if json {
        for line in &output.lines {
            println!("{line}");
        }
    } else {
        print!("{}", output.human);
        if let Some(message) = &output.error {
            eprintln!("ingot: {message}");
        }
    }
    for what in &output.not_implemented {
        eprintln!("ingot: not implemented: {what}");
    }
}

/// The child's exit status, or 128 + the signal that killed it. A signal is not a
/// compiler failure, so it must not collapse to status 2.
fn process_status(status: std::process::ExitStatus) -> u8 {
    if let Some(code) = status.code() {
        return (code & 0xff) as u8;
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        if let Some(signal) = status.signal() {
            return (128 + signal) as u8;
        }
    }
    2
}

fn package_root(path: &std::path::Path) -> PathBuf {
    build::package_root(path)
}

fn print_no_entry(analysis: &pipeline::Analysis, json: bool, timings: &Timings) {
    let file = analysis
        .front_end
        .as_ref()
        .and_then(|front| {
            let package = front.resolved.sema.packages.get(front.checked)?;
            let module = package.root?;
            front.resolved.sema.module(module).file
        })
        .and_then(|id| analysis.sources.files.get(id))
        .or_else(|| analysis.sources.files.first());
    let fallback = ingot_diag::source::Source::new("ingot.toml", "");
    let source = file.unwrap_or(&fallback);
    let diagnostic = ingot_diag::diagnostic::Diagnostic::new(
        "E1704",
        "`main` is missing: a build needs `pub fn main` in `main.ingot`",
        source,
        ingot_diag::source::Span::new(0, 0),
    );
    if json {
        println!(
            "{}",
            diagnostic.to_json_for(&analysis.sources, &analysis.target)
        );
        println!(
            "{{\"type\":\"summary\",\"command\":\"build\",\"ok\":false,\"protocol\":1,\"errors\":1,\"files\":{},\"target\":\"{}\",\"ms\":0{}}}",
            analysis.files,
            analysis.target,
            commands::timing_field(timings)
        );
    } else {
        print!("{}", diagnostic.to_human(&analysis.sources));
    }
}

/// The `[link]` union of the build's packages for the target being built (05 §33.2),
/// as the build summary's `link` object.
fn link_json(link: &ingot_driver::manifest::Link) -> String {
    let mut out = String::from("{\"frameworks\":[");
    for (i, framework) in link.frameworks.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        ingot_diag::diagnostic::json_string(&mut out, framework);
    }
    out.push_str("],\"libs\":[");
    for (i, lib) in link.libs.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        ingot_diag::diagnostic::json_string(&mut out, lib);
    }
    out.push_str("],\"asm\":[");
    for (i, asm) in link.asm.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        ingot_diag::diagnostic::json_string(&mut out, asm);
    }
    out.push_str("]}");
    out
}

fn print_analysis(analysis: &pipeline::Analysis, json: bool) {
    if json {
        for line in analysis
            .diagnostics
            .iter()
            .map(|d| d.to_json_for(&analysis.sources, &analysis.target))
        {
            println!("{line}");
        }
    } else {
        for d in &analysis.diagnostics {
            print!("{}", d.to_human(&analysis.sources));
        }
    }
}

struct BuildCommand {
    path: PathBuf,
    target: Option<String>,
    output: Option<PathBuf>,
    kind: build::Kind,
    fast: bool,
    json: bool,
}

fn build_command(
    request: &BuildCommand,
    mut cache: Option<&mut build::Session>,
    timings: &mut Timings,
) -> Result<u8, String> {
    let started = Instant::now();
    let path = &request.path;
    let json = request.json;
    let mut options = pipeline::Options {
        roots: ingot_cfg::instances::Roots::Build,
        ..pipeline::Options::default()
    };
    options.load.cache = ingot_driver::cache::default_cache();
    if let Some(name) = &request.target {
        options.target.clone_from(name);
    }
    let mut analysis = match cache.as_deref_mut() {
        None => pipeline::analyze_path_timed(path, &options, timings).map_err(|e| e.to_string())?,
        Some(session) => match session.prepare(path, &options, timings)? {
            build::Prepared::Analyzed(a) => *a,
            build::Prepared::Relinked(summary) => {
                report_build(summary, Some(&session.llvm), json, timings, started);
                return Ok(0);
            }
        },
    };
    print_analysis(&analysis, json);
    if analysis.workspace_root_without_package {
        return Err("this workspace root is not a package; build one of its members".to_string());
    }
    if !analysis.diagnostics.is_empty() {
        if json {
            println!(
                "{{\"type\":\"summary\",\"command\":\"build\",\"ok\":false,\"protocol\":1,\"errors\":{},\"files\":{},\"target\":\"{}\",\"ms\":{}{}}}",
                analysis.diagnostics.len(),
                analysis.files,
                analysis.target,
                started.elapsed().as_millis(),
                commands::timing_field(timings)
            );
        }
        return Ok(1);
    }
    if !analysis.not_implemented.is_empty() {
        for what in &analysis.not_implemented {
            eprintln!("ingot: not implemented: {what}");
        }
        if json {
            println!(
                "{{\"type\":\"summary\",\"command\":\"build\",\"ok\":false,\"protocol\":1,\"errors\":0,\"files\":{},\"target\":\"{}\",\"ms\":{}{}}}",
                analysis.files,
                analysis.target,
                started.elapsed().as_millis(),
                commands::timing_field(timings)
            );
        }
        return Ok(2);
    }
    let root = package_root(path);
    let result = build::build_timed(
        &mut analysis,
        &root,
        request.output.as_deref(),
        request.fast,
        request.kind,
        cache.as_deref_mut(),
        timings,
    );
    let built = match result {
        Ok(built) => built,
        Err(ingot_codegen::BuildError::NoEntryPoint) => {
            print_no_entry(&analysis, json, timings);
            return Ok(1);
        }
        Err(e) => return Err(e.to_string()),
    };
    report_build(
        build::Summary::new(&analysis, built.artifact),
        cache.map(|s| &s.llvm),
        json,
        timings,
        started,
    );
    Ok(0)
}

fn report_build(
    summary: build::Summary,
    cache: Option<&ingot_codegen::llvm::Incremental>,
    json: bool,
    timings: &Timings,
    started: Instant,
) {
    if json {
        println!(
            "{{\"type\":\"summary\",\"command\":\"build\",\"ok\":true,\"protocol\":1,\"errors\":0,\"files\":{},\"target\":\"{}\",\"artifact\":{},\"link\":{}{},\"ms\":{}{}}}",
            summary.files,
            summary.target,
            {
                let mut s = String::new();
                ingot_diag::diagnostic::json_string(
                    &mut s,
                    &summary.artifact.display().to_string(),
                );
                s
            },
            link_json(&summary.link),
            cache
                .map(|c| format!(
                    ",\"objects\":{{\"compiled\":{},\"reused\":{}}}",
                    c.compiled, c.reused
                ))
                .unwrap_or_default(),
            started.elapsed().as_millis(),
            commands::timing_field(timings)
        );
    } else {
        println!("built {}", summary.artifact.display());
        if let Some(c) = cache {
            println!("objects: {} compiled, {} reused", c.compiled, c.reused);
        }
    }
}

/// The command word as the user gave it: the first argument when it is not a flag.
fn command_word(args: &[String]) -> String {
    match args.first() {
        Some(word) if !word.starts_with('-') => word.clone(),
        _ => String::new(),
    }
}

/// Commands with at most one path and no forwarded arguments.
fn validate_options(args: &[String], valued: &[&str], flags: &[&str]) -> Result<(), String> {
    let mut it = args.iter().skip(1);
    let mut path = false;
    let mut seen = std::collections::BTreeSet::new();
    while let Some(arg) = it.next() {
        if !arg.starts_with('-') {
            if path {
                return Err(format!("unexpected argument `{arg}`"));
            }
            path = true;
        } else if !seen.insert(arg) {
            return Err(format!("duplicate option `{arg}`"));
        } else if valued.contains(&arg.as_str()) {
            if it.next().is_none_or(|v| v.starts_with("--")) {
                return Err(format!("{arg} needs a value"));
            }
        } else if !flags.contains(&arg.as_str()) {
            return Err(format!("unknown option `{arg}` for ingot {}", args[0]));
        }
    }
    Ok(())
}

/// The value of `--flag VALUE`, if the flag is given.
fn flag_value(args: &[String], flag: &str) -> Result<Option<String>, String> {
    match args.iter().position(|a| a == flag) {
        None => Ok(None),
        Some(i) => match args.get(i + 1) {
            Some(v) if !v.starts_with("--") => Ok(Some(v.clone())),
            _ => Err(format!("{flag} needs a value")),
        },
    }
}

fn has_flag(args: &[String], flag: &str) -> bool {
    args.iter().any(|a| a == flag)
}

fn path_arg(args: &[String], value_flags: &[&str]) -> Result<PathBuf, String> {
    if let Some(path) = positional(args, value_flags) {
        if path.is_dir() {
            return Ok(path);
        }
        if !path.exists() {
            return Err(format!("{} does not exist", path.display()));
        }
        return Ok(path);
    }
    // tools.md §2: PATH defaults to the current package.
    Ok(PathBuf::from("."))
}

fn positional(args: &[String], value_flags: &[&str]) -> Option<PathBuf> {
    let mut i = 1;
    while i < args.len() {
        let arg = &args[i];
        if value_flags.contains(&arg.as_str()) {
            i += 2;
            continue;
        }
        if arg.starts_with('-') {
            i += 1;
            continue;
        }
        return Some(PathBuf::from(arg));
    }
    None
}

fn positional_from(args: &[String], start: usize, value_flags: &[&str]) -> Option<String> {
    let mut i = start;
    while i < args.len() {
        let arg = &args[i];
        if value_flags.contains(&arg.as_str()) {
            i += 2;
            continue;
        }
        if arg.starts_with('-') {
            i += 1;
            continue;
        }
        return Some(arg.clone());
    }
    None
}
