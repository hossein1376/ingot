use super::{ingot, package, stderr, stdout};
use ingot_diag::json::{self, Json};
use std::fs;
use std::process::{Command, Output};

const MAIN: &str = "import std.Env;\npub fn main(env: &Env) {}\n";

fn phases(output: &Output, status: i32) -> Json {
    let text = stdout(output);
    assert_eq!(
        output.status.code(),
        Some(status),
        "{text}{}",
        stderr(output)
    );
    let lines: Vec<_> = text.lines().map(|l| json::parse(l).unwrap()).collect();
    let (summary, preceding) = lines.split_last().unwrap();
    assert_eq!(summary.get("type").and_then(Json::as_str), Some("summary"));
    for line in preceding {
        assert_ne!(line.get("type").and_then(Json::as_str), Some("summary"));
        assert!(line.get("timings_ns").is_none());
    }
    let values = summary.get("timings_ns").unwrap();
    let Json::Object(fields) = values else {
        panic!("{text}")
    };
    let mut sum = 0;
    for (name, value) in fields {
        let ns = value.as_i64().unwrap();
        assert!(ns >= 0);
        if name != "total" {
            sum += ns;
        }
    }
    assert!(sum > 0);
    assert_eq!(values.get("total").and_then(Json::as_i64), Some(sum));
    if ns(values, "llvm") > 0 {
        let parts = summary.get("llvm_ns").unwrap();
        let sum = ["inline", "extract", "reuse", "compile", "assembly", "other"]
            .into_iter()
            .map(|k| ns(parts, k))
            .sum::<i64>();
        assert_eq!(sum, ns(values, "llvm"));
        assert!(ns(parts, "compile") > 0);
        assert_eq!(ns(parts, "extract"), 0);
    } else {
        assert!(summary.get("llvm_ns").is_none());
    }
    values.clone()
}

fn ns(values: &Json, key: &str) -> i64 {
    values.get(key).unwrap().as_i64().unwrap()
}

#[test]
fn check_timings_are_opt_in_and_front_end_only() {
    let dir = package("check-timings", "name = \"app\"\n", MAIN);
    let plain = ingot(&["check", "--json"], &dir);
    assert!(!stdout(&plain).contains("timings_ns"));
    let human = ingot(&["check", "--timings"], &dir);
    assert!(human.stdout.is_empty());
    assert!(stderr(&human).contains("Compiler timings (ms)"));
    for flag in [
        vec!["--all-targets"],
        vec!["--target", "x86_64-linux-baseline"],
    ] {
        let mut args = vec!["check", "--timings", "--json"];
        args.extend(flag);
        let output = ingot(&args, &dir);
        assert!(output.stderr.is_empty());
        let values = phases(&output, 0);
        for key in [
            "load",
            "parse",
            "resolve",
            "declarations",
            "typecheck",
            "cfg",
            "ownership",
            "removal",
            "specialization",
        ] {
            assert!(ns(&values, key) > 0, "{key}: {values:?}");
        }
        assert_eq!(ns(&values, "cache") > 0, args.contains(&"--all-targets"));
        for key in [
            "std_cfg",
            "std_removal",
            "ir",
            "toolchain",
            "llvm",
            "link",
            "debug",
        ] {
            assert_eq!(ns(&values, key), 0);
        }
    }
    fs::write(dir.join("main.ingot"), "fn bad() -> i64 { return true; }").unwrap();
    let failed = ingot(&["check", "--timings", "--json"], &dir);
    assert_eq!(
        stdout(&failed).lines().next(),
        stdout(&ingot(&["check", "--json"], &dir)).lines().next()
    );
    assert!(ns(&phases(&failed, 1), "typecheck") > 0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn build_timings_cover_native_phases_without_changing_artifacts() {
    let dir = package("build-timings", "name = \"app\"\n", MAIN);
    let exe = dir.join("prog");
    let path = exe.to_str().unwrap();
    let mut previous = None;
    for fast in [true, false] {
        let mut args = vec!["build", "--json", "-o", path];
        if fast {
            args.push("--fast");
        }
        let ordinary = ingot(&args, &dir);
        assert!(ordinary.status.success(), "{}", stdout(&ordinary));
        assert!(!stdout(&ordinary).contains("timings_ns"));
        assert!(!stdout(&ordinary).contains("std_bodies"));
        let bytes = fs::read(&exe).unwrap();
        let ir = fs::read(exe.with_extension("ll")).unwrap();
        args.push("--timings");
        let timed = ingot(&args, &dir);
        let values = phases(&timed, 0);
        let summary = json::parse(stdout(&timed).lines().last().unwrap()).unwrap();
        let counts = summary.get("std_bodies").unwrap();
        let count = |name| counts.get(name).and_then(Json::as_i64).unwrap();
        // Include runtime dependencies discovered during native collection.
        // For an empty main, every lowered library body should be used.
        assert!(0 < count("needed") && count("needed") < count("typed"));
        assert_eq!(count("needed"), count("lowered"));
        assert_eq!(count("lowered"), count("removal"));
        if let Some(first) = previous.replace(counts.clone()) {
            assert_eq!(&first, counts);
        }
        for key in [
            "std_typecheck",
            "std_cfg",
            "std_removal",
            "ir",
            "toolchain",
            "llvm",
            "link",
        ] {
            assert!(ns(&values, key) > 0, "{key}: {values:?}");
        }
        assert_eq!(ns(&values, "debug") > 0, cfg!(target_os = "macos"));
        assert_eq!(fs::read(&exe).unwrap(), bytes);
        assert_eq!(fs::read(exe.with_extension("ll")).unwrap(), ir);
    }
    let obj = ingot(
        &[
            "build",
            "--json",
            "--timings",
            "--target",
            "x86_64-linux-baseline",
            "--emit=obj",
            "--fast",
        ],
        &dir,
    );
    let values = phases(&obj, 0);
    assert!(ns(&values, "llvm") > 0);
    assert_eq!(ns(&values, "link"), 0);
    assert_eq!(ns(&values, "debug"), 0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn build_timings_report_partial_work_on_failure() {
    let dir = package("failed-timings", "name = \"app\"\n", "fn app() {}\n");
    let args = ["build", "--json", "--timings"];
    let no_main = ingot(&args, &dir);
    assert!(stdout(&no_main).contains("E1704"));
    assert_eq!(ns(&phases(&no_main, 1), "llvm"), 0);
    let no_input = ingot(&args, &dir.join("missing.ingot"));
    assert_eq!(ns(&phases(&no_input, 2), "parse"), 0);
    fs::write(dir.join("main.ingot"), MAIN).unwrap();
    let mut invalid = args.to_vec();
    let path = dir.join("main.ingot/out");
    invalid.extend(["-o", path.to_str().unwrap()]);
    let values = phases(&ingot(&invalid, &dir), 2);
    assert!(ns(&values, "ir") > 0);
    assert_eq!(ns(&values, "link"), 0);

    // A loader error must reach the common failure handler only once.
    fs::write(dir.join("ingot.toml"), [0xff]).unwrap();
    let unreadable = ingot(&args, &dir);
    let values = phases(&unreadable, 2);
    assert_eq!(stdout(&unreadable).lines().count(), 2);
    assert!(ns(&values, "load") > 0);
    assert_eq!(ns(&values, "parse"), 0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn compiler_timings_and_program_counters_are_independent() {
    let dir = package("timings-profile", "name = \"app\"\n", MAIN);
    let exe = dir.join("prog");
    let file = dir.join("run.igprof");
    let built = ingot(
        &[
            "build",
            "--fast",
            "--profile",
            "--timings",
            "--json",
            "-o",
            exe.to_str().unwrap(),
        ],
        &dir,
    );
    assert!(ns(&phases(&built, 0), "llvm") > 0);
    assert!(!file.exists());
    let run = Command::new(exe)
        .env("INGOT_PROFILE", &file)
        .output()
        .unwrap();
    assert!(run.status.success());
    assert!(run.stdout.is_empty() && run.stderr.is_empty());
    let report = ingot(&["profile", "--json"], &file);
    assert!(report.status.success(), "{}", stdout(&report));
    assert!(!stdout(&report).contains("timings_ns"));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn incremental_build_requires_input_and_an_executable() {
    let dir = package("incremental-cli", "name = \"app\"\n", MAIN);
    let args = ["build", "--incremental", "--json", "--timings"];
    let empty = ingot(&args, &dir);
    assert!(empty.status.success());
    assert!(empty.stdout.is_empty() && empty.stderr.is_empty());
    for flag in ["--emit=obj", "--profile", "--incremental"] {
        let mut bad = args.to_vec();
        bad.push(flag);
        let rejected = ingot(&bad, &dir);
        assert_eq!(ns(&phases(&rejected, 2), "llvm"), 0);
        assert!(stdout(&rejected).contains("--incremental"));
    }
    let output = ingot(&["check", "--incremental"], &dir);
    assert_eq!(output.status.code(), Some(2));
    assert!(!dir.join("target").exists());
    fs::remove_dir_all(dir).unwrap();
}
