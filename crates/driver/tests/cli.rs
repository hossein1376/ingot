//! Command-line checks, build errors and native stream clients.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicUsize, Ordering};

#[path = "cli/profile.rs"]
mod profile;
#[path = "cli/timings.rs"]
mod timings;

fn scratch(label: &str) -> PathBuf {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let dir = std::env::temp_dir().join(format!(
        "ingot-cli-{}-{label}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::SeqCst)
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn package(label: &str, manifest: &str, main: &str) -> PathBuf {
    let dir = scratch(label);
    fs::write(dir.join("ingot.toml"), manifest).unwrap();
    fs::write(dir.join("main.ingot"), main).unwrap();
    dir
}

fn ingot(args: &[&str], dir: &Path) -> Output {
    Command::new(env!("CARGO_BIN_EXE_ingot"))
        .args(args)
        .arg(dir)
        .output()
        .unwrap()
}

fn stdout(o: &Output) -> String {
    String::from_utf8_lossy(&o.stdout).into_owned()
}

fn stderr(o: &Output) -> String {
    String::from_utf8_lossy(&o.stderr).into_owned()
}

#[test]
fn a_package_with_nothing_to_check_is_accepted() {
    let dir = package("empty", "name = \"app\"\n", "import std.Env;\n");
    // The import is unused, which is an error.
    let o = ingot(&["check"], &dir);
    assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
    assert!(stdout(&o).contains("E0310"));

    let dir = package("empty2", "name = \"app\"\n", "// nothing here\n");
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}{}", stdout(&o), stderr(&o));
    let out = stdout(&o);
    assert!(out.contains("\"ok\":true"), "{out}");
    assert!(!out.contains("not_implemented"), "{out}");
}

#[test]
fn checking_one_file_of_a_package_prints_only_that_files_diagnostics() {
    let dir = package(
        "one-file",
        "name = \"app\"\n",
        "fn main_error() -> i64 {\n    return true;\n}\n",
    );
    fs::write(
        dir.join("other.ingot"),
        "fn other_error() -> i64 {\n    return true;\n}\n",
    )
    .unwrap();
    let o = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .args(["check"])
        .arg(dir.join("main.ingot"))
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
    let out = stdout(&o);
    assert!(out.contains("main.ingot"), "{out}");
    assert!(!out.contains("other.ingot"), "{out}");

    let o = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .args(["check"])
        .arg(dir.join("other.ingot"))
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
    let out = stdout(&o);
    assert!(out.contains("other.ingot"), "{out}");
    assert!(!out.contains("main.ingot"), "{out}");
}

#[test]
fn a_relative_file_path_finds_the_manifest_above_it() {
    let dir = package(
        "relative",
        "name = \"app\"\n",
        "fn a() -> i64 { return 1; }\n",
    );
    fs::create_dir_all(dir.join("sub")).unwrap();
    fs::write(
        dir.join("sub/other.ingot"),
        "fn b() -> i64 {\n    return true;\n}\n",
    )
    .unwrap();
    // From the package root and from the file's own directory, the path printed is
    // relative to the package root.
    for (cwd, arg) in [
        (dir.clone(), "sub/other.ingot"),
        (dir.join("sub"), "other.ingot"),
    ] {
        let o = Command::new(env!("CARGO_BIN_EXE_ingot"))
            .args(["check", arg])
            .current_dir(&cwd)
            .output()
            .unwrap();
        assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
        assert!(stdout(&o).contains("sub/other.ingot:2:"), "{}", stdout(&o));
    }
}

#[test]
fn checking_one_file_still_prints_the_manifests_diagnostics() {
    let dir = package(
        "one-file-manifest",
        "name = 3\n",
        "fn a() -> i64 { return 1; }\n",
    );
    let o = ingot(&["check"], &dir.join("main.ingot"));
    assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
    assert!(stdout(&o).contains("E1701"), "{}", stdout(&o));
}

#[test]
fn a_package_with_checked_bodies_is_accepted() {
    let dir = package("decl", "name = \"app\"\n", "fn f() -> i64 { return 1; }\n");
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}", stdout(&o));
    let out = stdout(&o);
    let summary = out.lines().last().unwrap();
    assert!(summary.contains("\"ok\":true"), "{summary}");
    assert!(!summary.contains("\"not_implemented\""), "{summary}");
    assert!(summary.contains("\"errors\":0"), "{summary}");
    assert!(summary.contains("\"files\":1"), "{summary}");
}

#[test]
fn a_package_of_checked_declarations_is_accepted() {
    // Phases 1 to 6 check every item here: types, a constant, an alias, an interface
    // and a foreign declaration. There is no body and no constant outside the
    // evaluated subset.
    let main = "const width: i64 = 2 + 2;\n\
                struct Row { cells: [width]u8 }\n\
                type Rows = [3]Row;\n\
                interface Measure { fn measure(self: &Self) -> i64; }\n\
                extern \"c\" { fn abs(x: i32) -> i32; }\n";
    let dir = package("decls-only", "name = \"app\"\n", main);
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}{}", stdout(&o), stderr(&o));
    assert!(stdout(&o).contains("\"ok\":true"), "{}", stdout(&o));
    assert!(!stdout(&o).contains("not_implemented"));
}

#[test]
fn a_declaration_error_is_a_rejection() {
    let dir = package(
        "decl-error",
        "name = \"app\"\n",
        "const too_big: u8 = 255 + 1;\n",
    );
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(1));
    assert!(stdout(&o).contains("\"code\":\"E0806\""), "{}", stdout(&o));
}

#[test]
fn a_struct_constant_is_evaluated() {
    // A struct value is outside the direct evaluator's subset; the interpreter
    // evaluates it, so the package has nothing left unchecked.
    let dir = package(
        "const-eval",
        "name = \"app\"\n",
        "struct P { x: i64 }\nconst origin: P = P.{ x: 0 };\n",
    );
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}", stderr(&o));
    assert!(stdout(&o).contains("\"ok\":true"), "{}", stdout(&o));
}

#[test]
fn an_error_is_a_rejection_even_when_checking_is_incomplete() {
    let dir = package(
        "reject",
        "name = \"app\"\n",
        "fn f() -> i64 { return nope; }\n",
    );
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(1));
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E0304\""), "{out}");
    assert!(out.contains("\"ok\":false"), "{out}");
}

#[test]
fn the_target_selects_the_branch_of_a_when() {
    let main = "when @target.os == .macos {\n\
                fn here() -> i64 { return 1; }\n\
                } else {\n\
                fn there() -> i64 { return 2; }\n\
                }\n\
                fn f() -> i64 { return here(); }\n";
    let dir = package("when", "name = \"app\"\n", main);
    let o = ingot(&["check", "--json", "--target", "aarch64-macos-m4"], &dir);
    assert!(!stdout(&o).contains("E0304"), "{}", stdout(&o));
    assert!(stdout(&o).contains("\"targets\":[\"aarch64-macos-m4\"]"));
    let o = ingot(
        &["check", "--json", "--target", "x86_64-linux-znver4"],
        &dir,
    );
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E0304\""), "{out}");
    assert!(
        out.contains("\"targets\":[\"x86_64-linux-znver4\"]"),
        "{out}"
    );
    assert_eq!(o.status.code(), Some(1));
}

#[test]
fn simd_aliases_and_scalar_target_fields_follow_the_selected_profile() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/types/simd_aliases.ingot");
    let dir = package(
        "simd-width",
        "name = \"app\"\n",
        r#"
import std.simd;

fn widths() {
    when @target.arch == .aarch64 {
        @static_assert(@lanes(simd.F32) == 4 && @target.simd_bits == 128, "NEON");
        @static_assert(@target.hybrid_cores && !@target.smt && @target.gpu_unified, "M4");
        @static_assert(@target.cache_line == 128 && @target.page_size == 16384, "Darwin");
    } else when @target.cpu == .baseline {
        @static_assert(@lanes(simd.F32) == 4 && @target.simd_bits == 128, "SSE2");
        @static_assert(!@target.hybrid_cores && !@target.smt && !@target.gpu_unified, "portable");
        @static_assert(@target.cache_line == 64 && @target.page_size == 4096, "Linux");
        @static_assert(@target.has(.sse2) && !@target.has(.avx2), "x86-64 baseline");
    } else {
        @static_assert(@lanes(simd.F32) == 16 && @target.simd_bits == 512, "AVX-512");
        @static_assert(!@target.hybrid_cores && @target.smt && !@target.gpu_unified, "Zen 4");
        @static_assert(@target.cache_line == 64 && @target.page_size == 4096, "x86-64");
    }
}
"#,
    );
    let o = ingot(&["check", "--all-targets"], &dir);
    assert!(o.status.success(), "{o:?}");
    let o = ingot(&["check", "--all-targets"], &source);
    assert!(o.status.success(), "{o:?}");
    let fields = source.with_file_name("target_fields.ingot");
    let o = ingot(&["check", "--all-targets"], &fields);
    assert!(o.status.success(), "{o:?}");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn an_unknown_target_is_e1702() {
    let dir = package("target", "name = \"app\"\n", "// nothing\n");
    let o = ingot(&["check", "--json", "--target", "riscv64"], &dir);
    assert_eq!(o.status.code(), Some(1));
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E1702\""), "{out}");
    assert!(out.lines().last().unwrap().contains("\"ok\":false"));
}

#[test]
fn all_targets_checks_every_target() {
    let dir = package("all", "name = \"app\"\n", "// nothing\n");
    let o = ingot(&["check", "--all-targets"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}", stderr(&o));
}

#[test]
fn a_missing_manifest_is_e1701_on_the_command_line_but_not_in_the_harness() {
    let dir = scratch("nomanifest");
    fs::write(dir.join("main.ingot"), "// nothing\n").unwrap();
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(1));
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E1701\""), "{out}");
    assert!(out.contains("\"file\":\"ingot.toml\""), "{out}");

    let options = ingot_driver::pipeline::Options {
        load: ingot_driver::loader::LoadOptions {
            harness: true,
            ..Default::default()
        },
        ..Default::default()
    };
    let a = ingot_driver::pipeline::analyze_path_with(&dir, &options).unwrap();
    assert!(a.diagnostics.is_empty());
}

#[test]
fn a_path_dependency_without_a_manifest_is_e1701_at_the_entry() {
    let dir = package(
        "deps",
        "name = \"app\"\n[deps]\ncsv = { path = \"../csv\" }\n",
        "// nothing\n",
    );
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(1), "{}", stdout(&o));
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E1701\""), "{out}");
    assert!(out.contains("\"line\":3"), "{out}");
}

#[test]
fn a_bad_manifest_is_reported_and_the_package_is_not_resolved() {
    let dir = package(
        "badtoml",
        "name = \"app\"\nbogus = 1\n",
        "fn f() -> i64 { return nope; }\n",
    );
    let o = ingot(&["check", "--json"], &dir);
    assert_eq!(o.status.code(), Some(1));
    let out = stdout(&o);
    assert!(out.contains("\"code\":\"E1701\""), "{out}");
    // The package name is not known, so names are not resolved.
    assert!(!out.contains("E0304"), "{out}");
}

#[test]
fn a_missing_path_with_json_writes_an_error_line_and_a_summary() {
    let dir = scratch("missing-json");
    let missing = dir.join("nope");
    let o = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .args(["check", "--json"])
        .arg(&missing)
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(2));
    let out = stdout(&o);
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines.len(), 2, "{out}");
    assert!(
        lines[0].starts_with("{\"type\":\"error\",\"message\":\""),
        "{out}"
    );
    assert!(lines[0].contains("does not exist"), "{out}");
    assert_eq!(
        lines[1].rsplit_once("\"ms\":").map(|(head, _)| head),
        Some("{\"type\":\"summary\",\"command\":\"check\",\"ok\":false,\"protocol\":1,"),
        "{out}"
    );
}

#[test]
fn an_unknown_command_with_json_writes_an_error_line_and_a_summary() {
    let o = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .args(["bogus", "--json"])
        .output()
        .unwrap();
    assert_eq!(o.status.code(), Some(2));
    let out = stdout(&o);
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines.len(), 2, "{out}");
    assert!(lines[0].contains("unknown command `bogus`"), "{out}");
    assert!(
        lines[1].starts_with(
            "{\"type\":\"summary\",\"command\":\"bogus\",\"ok\":false,\"protocol\":1,"
        ),
        "{out}"
    );
}

#[test]
fn all_targets_with_json_writes_one_summary_over_every_target() {
    let dir = package("all-json", "name = \"app\"\n", "// nothing\n");
    let o = ingot(&["check", "--json", "--all-targets"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}", stdout(&o));
    let out = stdout(&o);
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines.len(), 1, "{out}");
    assert!(
        lines[0].contains(
            "\"targets\":[\"aarch64-macos-m4\",\"x86_64-linux-znver4\",\"x86_64-windows-znver4\",\"x86_64-linux-baseline\"]"
        ),
        "{out}"
    );
}

#[test]
fn the_output_is_the_same_on_every_run() {
    let dir = package(
        "determinism",
        "name = \"app\"\n",
        "fn f() -> i64 { return nope + nada; }\nfn g(x: Nothing) { }\n",
    );
    let first = stdout(&ingot(&["check", "--json"], &dir));
    for _ in 0..3 {
        let again = stdout(&ingot(&["check", "--json"], &dir));
        let strip = |s: &str| -> String {
            s.lines()
                .map(|l| match l.find("\"ms\":") {
                    Some(i) => l[..i].to_string(),
                    None => l.to_string(),
                })
                .collect::<Vec<_>>()
                .join("\n")
        };
        assert_eq!(strip(&first), strip(&again));
    }
}

#[test]
fn cost_prints_surviving_checks_and_exits_clean() {
    let dir = package(
        "cost",
        "name = \"app\"\n",
        "fn first(xs: []i64, i: i64) -> i64 {\n    return xs[i];\n}\n\nfn second() -> i64 {\n    return 2 + 3;\n}\n",
    );
    let o = ingot(&["cost", "--fast", "--json"], &dir);
    assert_eq!(o.status.code(), Some(0), "{}{}", stdout(&o), stderr(&o));
    let out = stdout(&o);
    assert!(
        out.contains("\"type\":\"cost\",\"kind\":\"bounds_check\",\"fn\":\"app.first\""),
        "{out}"
    );
    assert!(!out.contains("app.second"), "{out}");
    let summary = out.lines().last().unwrap();
    assert!(summary.contains("\"checks\":1"), "{summary}");
    assert!(summary.contains("\"not_implemented\":[]"), "{summary}");
    assert!(!stderr(&o).contains("not implemented"), "{}", stderr(&o));

    let o = ingot(&["cost", "--fast", "--json", "--fn", "app.second"], &dir);
    let out = stdout(&o);
    assert!(!out.contains("\"type\":\"cost\""), "{out}");
    assert!(
        out.lines().last().unwrap().contains("\"checks\":0"),
        "{out}"
    );
}

#[test]
fn cost_prints_diagnostics_and_filters_to_one_file() {
    let dir = package(
        "cost-files",
        "name = \"app\"\n",
        "fn main_pick(xs: []i64, i: i64) -> i64 {\n    return xs[i];\n}\n",
    );
    fs::write(
        dir.join("lib.ingot"),
        "pub fn lib_pick(xs: []i64, i: i64) -> i64 {\n    return xs[i];\n}\n",
    )
    .unwrap();
    let main = dir.join("main.ingot").to_string_lossy().into_owned();
    let o = ingot(&["cost", "--json", &main], &dir);
    let out = stdout(&o);
    assert!(out.contains("app.main_pick"), "{out}");
    assert!(
        out.contains("\"kind\":\"frame\",\"fn\":\"app.main_pick\""),
        "{out}"
    );
    assert!(!out.contains("lib_pick"), "{out}");
    assert!(
        out.lines().last().unwrap().contains("\"checks\":2"),
        "{out}"
    );

    let bad = dir.join("bad.ingot");
    fs::write(&bad, "fn bad() -> i64 {\n    return nope;\n}\n").unwrap();
    let bad = bad.to_string_lossy().into_owned();
    let o = ingot(&["cost", "--json", &bad], &dir);
    assert_eq!(o.status.code(), Some(1), "{}{}", stdout(&o), stderr(&o));
    let out = stdout(&o);
    assert!(out.contains("\"type\":\"diagnostic\""), "{out}");
    assert!(
        out.lines().last().unwrap().contains("\"errors\":1"),
        "{out}"
    );
}

#[test]
fn cost_covers_callable_instances_and_unchecked_slices_in_both_modes() {
    use ingot_diag::json::{self, Json};
    let cases = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance");
    let report = |case: &str, fast: bool| {
        let mut args = vec!["cost", "--json"];
        if fast {
            args.push("--fast");
        }
        let output = ingot(&args, &cases.join(case));
        assert!(output.status.success(), "{case}: {output:?}");
        let mut rows: Vec<_> = stdout(&output)
            .lines()
            .map(|s| json::parse(s).unwrap())
            .collect();
        let summary = rows.pop().unwrap();
        assert_eq!(summary.get("not_implemented"), Some(&Json::Array(vec![])));
        rows
    };
    for fast in [true, false] {
        let rows = report("generics/fn_bound_dynamic.ingot", fast);
        for (name, expected) in [
            ("fn_bound_dynamic.apply", &["dyn", "fn"][..]),
            ("fn_bound_dynamic.twice", &["dyn"][..]),
        ] {
            let sites = |kind: &'static str| {
                rows.iter().filter(move |row| {
                    row.get("fn").and_then(Json::as_str) == Some(name)
                        && row.get("kind").and_then(Json::as_str) == Some(kind)
                })
            };
            let mut through: Vec<_> = sites("indirect_call")
                .map(|row| row.get("through").unwrap().as_str().unwrap())
                .collect();
            through.sort();
            assert_eq!(through, expected);
            assert_eq!(sites("park_point").count(), 1);
        }
        let slices = report("unsafe/unchecked_slice.ingot", fast);
        assert!(
            !slices.iter().any(|row| row.get("fn").and_then(Json::as_str)
                == Some("unchecked_slice.window")
                && row.get("kind").and_then(Json::as_str) == Some("bounds_check"))
        );
        let direct = report("generics/fn_bound_mentions_signature.ingot", fast);
        assert!(!direct.iter().any(|row| matches!(
            row.get("kind").and_then(Json::as_str),
            Some("indirect_call" | "park_point")
        )));
        report("types/zero_enum_tag_value.ingot", fast);
        // This library deliberately contains uninitialized data. Compile only.
        report("unsafe/unchecked_builtins.ingot", fast);
    }
}

#[test]
fn optimized_cost_matches_the_built_program_and_preserves_semantic_rows() {
    use ingot_diag::json::{self, Json};
    use ingot_sema::target::{Abi, HOST};
    let source = include_str!("ir/optimization.ingot");
    let dir = package("optimized-cost", "name = \"demo\"\n", source);
    let report = |args: &[&str]| {
        let run = ingot(args, &dir);
        assert!(run.status.success(), "{run:?}");
        let mut rows: Vec<_> = stdout(&run)
            .lines()
            .map(|line| json::parse(line).unwrap())
            .collect();
        let summary = rows.pop().unwrap();
        assert_eq!(
            summary.get("checks").and_then(Json::as_i64),
            Some(rows.len() as i64)
        );
        rows
    };
    let rows = report(&["cost", "--json"]);
    let fast = report(&["cost", "--fast", "--json"]);
    assert!(
        !dir.join("target").exists(),
        "cost published build artifacts"
    );
    let kind = |r: &Json, k| r.get("kind").and_then(Json::as_str) == Some(k);
    let name = |r: &Json, f| r.get("fn").and_then(Json::as_str) == Some(f);
    let original: Vec<_> = rows
        .iter()
        .filter(|r| !kind(r, "frame") && !kind(r, "not_inlined") && !kind(r, "loop"))
        .cloned()
        .collect();
    assert_eq!(original, fast);
    assert_eq!(fast.len(), 2);
    assert!(fast.iter().all(|r| kind(r, "bounds_check")));
    let at = |r: &Json, key| {
        r.get("span")
            .unwrap()
            .get(key)
            .unwrap()
            .get("offset")
            .and_then(Json::as_i64)
            .unwrap() as usize
    };
    let text = |r: &Json| &source[at(r, "start")..at(r, "end")];
    let loops: Vec<_> = rows.iter().filter(|r| kind(r, "loop")).collect();
    assert_eq!(loops.len(), 2, "{loops:?}");
    for row in loops {
        assert!(text(row).starts_with("for i in 0..xs.len"), "{row:?}");
        let vectorized = name(row, "demo.sum");
        assert_eq!(
            row.get("vectorized").and_then(Json::as_bool),
            Some(vectorized)
        );
        assert_eq!(
            row.get("bits").and_then(Json::as_i64),
            vectorized.then_some(128)
        );
        if vectorized {
            assert!(row.get("reason").is_none());
        } else {
            assert!(
                name(row, "demo.fold")
                    && row
                        .get("reason")
                        .and_then(Json::as_str)
                        .is_some_and(|s| !s.is_empty())
            );
        }
    }
    let calls: Vec<_> = rows.iter().filter(|r| kind(r, "not_inlined")).collect();
    assert_eq!(calls.len(), 3, "{calls:?}");
    for row in calls {
        let callee = row.get("callee").and_then(Json::as_str).unwrap();
        let reason = row.get("reason").and_then(Json::as_str).unwrap();
        assert!(reason.contains("noinline"), "{row:?}");
        let call = text(row);
        assert_eq!(
            Some(callee),
            match call {
                "adjust(total +% xs[i])" => Some("demo.adjust"),
                "sum(xs)" => Some("demo.sum"),
                "fold(xs)" => Some("demo.fold"),
                _ => None,
            },
            "{row:?}"
        );
    }
    let measured = rows
        .iter()
        .find(|r| kind(r, "frame") && name(r, "demo.measure"))
        .unwrap();
    assert_eq!(text(measured), "measure");
    assert_eq!(
        measured.get("symbol").and_then(Json::as_str),
        Some("measure")
    );
    let frame = measured.get("bytes").and_then(Json::as_i64).unwrap();
    assert!(frame >= 1024);

    // Compare against a separate compile of the *build* IR. In particular,
    // frame size includes target spills and the ABI's saved registers.
    build_native(&dir, &dir.join("prog"), false);
    let host = HOST.unwrap();
    let (vector_add, call, end) = match host.platform.abi {
        Abi::AppleArm64 => ("add.4s", "bl\t", "; -- End function"),
        Abi::SystemVAMD64 => ("paddd", "callq\t", "# -- End function"),
        Abi::MicrosoftX64 => panic!("no Windows backend"),
    };
    let output = Command::new(ingot_codegen::llvm::find().unwrap())
        .current_dir(&dir)
        .arg(format!("--target={}", host.platform.triple))
        .arg(host.cpu_flag.clang_arg())
        .args([
            "-fPIC",
            "-O2",
            "-S",
            "-fstack-usage",
            "prog.ll",
            "-o",
            "check.s",
        ])
        .output()
        .unwrap();
    assert!(output.status.success(), "{output:?}");
    let usage = fs::read_to_string(dir.join("check.su")).unwrap();
    assert!(
        usage.contains(&format!(":measure\t{frame}\tstatic")),
        "{usage}"
    );
    let asm = fs::read_to_string(dir.join("check.s")).unwrap();
    assert!(
        asm.lines()
            .any(|l| l.split_whitespace().next() == Some(vector_add))
    );
    // A lookup by the frame's linkage name must reproduce the actual
    // optimized body, including its source locations and return sequence.
    let selected = ingot(
        &[
            "asm",
            "--fn",
            measured.get("symbol").and_then(Json::as_str).unwrap(),
        ],
        &dir.join("main.ingot"),
    );
    assert!(selected.status.success(), "{selected:?}");
    let listing = stdout(&selected);
    let (_, body) = listing.split_once('\n').unwrap();
    assert!(body.contains("-- Begin function measure\n"));
    assert!(body.trim_end().ends_with(end));
    assert!(asm.contains(body), "{listing}");
    assert!(
        asm.lines()
            .any(|l| l.trim().starts_with(call) && l.contains("demo.adjust"))
    );
    let human = ingot(&["cost", "--fn", "demo.fold"], &dir);
    let out = stdout(&human);
    assert!(
        human.status.success()
            && out.contains("vectorized=false reason=")
            && out.contains("callee=demo.adjust reason=")
            && out.contains("bytes=")
            && !out.contains("bounds_check"),
        "{human:?}"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn optimized_cost_distinguishes_generic_stack_frames() {
    use ingot_diag::json::{self, Json};
    let dir = package(
        "generic-frames",
        "name = \"demo\"\n",
        r#"noinline fn pick[T: Copy](xs: []T, i: i64) -> T { return xs[i]; }
fn byte(xs: []u8, i: i64) -> u8 { return pick(xs, i); }
fn word(xs: []u32, i: i64) -> u32 { return pick(xs, i); }
"#,
    );
    let run = ingot(&["cost", "--json", "--fn", "demo.pick"], &dir);
    assert!(run.status.success(), "{run:?}");
    let rows: Vec<_> = stdout(&run)
        .lines()
        .map(|line| json::parse(line).unwrap())
        .collect();
    let symbols: Vec<_> = rows
        .iter()
        .filter(|row| row.get("kind").and_then(Json::as_str) == Some("frame"))
        .map(|row| row.get("symbol").and_then(Json::as_str).unwrap())
        .collect();
    assert_eq!(symbols.len(), 2, "{rows:?}");
    assert!(symbols.iter().any(|s| s.ends_with(":u8")));
    assert!(symbols.iter().any(|s| s.ends_with(":u32")));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn optimized_cost_covers_an_eliminated_loop_in_a_library() {
    let dir = package(
        "eliminated-loop",
        "name = \"demo\"\n",
        r#"fn closed() -> i64 {
    var s: i64 = 0;
    for i in 0..3 {
        s +%= i;
    }
    return s;
}

fn untouched() -> i64 { return 1; }
"#,
    );
    let run = ingot(&["cost", "--json", "--fn", "demo.closed"], &dir);
    let out = stdout(&run);
    assert!(
        run.status.success() && !out.contains("untouched"),
        "{run:?}"
    );
    assert_eq!(out.matches("\"kind\":\"loop\"").count(), 1, "{out}");
    assert!(
        out.contains("\"vectorized\":false,\"reason\":") && out.contains("\"bytes\":0"),
        "{out}"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn cost_explains_spawn_routes_in_a_library_without_a_main() {
    use ingot_diag::json::{self, Json};

    // A local name matching the std item must remain an ordinary call.
    // Polling before or after a yield cannot override the blocking effect.
    let dir = package(
        "spawn-cost",
        "name = \"demo\"\n",
        r#"import std.task;
fn canceled() -> bool { return false; }
fn poll() -> bool { return task.canceled(); }
fn nested() -> bool { return poll(); }
fn pauses() -> bool { task.yield(); return poll(); }
fn both() -> bool { let value = poll(); task.yield(); return value; }

pub fn probes() {
    scope s {
        let a = spawn canceled() in s;
        let b = spawn poll() in s;
        let c = spawn nested() in s;
        let d = spawn pauses() in s;
        let e = spawn both() in s;
        _ = a.join();
        _ = b.join();
        _ = c.join();
        _ = d.join();
        _ = e.join();
    }
}
"#,
    );
    let out = ingot(&["cost", "--json", "--fn", "demo.probes"], &dir);
    assert!(out.status.success(), "{out:?}");
    let rows: Vec<_> = stdout(&out)
        .lines()
        .map(|s| json::parse(s).unwrap())
        .filter(|r| r.get("kind").and_then(Json::as_str) == Some("task_spawn"))
        .collect();
    let expected = [
        ("pool-eligible", "compute", false),
        ("pool-eligible", "polling", true),
        ("pool-eligible", "polling", true),
        ("cooperative", "yield_or_park", true),
        ("cooperative", "yield_or_park", true),
    ];
    let plain = ingot(&["cost", "--fn", "demo.probes"], &dir);
    assert!(plain.status.success(), "{plain:?}");
    let human = stdout(&plain);
    let lines: Vec<_> = human
        .lines()
        .filter(|line| line.contains("task_spawn"))
        .collect();
    assert_eq!(rows.len(), expected.len(), "{rows:?}");
    assert_eq!(lines.len(), expected.len(), "{human}");
    for ((item, line), (route, reason, polls)) in rows.iter().zip(lines).zip(expected) {
        assert_eq!(item.get("fn").and_then(Json::as_str), Some("demo.probes"));
        assert_eq!(
            item.get("route").and_then(Json::as_str),
            Some(route),
            "{item:?}"
        );
        assert_eq!(
            item.get("reason").and_then(Json::as_str),
            Some(reason),
            "{item:?}"
        );
        assert_eq!(
            item.get("polls_cancellation").and_then(Json::as_bool),
            Some(polls),
            "{item:?}"
        );
        assert!(
            line.contains(&format!("route={route}"))
                && line.contains(&format!("reason={reason}"))
                && line.contains(&format!("polls_cancellation={polls}")),
            "{line}"
        );
    }
    let filtered = ingot(&["cost", "--json", "--fn", "demo.poll"], &dir);
    assert!(filtered.status.success() && !stdout(&filtered).contains("task_spawn"));
    fs::remove_dir_all(dir).unwrap();
}

fn build_native(source: &Path, exe: &Path, fast: bool) {
    let mut build = Command::new(env!("CARGO_BIN_EXE_ingot"));
    build.arg("build");
    if fast {
        build.arg("--fast");
    }
    let built = build.arg(source).arg("-o").arg(exe).output().unwrap();
    assert!(built.status.success(), "{built:?}");
}

#[test]
fn simd_traps_report_the_first_failing_lane_in_check_order() {
    let dir = scratch("simd-traps");
    let simd = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd");
    for (case, message) in [
        (
            "gather_out_of_bounds",
            "T14: vector access at 4294967296 out of bounds for length 4",
        ),
        (
            "scatter_out_of_bounds",
            "T14: vector access at -3 out of bounds for length 4",
        ),
        ("scatter_duplicate", "T15: scatter index 3 occurs twice"),
    ] {
        let source = simd.join(format!("{case}.ingot"));
        for fast in [true, false] {
            let exe = dir.join(format!("{case}-{fast}"));
            build_native(&source, &exe, fast);
            let run = Command::new(exe).output().unwrap();
            assert_eq!(run.status.code(), Some(101), "{run:?}");
            assert!(
                stderr(&run).ends_with(&format!(": trap {message}\n")),
                "{run:?}"
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

fn pipe_through(exe: &Path, bytes: &[u8]) -> Output {
    use std::io::Write;
    use std::process::Stdio;

    let mut child = Command::new(exe)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    // Use a regular file for large inputs to clients that can write before EOF.
    child.stdin.take().unwrap().write_all(bytes).unwrap();
    child.wait_with_output().unwrap()
}

#[test]
fn jsonfmt_writes_one_document_or_a_diagnostic() {
    fn expect(run: Output, code: i32, out: &str, err: &str) {
        assert_eq!(run.status.code(), Some(code), "{run:?}");
        assert_eq!(run.stdout, out.as_bytes());
        assert_eq!(run.stderr, err.as_bytes());
    }

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/jsonfmt");
    let dir = scratch("jsonfmt");
    let exe = dir.join("jsonfmt");
    for fast in [true, false] {
        build_native(&source, &exe, fast);

        let check = |args: &[&str], code: i32, out: &str, err: &str| {
            let run = Command::new(&exe).args(args).output().unwrap();
            expect(run, code, out, err);
        };
        let piped = |bytes: &[u8]| pipe_through(&exe, bytes);
        expect(
            piped(br#"{ "value": 1.2500, "enabled": true }"#),
            0,
            "{\"value\":1.25,\"enabled\":true}\n",
            "",
        );
        check(
            &[r#" { "x": [1.2500, -0e1, true], "x": "\u96ea\n{}" } "#],
            0,
            "{\"x\":[1.25,-0.0,true],\"x\":\"雪\\n{}\"}\n",
            "",
        );
        check(&["null"], 0, "null\n", "");
        check(
            &[r#"{"雪": [0,1e]}"#],
            1,
            "",
            "jsonfmt: syntax error at byte 13\n",
        );
        check(
            &["[1, -1e999]"],
            2,
            "",
            "jsonfmt: numeric overflow at byte 4\n",
        );
        check(&["0", "1"], 4, "", "usage: jsonfmt [<json> | -]\n");
        check(&["-1"], 0, "-1\n", "");

        expect(piped(b""), 1, "", "jsonfmt: syntax error at byte 0\n");
        expect(piped(b"{}\0"), 1, "", "jsonfmt: syntax error at byte 2\n");
        expect(
            piped(b"[1, -1e999]"),
            2,
            "",
            "jsonfmt: numeric overflow at byte 4\n",
        );
        // More than a pipeful, with a second document after a long gap.
        // No bytes from the first document may reach stdout.
        let mut input = b"null\n".to_vec();
        input.resize(1 << 20, b' ');
        expect(piped(&input), 0, "null\n", "");
        input.push(b'0');
        expect(
            piped(&input),
            1,
            "",
            "jsonfmt: syntax error at byte 1048576\n",
        );

        // A regular file places the first byte of 雪 immediately before the
        // 1 MiB boundary. Decode UTF-8 only after joining the read prefixes.
        let file = dir.join("input.json");
        let padded = format!("{}\"雪\\u2603\"", " ".repeat((1 << 20) - 2));
        fs::write(&file, padded).unwrap();
        let redirected =
            |stdin: fs::File| Command::new(&exe).arg("-").stdin(stdin).output().unwrap();
        expect(
            redirected(fs::File::open(&file).unwrap()),
            0,
            "\"雪☃\"\n",
            "",
        );
        // A write-only descriptor yields a read error, distinct from EOF.
        expect(
            redirected(fs::File::create(dir.join("write-only")).unwrap()),
            6,
            "",
            "jsonfmt: failed to read stdin\n",
        );

        // A downstream reader has exited. The program should see a write
        // error, report it on the other stream and take its cleanup path.
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let failed = Command::new(&exe)
            .arg("42")
            .stdout(writer)
            .output()
            .unwrap();
        expect(failed, 5, "", "jsonfmt: failed to write stdout\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn linefreq_streams_exact_bytes_with_a_fixed_allocation_budget() {
    fn expect(run: Output, code: i32, bytes: &[u8]) {
        assert_eq!(run.status.code(), Some(code), "{run:?}");
        assert!(run.stderr.is_empty(), "{run:?}");
        assert_eq!(run.stdout, bytes);
    }

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/linefreq_stream");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("linefreq-stream");
    let exe = dir.join("stream");
    let file = dir.join("input");
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect(pipe_through(&exe, b""), 0, b"");
        expect(pipe_through(&exe, b"\n\n"), 0, b"2\t\n");
        expect(
            pipe_through(&exe, b"a\r\na\n\xff\0\n\na\r\n\xff\0"),
            0,
            b"2\ta\r\n1\ta\n2\t\xff\0\n1\t\n",
        );

        // The 128 KiB allocator cannot hold the input or a fresh scratch
        // allocation for every occurrence of this multi-read line.
        let line = "x".repeat(2 * 8192 + 1);
        let stream = format!("{line}\n").repeat(128);
        expect(
            pipe_through(&exe, stream.as_bytes()),
            0,
            format!("128\t{line}\n").as_bytes(),
        );

        // A regular file puts an LF at the end of the first read, and
        // another at the start of the third read. The last line has no LF.
        let a = "a".repeat(8191);
        let b = "b".repeat(8192);
        let read = |input: fs::File| Command::new(&exe).stdin(input).output().unwrap();
        fs::write(&file, format!("{a}\n{b}\n\n{a}")).unwrap();
        expect(
            read(fs::File::open(&file).unwrap()),
            0,
            format!("2\t{a}\n1\t{b}\n1\t\n").as_bytes(),
        );

        // Neither a read error nor a failed allocation returns partial counts.
        expect(read(fs::File::create(&file).unwrap()), 11, b"");
        fs::write(&file, format!("ok\n{}", "z".repeat(1 << 18))).unwrap();
        expect(read(fs::File::open(&file).unwrap()), 12, b"");
    }
    fs::remove_dir_all(dir).unwrap();
}

fn expect_filter(run: Output, code: i32, out: &[u8], err: &str) {
    assert_eq!(run.status.code(), Some(code), "{run:?}");
    assert_eq!(run.stderr, err.as_bytes());
    assert_eq!(run.stdout, out);
}

#[test]
fn fs_reads_byte_paths_and_shares_position_with_a_borrowed_reader() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/fs_read");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("fs-read");
    let exe = dir.join("fs-read");
    let name = "café input";
    let bytes: Vec<u8> = (0..=255).cycle().take(8193).collect();
    fs::write(dir.join(name), &bytes).unwrap();
    fs::write(dir.join("empty"), []).unwrap();
    #[cfg(unix)]
    std::os::unix::fs::symlink(name, dir.join("link")).unwrap();
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |path: &Path| {
            Command::new(&exe)
                .current_dir(&dir)
                .arg(path)
                .output()
                .unwrap()
        };
        expect_filter(run(Path::new(name)), 0, &bytes, "");
        expect_filter(run(&dir.join(name)), 0, &bytes, "");
        #[cfg(unix)]
        expect_filter(run(Path::new("link")), 0, &bytes, "");
        expect_filter(run(Path::new("empty")), 0, b"", "");
        expect_filter(run(Path::new("")), 1, b"", "");
        expect_filter(run(Path::new(&"x".repeat(1024))), 2, b"", "");
        expect_filter(run(Path::new("missing")), 3, b"", "");
        assert!(!dir.join("missing").exists());
        expect_filter(run(Path::new("empty/child")), 3, b"", "");
        expect_filter(run(Path::new(".")), 6, b"", "");
        let closed = Command::new(&exe)
            .current_dir(&dir)
            .args([name, "close-stdin"])
            .output()
            .unwrap();
        expect_filter(closed, 0, &bytes, "");
        assert_eq!(fs::read(dir.join(name)).unwrap(), bytes);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn line_reader_preserves_binary_lines_from_files_and_stdin() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/line_reader");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("line-reader");
    let exe = dir.join("lines");
    let file = dir.join("input");
    let mut input = Vec::new();
    // Place delimiters immediately before, on and after refill boundaries.
    for offset in [8190, 8191, 8192, 16384, 65537] {
        input.resize(offset, b'x');
        input.push(b'\n');
    }
    input.extend(b"\r\n\n\xff\0\t\n");
    input.extend([b'y'; 32768]);
    let mut expected = Vec::new();
    for part in input.split_inclusive(|&b| b == b'\n') {
        let bytes = part.strip_suffix(b"\n").unwrap_or(part);
        expected.extend(format!("{}:", bytes.len()).as_bytes());
        expected.extend(bytes);
        expected.push(b'\n');
    }
    fs::write(&file, &input).unwrap();

    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(pipe_through(&exe, b"\n\n"), 0, b"0:\n0:\n", "");
        output_before_eof(&exe, &[], b"a\n\r\n", b"1:a\n1:\r\n");
        let from_file = Command::new(&exe).arg(&file).output().unwrap();
        expect_filter(from_file, 0, &expected, "");
        let redirected = Command::new(&exe)
            .stdin(fs::File::open(&file).unwrap())
            .output()
            .unwrap();
        expect_filter(redirected, 0, &expected, "");
        let unreadable = Command::new(&exe).arg(&dir).output().unwrap();
        expect_filter(unreadable, 6, b"", "");
    }
    fs::remove_dir_all(dir).unwrap();
}

fn hexview_reference(input: &[u8], width: usize, start: u64) -> Vec<u8> {
    use std::fmt::Write;

    let mut text = String::new();
    for (i, row) in input.chunks(width).enumerate() {
        let offset = start + (i * width) as u64;
        write!(text, "{offset:08x}  ").unwrap();
        for b in row {
            write!(text, "{b:02x}").unwrap();
        }
        text.extend(std::iter::repeat_n(' ', 2 * (width - row.len())));
        text.push_str("  |");
        for &b in row {
            text.push(if b.is_ascii_graphic() || b == b' ' {
                char::from(b)
            } else {
                '.'
            });
        }
        text.push_str("|\n");
    }
    text.into_bytes()
}

#[test]
fn hexview_matches_byte_rows_across_input_boundaries_in_both_pipelines() {
    let reference = |bytes: &[u8], width| hexview_reference(bytes, width, 0xffff_fff0);
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/hexview_stream");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("hexview");
    let exe = dir.join("stream");
    let input = dir.join("bytes");
    let bytes: Vec<u8> = (0..=255).cycle().take(1029).collect();
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |width: usize, data: &[u8], capacity: Option<usize>| {
            fs::write(&input, data).unwrap();
            let mut cmd = Command::new(&exe);
            cmd.arg(width.to_string());
            if let Some(capacity) = capacity {
                cmd.arg(capacity.to_string());
            }
            let output = cmd.stdin(fs::File::open(&input).unwrap()).output().unwrap();
            expect_filter(output, 0, &reference(data, width), "");
        };
        run(16, &[], None);
        run(16, &[], Some(64));
        for tail in 0..16 {
            run(16, &bytes[..32 + tail], None);
        }
        for width in [1, 3, 8, 16, 30, 31, 32, 65, 257] {
            run(width, &bytes, None);
        }
        // The output buffer can split a field, a line or a multi-row feed.
        for capacity in [0, 1, 7, 31, 63, 64, 65, 257] {
            run(16, &bytes, Some(capacity));
        }
        run(257, &bytes, Some(17));
        output_before_eof(&exe, &["16"], &bytes[..32], &reference(&bytes[..32], 16));
        // The first complete line is exactly 63 bytes. Filling the buffer
        // delivers it without waiting for another write or a final flush.
        output_before_eof(
            &exe,
            &["16", "63"],
            &bytes[..16],
            &reference(&bytes[..16], 16),
        );

        // Small buffers fail during rendering (7). When the entire row fits
        // in the buffer, only finishing the writer reports the error (8).
        for (n, capacity, code) in [
            (15, None, 7),
            (16, None, 7),
            (16, Some("8"), 7),
            (16, Some("128"), 8),
        ] {
            fs::write(&input, &bytes[..n]).unwrap();
            let (reader, writer) = std::io::pipe().unwrap();
            drop(reader);
            let output = Command::new(&exe)
                .arg("16")
                .args(capacity)
                .stdin(fs::File::open(&input).unwrap())
                .stdout(writer)
                .output()
                .unwrap();
            expect_filter(output, code, b"", "");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn hexview_cli_streams_identical_rows_and_reports_failures_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/hexview");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("hexview-cli");
    let exe = dir.join("hexview");
    let file = dir.join("input bytes");
    let bytes: Vec<u8> = (0..=255).cycle().take(65549).collect();
    fs::write(&file, &bytes).unwrap();
    fs::write(dir.join("-w"), b"|\0~\xff").unwrap();
    let run = |args: &[&str], data: &[u8]| {
        let stdin = dir.join("stdin");
        fs::write(&stdin, data).unwrap();
        Command::new(&exe)
            .current_dir(&dir)
            .args(args)
            .stdin(fs::File::open(stdin).unwrap())
            .output()
            .unwrap()
    };
    let rows = hexview_reference(&bytes, 17, 0);
    let wide = hexview_reference(&bytes, 256, 0);
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(
            pipe_through(&exe, &bytes[..33]),
            0,
            &hexview_reference(&bytes[..33], 16, 0),
            "",
        );
        expect_filter(
            run(&["-w", "01", "--", "-w"], b"ignored"),
            0,
            &hexview_reference(b"|\0~\xff", 1, 0),
            "",
        );
        for mode in ["--direct", "--buffered", "--specialized"] {
            // Width 17 crosses both 32 KiB read boundaries. A final
            // short row must be emitted exactly once on either input path.
            expect_filter(
                run(&[mode, "-w", "17", "input bytes"], b"ignored"),
                0,
                &rows,
                "",
            );
            expect_filter(run(&["-w", "256", mode, "-"], &bytes), 0, &wide, "");
            output_before_eof(
                &exe,
                &[mode],
                &bytes[..32],
                &hexview_reference(&bytes[..32], 16, 0),
            );
            check_filter_stream_errors("hexview", &exe, &[mode], &dir, &file);
            // A short row reaches the destination only at EOF.
            check_filter_broken_pipe("hexview", &exe, &[mode], &dir.join("-w"));
        }
        for args in [
            &["--unknown"][..],
            &["--direct", "--buffered"],
            &["-w"],
            &["-w", "0"],
            &["-w", "257"],
            &["-w", "99999999999999999999999"],
            &["-w", "+1"],
            &["-w", "1", "-w", "2"],
            &["-", "--direct"],
            &["input bytes", "-"],
        ] {
            expect_filter(
                run(args, b""),
                4,
                b"",
                "usage: hexview [--direct|--buffered|--specialized] [-w N] [--] [FILE|-]\n",
            );
        }
        expect_filter(
            run(&["missing"], b""),
            6,
            b"",
            "hexview: missing: file not found\n",
        );
        expect_filter(run(&["."], b""), 6, b"", "hexview: .: failed to read\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn itee_duplicates_binary_input_and_isolates_failed_destinations() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/itee");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("itee-cli");
    let exe = dir.join("itee");
    let input = dir.join("input");
    let bytes: Vec<u8> = (0..=255).cycle().take(2 * 262144 + 13).collect();
    fs::write(&input, &bytes).unwrap();
    fs::hard_link(&input, dir.join("alias")).unwrap();
    let run = |args: &[&str]| {
        let mut cmd = Command::new(&exe);
        cmd.current_dir(&dir)
            .args(args)
            .stdin(fs::File::open(&input).unwrap());
        cmd
    };
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(run(&[]).output().unwrap(), 0, &bytes, "");
        let streamed = dir.join("live");
        output_before_eof(
            &exe,
            &[streamed.to_str().unwrap()],
            &bytes[..4001],
            &bytes[..4001],
        );
        assert_eq!(fs::read(&streamed).unwrap(), &bytes[..4001]);

        fs::write(dir.join("a b"), vec![0; bytes.len() + 32]).unwrap();
        let out = run(&["a b", "missing/file", "last"]).output().unwrap();
        expect_filter(out, 5, &bytes, "itee: missing/file: file not found\n");
        for name in ["a b", "last"] {
            assert_eq!(fs::read(dir.join(name)).unwrap(), bytes);
        }
        let fresh = if fast { "fresh-fast" } else { "fresh-opt" };
        fs::write(dir.join("last"), b"keep").unwrap();
        let out = run(&["-n", "last", fresh]).output().unwrap();
        expect_filter(out, 5, &bytes, "itee: last: file exists\n");
        assert_eq!(fs::read(dir.join(fresh)).unwrap(), bytes);
        assert_eq!(fs::read(dir.join("last")).unwrap(), b"keep");
        expect_filter(run(&["-a", "last"]).output().unwrap(), 0, &bytes, "");
        assert_eq!(
            fs::read(dir.join("last")).unwrap(),
            [b"keep".as_slice(), &bytes].concat()
        );
        expect_filter(run(&["--", "-a", "-"]).output().unwrap(), 0, &bytes, "");
        for name in ["-a", "-"] {
            assert_eq!(fs::read(dir.join(name)).unwrap(), bytes);
        }
        for args in [&["-x"][..], &["-a", "-n", "never"]] {
            expect_filter(
                run(args).output().unwrap(),
                4,
                b"",
                "usage: itee [-a|-n] [--] [FILE ...]\n",
            );
            assert!(!dir.join("never").exists());
        }

        // Compare open files, even with distinct names or redirected stdout.
        let out = run(&["alias", "copy"]).output().unwrap();
        expect_filter(out, 5, &bytes, "itee: alias: same file as input\n");
        assert_eq!(fs::read(dir.join("copy")).unwrap(), bytes);
        let out = run(&[])
            .stdout(fs::OpenOptions::new().write(true).open(&input).unwrap())
            .output()
            .unwrap();
        expect_filter(out, 5, b"", "itee: stdout: same file as input\n");
        assert_eq!(fs::read(&input).unwrap(), bytes);

        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let out = run(&["survives"]).stdout(writer).output().unwrap();
        expect_filter(out, 5, b"", "itee: stdout: failed to write\n");
        assert_eq!(fs::read(dir.join("survives")).unwrap(), bytes);
        let out = run(&[])
            .stdin(fs::File::create(dir.join("write-only")).unwrap())
            .output()
            .unwrap();
        expect_filter(out, 6, b"", "itee: failed to read stdin\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn isort_orders_bytes_across_files_and_stdin_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/isort");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("isort");
    let exe = dir.join("isort");
    fs::write(dir.join("first file"), b"z\n\n\xff\na").unwrap();
    fs::write(dir.join("-r"), b"\0\nz\n").unwrap();
    fs::write(dir.join("input"), b"a\r\na\n\n").unwrap();
    let mut long = vec![b'x'; 65537];
    long.extend_from_slice(b"\nA");
    fs::write(dir.join("long"), &long).unwrap();
    // Reach the first parallel partition with unsorted binary lines.
    let mut rows: Vec<_> = (0..16_385)
        .map(|i| {
            [
                b"\xff\0".as_slice(),
                format!("{:04}\n", i * 37 % 8192).as_bytes(),
            ]
            .concat()
        })
        .collect();
    fs::write(dir.join("many"), rows.concat()).unwrap();
    rows.sort_unstable();
    rows.dedup();
    let sorted = rows.concat();
    let run = |args: &[&str]| {
        let mut cmd = Command::new(&exe);
        cmd.current_dir(&dir)
            .args(args)
            .stdin(fs::File::open(dir.join("input")).unwrap());
        cmd
    };
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(pipe_through(&exe, b"z\n\nz"), 0, b"\nz\nz\n", "");
        expect_filter(
            run(&["first file", "-", "-r", "-"]).output().unwrap(),
            0,
            b"\n\n\0\na\na\na\r\nz\nz\n\xff\n",
            "",
        );
        for opts in [&["-ru"][..], &["-u", "-r"], &["-urr", "-u"]] {
            let out = run(opts).args(["first file", "-", "-r"]).output().unwrap();
            expect_filter(out, 0, b"\xff\nz\na\r\na\n\0\n\n", "");
        }
        expect_filter(run(&["--", "-r"]).output().unwrap(), 0, b"\0\nz\n", "");
        let expected = [b"A\n".as_slice(), &long[..long.len() - 1]].concat();
        expect_filter(run(&["long"]).output().unwrap(), 0, &expected, "");
        for mode in ["heap", "intro", "parallel"] {
            let mut cmd = run(&["--mode", mode, "-u", "--timing"]);
            if mode == "parallel" {
                cmd.args(["--workers", "4"]);
            }
            let out = cmd.arg("many").output().unwrap();
            assert!(out.status.success(), "{out:?}");
            assert_eq!(out.stdout, sorted);
            let stderr = String::from_utf8(out.stderr).unwrap();
            let ns = stderr
                .strip_prefix("sort_ns=")
                .unwrap()
                .strip_suffix('\n')
                .unwrap();
            assert!(
                !ns.is_empty() && ns.bytes().all(|b| b.is_ascii_digit()),
                "{stderr}"
            );
        }
        for flags in [
            &["-rx", "missing"][..],
            &["--mode"],
            &["--mode", "unknown"],
            &["--mode", "heap", "--mode", "intro"],
            &["--mode", "parallel", "--workers"],
            &["--mode", "parallel", "--workers", "2", "--workers", "3"],
            &["--timing", "--timing"],
        ] {
            expect_filter(
                run(flags).output().unwrap(),
                4,
                b"",
                "usage: isort [-ru] [--mode heap|intro|parallel] [--workers N] [--timing] [--] [FILE ...]\n",
            );
        }
        expect_filter(
            run(&["--timing", "first file", "missing", "."])
                .output()
                .unwrap(),
            6,
            b"",
            "isort: missing: file not found\n",
        );
        expect_filter(
            run(&["first file", "."]).output().unwrap(),
            6,
            b"",
            "isort: .: failed to read\n",
        );

        // Small output fails on finish. A large line fails during emission.
        for path in ["first file", "long"] {
            let (reader, writer) = std::io::pipe().unwrap();
            drop(reader);
            let out = run(&["--timing", path]).stdout(writer).output().unwrap();
            expect_filter(out, 5, b"", "isort: failed to write stdout\n");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn ijoin_matches_bytes_and_reports_both_streams_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/ijoin");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("ijoin");
    let exe = dir.join("ijoin");
    let lookup = b"a\t1\n\t\0\xff\na\t2";
    let input = b"a\tL\nb\tX\n\t\r\na\tR\t!";
    let inner = b"a\tL\t1\na\tL\t2\n\t\r\t\0\xff\na\tR\t!\t1\na\tR\t!\t2\n";
    let left = b"a\tL\t1\na\tL\t2\nb\tX\t\n\t\r\t\0\xff\na\tR\t!\t1\na\tR\t!\t2\n";
    fs::write(dir.join("look up"), lookup).unwrap();
    fs::write(dir.join("-lookup"), lookup).unwrap();
    fs::write(dir.join("-in"), input).unwrap();
    fs::write(dir.join("bad"), b"a\tok\nno tab").unwrap();
    fs::write(
        dir.join("long"),
        [b"a\t".as_slice(), &vec![b'x'; 65537]].concat(),
    )
    .unwrap();
    fs::write(dir.join("miss"), b"z\ttest\n").unwrap();
    fs::hard_link(dir.join("miss"), dir.join("alias")).unwrap();
    let run = |args: &[&str]| {
        let mut cmd = Command::new(&exe);
        cmd.current_dir(&dir)
            .args(args)
            .stdin(fs::File::open(dir.join("-in")).unwrap());
        cmd
    };
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        for args in [&["look up"][..], &["look up", "-"], &["look up", "-in"]] {
            expect_filter(run(args).output().unwrap(), 0, inner, "");
        }
        expect_filter(
            run(&["--left", "--", "-lookup", "-in"]).output().unwrap(),
            0,
            left,
            "",
        );
        let out = run(&["-", "-in"])
            .stdin(fs::File::open(dir.join("look up")).unwrap())
            .output()
            .unwrap();
        expect_filter(out, 0, inner, "");
        for args in [&[][..], &["-"], &["-", "-"], &["--bad"], &["a", "b", "c"]] {
            expect_filter(
                run(args).output().unwrap(),
                4,
                b"",
                "usage: ijoin [--left] [--] LOOKUP [INPUT|-]\n",
            );
        }
        // A failed lookup must take precedence over opening the input.
        expect_filter(
            run(&["bad", "absent"]).output().unwrap(),
            2,
            b"",
            "ijoin: lookup bad: missing tab at line 2\n",
        );
        let out = run(&["look up"])
            .stdin(fs::File::open(dir.join("bad")).unwrap())
            .output()
            .unwrap();
        expect_filter(
            out,
            2,
            b"a\tok\t1\na\tok\t2\n",
            "ijoin: input (standard input): missing tab at line 2\n",
        );
        expect_filter(
            run(&["absent"]).output().unwrap(),
            6,
            b"",
            "ijoin: lookup absent: file not found\n",
        );
        expect_filter(
            run(&["look up", "absent"]).output().unwrap(),
            6,
            b"",
            "ijoin: input absent: file not found\n",
        );
        // Use an unmatched row so even a missing guard cannot grow the file.
        let alias = fs::OpenOptions::new()
            .append(true)
            .open(dir.join("alias"))
            .unwrap();
        let out = run(&["look up", "miss"]).stdout(alias).output().unwrap();
        expect_filter(out, 5, b"", "ijoin: input and stdout are the same file\n");
        expect_filter(run(&["look up", "miss"]).output().unwrap(), 0, b"", "");
        // Fail on final flush, during a record and after a malformed row.
        for (path, code, first) in [
            ("-in", 5, ""),
            ("long", 5, ""),
            ("bad", 2, "ijoin: input bad: missing tab at line 2\n"),
        ] {
            let (reader, writer) = std::io::pipe().unwrap();
            drop(reader);
            let out = run(&["look up", path]).stdout(writer).output().unwrap();
            expect_filter(
                out,
                code,
                b"",
                &format!("{first}ijoin: failed to write stdout\n"),
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

// These children should stop on their own, even if a worker is sleeping
// or blocked sending. Drain any large output separately before calling.
fn finish_workers(mut child: std::process::Child) -> Output {
    use std::time::{Duration, Instant};

    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        if start.elapsed() > Duration::from_secs(10) {
            let _ = child.kill();
            panic!("workers failed to exit: {:?}", child.wait_with_output());
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    child.wait_with_output().unwrap()
}

#[test]
fn ifollow_streams_appends_and_releases_workers_in_both_pipelines() {
    use std::io::{BufRead, BufReader, Read, Write};
    use std::process::Stdio;
    use std::sync::mpsc;
    use std::time::Duration;

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/ifollow");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("ifollow");
    let exe = dir.join("ifollow");
    let run = |args: &[&str]| {
        let mut cmd = Command::new(&exe);
        cmd.current_dir(&dir)
            .args(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        cmd
    };
    fs::write(dir.join("empty"), b"").unwrap();
    fs::hard_link(dir.join("empty"), dir.join("alias")).unwrap();
    fs::write(dir.join("busy"), b"x\n".repeat(100_000)).unwrap();
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        fs::write(dir.join("a log"), b"first\npar").unwrap();
        fs::write(dir.join("-b"), b"other\n").unwrap();
        let mut child = run(&["--poll-ms", "5", "--idle-ms", "400", "--", "a log", "-b"])
            .spawn()
            .unwrap();
        let mut stdout = BufReader::new(child.stdout.take().unwrap());
        let (tx, rx) = mpsc::channel();
        // Wait for both workers to publish a line before appending. No
        // ordering is assumed between sources, even in the initial read.
        std::thread::scope(|s| {
            let reader = s.spawn(move || {
                let mut initial = [Vec::new(), Vec::new()];
                for line in &mut initial {
                    stdout.read_until(b'\n', line).unwrap();
                }
                tx.send(initial).unwrap();
                let mut rest = Vec::new();
                stdout.read_to_end(&mut rest).unwrap();
                rest
            });
            let Ok(mut initial) = rx.recv_timeout(Duration::from_secs(10)) else {
                let _ = child.kill();
                let _ = child.wait();
                panic!("no startup records");
            };
            let mut file = fs::OpenOptions::new()
                .append(true)
                .open(dir.join("a log"))
                .unwrap();
            file.write_all(b"tial\r\n\n\0\xff\n").unwrap();
            let long = vec![b'x'; 65537];
            file.write_all(&long).unwrap();
            file.write_all(b"\ntail").unwrap();
            let mut second = fs::OpenOptions::new()
                .append(true)
                .open(dir.join("-b"))
                .unwrap();
            second.write_all(b"late\n").unwrap();
            expect_filter(finish_workers(child), 0, b"", "");
            initial.sort();
            assert_eq!(
                initial,
                [b"-b\tother\n".to_vec(), b"a log\tfirst\n".to_vec()]
            );
            let rest = reader.join().unwrap();
            let mut a = Vec::new();
            let mut b = Vec::new();
            for row in rest.split_inclusive(|&byte| byte == b'\n') {
                if let Some(value) = row.strip_prefix(b"a log\t") {
                    a.extend_from_slice(value);
                } else {
                    b.extend_from_slice(row.strip_prefix(b"-b\t").unwrap());
                }
            }
            assert_eq!(
                a,
                [b"partial\r\n\n\0\xff\n".as_slice(), &long, b"\ntail\n"].concat()
            );
            assert_eq!(b, b"late\n");
        });

        let usage = "usage: ifollow [--poll-ms N] [--idle-ms N] [--] FILE...\n";
        for args in [
            &[][..],
            &["--bad"],
            &["--idle-ms", "0", "empty"],
            &["--poll-ms", "-1", "empty"],
            &["--idle-ms", "9223372036855", "empty"],
            &["bad\tpath"],
            &["bad\npath"],
        ] {
            expect_filter(finish_workers(run(args).spawn().unwrap()), 4, b"", usage);
        }
        // An open failure in one task must prevent every other task from
        // publishing data. With no idle timeout, only cancellation can exit.
        for (name, reason) in [("absent", "file not found"), (".", "not a regular file")] {
            expect_filter(
                finish_workers(run(&["busy", name]).spawn().unwrap()),
                6,
                b"",
                &format!("ifollow: {name}: {reason}\n"),
            );
        }
        let alias = fs::OpenOptions::new()
            .append(true)
            .open(dir.join("alias"))
            .unwrap();
        let out = run(&["--idle-ms", "10", "empty"])
            .stdout(alias)
            .spawn()
            .unwrap();
        expect_filter(
            finish_workers(out),
            5,
            b"",
            "ifollow: empty: input and stdout are the same file\n",
        );

        // A real idle deadline should interrupt much longer poll timers.
        let idle = run(&["--poll-ms", "60000", "--idle-ms", "20", "empty"])
            .spawn()
            .unwrap();
        expect_filter(finish_workers(idle), 0, b"", "");
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let pipe = run(&["empty", "busy"]).stdout(writer).spawn().unwrap();
        expect_filter(
            finish_workers(pipe),
            5,
            b"",
            "ifollow: failed to write stdout\n",
        );
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn jsonlcheck_orders_file_reports_and_handles_output_failures_in_both_pipelines() {
    use std::process::Stdio;

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/jsonlcheck");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("jsonlcheck");
    let exe = dir.join("jsonlcheck");
    let run = |args: &[&str]| {
        let mut cmd = Command::new(&exe);
        cmd.current_dir(&dir)
            .args(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        cmd
    };
    fs::write(dir.join("first"), b"{\"ok\":true}\r\n".repeat(4097)).unwrap();
    fs::write(dir.join("empty"), b"").unwrap();
    fs::write(dir.join("-"), b"42").unwrap();
    fs::write(dir.join("-b"), b"true\n\"\xff\"\n\n{}").unwrap();
    fs::write(dir.join("a log"), b" 1e500\nnull\n[1,]\n").unwrap();
    fs::hard_link(dir.join("-"), dir.join("alias")).unwrap();
    std::os::unix::fs::symlink("first", dir.join("link")).unwrap();
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let check = |args: &[&str]| finish_workers(run(args).spawn().unwrap());
        expect_filter(check(&["-", "empty"]), 0, b"-\t1\t0\nempty\t0\t0\n", "");
        for jobs in ["1", "2", "4", "9223372036854775807"] {
            expect_filter(
                check(&["--jobs", jobs, "first", "-b", "empty", "a log", "-b"]),
                2,
                b"first\t4097\t0\n-b\t4\t2\nempty\t0\t0\na log\t3\t2\n-b\t4\t2\n",
                concat!(
                    "jsonlcheck: -b: line 2, byte 1: syntax error\n",
                    "jsonlcheck: a log: line 1, byte 1: number out of range\n",
                    "jsonlcheck: -b: line 2, byte 1: syntax error\n",
                ),
            );
        }
        expect_filter(
            check(&["--", "-b", "absent", ".", "link", "-", "a log"]),
            6,
            b"-b\t4\t2\n-\t1\t0\na log\t3\t2\n",
            concat!(
                "jsonlcheck: -b: line 2, byte 1: syntax error\n",
                "jsonlcheck: absent: file not found\n",
                "jsonlcheck: .: not a regular file\n",
                "jsonlcheck: link: not a regular file\n",
                "jsonlcheck: a log: line 1, byte 1: number out of range\n",
            ),
        );
        for args in [
            &[][..],
            &["--jobs", "0", "-"],
            &["--jobs", "9223372036854775808", "-"],
            &["tab\tname"],
        ] {
            expect_filter(
                check(args),
                4,
                b"",
                "usage: jsonlcheck [--jobs N] [--] FILE...\n",
            );
        }

        // Redirecting to a regular file introduces an identity check before
        // the first batch. Preserve the order of all diagnostics either way.
        let mixed = ["absent", "a log", ".", "link", "-", "-b", "absent"];
        let piped = check(&mixed);
        assert_eq!(piped.status.code(), Some(6), "{piped:?}");
        let output = dir.join("summaries");
        let regular = run(&mixed)
            .stdout(fs::File::create(&output).unwrap())
            .spawn()
            .unwrap();
        let regular = finish_workers(regular);
        assert_eq!(regular.status.code(), Some(6), "{regular:?}");
        assert_eq!(regular.stderr, piped.stderr);
        assert_eq!(fs::read(output).unwrap(), piped.stdout);

        // The first batch must not write into a later input through a hard link.
        let alias = fs::OpenOptions::new()
            .append(true)
            .open(dir.join("alias"))
            .unwrap();
        let out = run(&["--jobs", "1", "first", "-"])
            .stdout(alias)
            .spawn()
            .unwrap();
        expect_filter(
            finish_workers(out),
            5,
            b"",
            "jsonlcheck: -: input and stdout are the same file\n",
        );
        assert_eq!(fs::read(dir.join("-")).unwrap(), b"42");
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let pipe = run(&["empty", "first"]).stdout(writer).spawn().unwrap();
        expect_filter(
            finish_workers(pipe),
            5,
            b"",
            "jsonlcheck: failed to write stdout\n",
        );
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn igrep_cli_matches_literal_bytes_in_files_and_stdin_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/igrep");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("igrep");
    let exe = dir.join("igrep");
    fs::write(dir.join("first file"), b"no\nabaaba\n\nababa\r\n").unwrap();
    fs::write(dir.join("-n"), b"ab\na\n").unwrap();
    fs::write(dir.join("last"), b"\xff\0aba").unwrap();
    // The first match straddles a refill. The last line exceeds four full buffers.
    let mut long = vec![b'x'; 8191];
    long.extend_from_slice(b"aba\n");
    long.extend_from_slice(&[b'a'; 32768]);
    long.extend_from_slice(b"ba");
    fs::write(dir.join("long"), &long).unwrap();
    long.push(b'\n');

    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |args: &[&str], input: &[u8]| {
            fs::write(dir.join("stdin"), input).unwrap();
            Command::new(&exe)
                .current_dir(&dir)
                .args(args)
                .stdin(fs::File::open(dir.join("stdin")).unwrap())
                .output()
                .unwrap()
        };
        expect_filter(run(&[""], b""), 1, b"", "");
        expect_filter(
            run(&["-n", ""], b"\n\r\ntail"),
            0,
            b"1:\n2:\r\n3:tail\n",
            "",
        );
        expect_filter(run(&["a.b"], b"aab\na.b\nA.B\n"), 0, b"a.b\n", "");
        expect_filter(run(&["--", "-n"], b"x-n\n"), 0, b"x-n\n", "");
        expect_filter(run(&["aba", "-n"], b"aba\n"), 1, b"", "");
        expect_filter(run(&["-c", "absent", "-"], b"ab\n"), 1, b"0\n", "");
        expect_filter(run(&["aba", "long"], b""), 0, &long, "");
        output_before_eof(&exe, &["-n", "aba"], b"no\nababa\n", b"2:ababa\n");
        expect_filter(
            run(&["-n", "aba", "first file", "-", "last"], b"aba\n"),
            0,
            b"first file:2:abaaba\nfirst file:4:ababa\r\n(standard input):1:aba\nlast:1:\xff\0aba\n",
            "",
        );
        expect_filter(
            run(&["-c", "-n", "aba", "first file", "-n", "last"], b""),
            0,
            b"first file:2\n-n:0\nlast:1\n",
            "",
        );

        // A bad input must leave a failing status even if later sources match.
        expect_filter(
            run(&["-c", "aba", "missing", "first file", ".", "last"], b""),
            2,
            b"first file:2\nlast:1\n",
            "igrep: missing: file not found\nigrep: .: failed to read\n",
        );
        let bad_stdin = Command::new(&exe)
            .arg("x")
            .stdin(fs::File::create(dir.join("write-only")).unwrap())
            .output()
            .unwrap();
        expect_filter(
            bad_stdin,
            2,
            b"",
            "igrep: (standard input): failed to read\n",
        );
        for args in [&[][..], &["-n"], &["-r"], &["--"], &["-x", "abc"]] {
            expect_filter(
                run(args, b"abc\n"),
                2,
                b"",
                "usage: igrep [-n] [-c] [-r] [--] PATTERN [FILE ...]\n",
            );
        }
        // Stop on stdout failure before trying to open the missing operand.
        for flags in [&[][..], &["-c"]] {
            let (reader, writer) = std::io::pipe().unwrap();
            drop(reader);
            let broken = Command::new(&exe)
                .current_dir(&dir)
                .args(flags)
                .args(["aba", "last", "missing"])
                .stdout(writer)
                .output()
                .unwrap();
            expect_filter(broken, 2, b"", "igrep: failed to write stdout\n");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[cfg(unix)]
#[test]
fn igrep_recursive_search_orders_entries_per_directory_and_skips_links() {
    use std::os::unix::fs::symlink;

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/igrep");
    let dir = scratch("igrep-recursive");
    let exe = dir.join("igrep");
    let root = dir.join("tree");
    fs::create_dir_all(root.join("a/z")).unwrap();
    fs::create_dir_all(root.join("empty")).unwrap();
    // The directory "a" precedes "a-file", even though '-' sorts before '/'.
    fs::write(root.join("a-file"), b"hit twice hit\n").unwrap();
    fs::write(root.join("a/z/two words"), b"miss\n\0hit\xff\r\n").unwrap();
    fs::write(root.join("a/-file"), b"nothing\n").unwrap();
    fs::write(root.join(".hidden"), b"hit").unwrap();
    fs::write(dir.join("outside"), b"hit outside\n").unwrap();
    symlink("..", root.join("a/cycle")).unwrap();
    symlink("a", root.join("alias")).unwrap();
    symlink("missing", root.join("broken")).unwrap();
    symlink("../outside", root.join("escape")).unwrap();
    symlink("tree", dir.join("link")).unwrap();

    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |args: &[&str]| {
            Command::new(&exe)
                .current_dir(&dir)
                .args(args)
                .stdin(fs::File::open(dir.join("outside")).unwrap())
                .output()
                .unwrap()
        };
        expect_filter(
            run(&["-r", "-n", "hit", "tree/"]),
            0,
            b"tree/.hidden:1:hit\ntree/a/z/two words:2:\0hit\xff\r\ntree/a-file:1:hit twice hit\n",
            "",
        );
        expect_filter(
            run(&["-c", "-r", "hit", "tree", "-", "outside"]),
            0,
            b"tree/.hidden:1\ntree/a/-file:0\ntree/a/z/two words:1\ntree/a-file:1\n(standard input):1\noutside:1\n",
            "",
        );
        expect_filter(run(&["-r", "hit", "tree/empty"]), 1, b"", "");
        expect_filter(
            run(&["-r", "-c", "absent", "tree/a"]),
            1,
            b"tree/a/-file:0\ntree/a/z/two words:0\n",
            "",
        );
        expect_filter(
            run(&["-r", "hit", "outside/"]),
            2,
            b"",
            "igrep: outside/: file not found\n",
        );
        expect_filter(run(&["-r", "hit", "link/"]), 1, b"", "");
        expect_filter(run(&["-r", "hit", "tree/escape"]), 1, b"", "");
        expect_filter(run(&["-r", "hit", "outside"]), 0, b"hit outside\n", "");
        expect_filter(run(&["-r", "hit"]), 0, b"hit outside\n", "");
        expect_filter(run(&["hit", "tree/escape"]), 0, b"hit outside\n", "");
        expect_filter(
            run(&["-r", "hit", "missing", "tree/a"]),
            2,
            b"tree/a/z/two words:\0hit\xff\r\n",
            "igrep: missing: file not found\n",
        );

        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let broken = Command::new(&exe)
            .current_dir(&dir)
            .args(["-r", "hit", "tree", "missing"])
            .stdout(writer)
            .output()
            .unwrap();
        expect_filter(broken, 2, b"", "igrep: failed to write stdout\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[cfg(unix)]
#[test]
fn idu_counts_nested_trees_and_continues_after_errors() {
    use std::os::unix::fs::symlink;

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/idu");
    let checked = ingot(&["check", "--all-targets"], &source);
    assert!(checked.status.success(), "{checked:?}");
    let dir = scratch("idu");
    let exe = dir.join("idu");
    let tree = dir.join("tree");
    fs::create_dir_all(tree.join("a/deep/sub")).unwrap();
    fs::create_dir_all(tree.join("b")).unwrap();
    fs::create_dir_all(tree.join("empty")).unwrap();
    fs::write(tree.join("a/deep/sub/data"), b"abc").unwrap();
    fs::hard_link(tree.join("a/deep/sub/data"), tree.join("a/second")).unwrap();
    fs::write(tree.join("b/zero"), []).unwrap();
    fs::write(tree.join(".hidden"), b"12345").unwrap();
    fs::write(dir.join("-"), b"-").unwrap();
    fs::write(dir.join("--counts"), b"--").unwrap();
    symlink("..", tree.join("a/cycle")).unwrap();
    symlink("a", tree.join("alias")).unwrap();
    symlink("missing", tree.join("broken")).unwrap();
    assert!(
        Command::new("mkfifo")
            .arg(tree.join("fifo"))
            .status()
            .unwrap()
            .success()
    );
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |args: &[&str]| {
            Command::new(&exe)
                .current_dir(&dir)
                .args(args)
                .output()
                .unwrap()
        };
        let default = Command::new(&exe).current_dir(&tree).output().unwrap();
        expect_filter(default, 0, b"11\t.\n", "");
        if cfg!(target_os = "linux") {
            use std::os::unix::ffi::OsStrExt;
            let name = std::ffi::OsStr::from_bytes(b"raw\xff");
            fs::write(dir.join(name), b"abc").unwrap();
            let raw = Command::new(&exe)
                .current_dir(&dir)
                .arg(name)
                .output()
                .unwrap();
            expect_filter(raw, 0, b"3\traw\xff\n", "");
        }
        expect_filter(run(&["--", "-", "--counts"]), 0, b"1\t-\n2\t--counts\n", "");
        expect_filter(
            run(&["tree/b", "--counts"]),
            0,
            b"0\ttree/b\n2\t--counts\n",
            "",
        );
        for jobs in ["1", "4", "16"] {
            expect_filter(
                run(&["--jobs", jobs, "--counts", "tree/", "tree/alias/", "tree/fifo", "tree/.hidden", "tree/a"]),
                0,
                b"11\t4\t6\t4\ttree/\n0\t0\t0\t1\ttree/alias/\n0\t0\t0\t1\ttree/fifo\n5\t1\t0\t0\ttree/.hidden\n6\t2\t3\t1\ttree/a\n",
                "",
            );
            expect_filter(
                run(&["--jobs", jobs, "tree", "missing", "", "tree/a"]),
                1,
                b"11\ttree\n6\ttree/a\n",
                "idu: missing: file not found\nidu: : invalid path\n",
            );
        }
        for args in [
            &["--jobs"][..],
            &["--jobs", "0"],
            &["--jobs", "17"],
            &["--jobs", "4", "--jobs", "1"],
            &["--counts", "--counts"],
            &["-unknown"],
        ] {
            expect_filter(
                run(args),
                2,
                b"",
                "usage: idu [--jobs N] [--counts] [--] [PATH ...]\n",
            );
        }
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let broken = Command::new(&exe)
            .current_dir(&dir)
            .args(["--jobs", "2", "missing", "tree", "later"])
            .stdout(writer)
            .output()
            .unwrap();
        expect_filter(
            broken,
            2,
            b"",
            "idu: missing: file not found\nidu: failed to write stdout\n",
        );
    }
    fs::remove_dir_all(dir).unwrap();
}

// These filters accept stdin with no arguments or a single dash.
fn check_filter_errors(name: &str, exe: &Path, dir: &Path, file: &Path) {
    // Invalid arguments must win even when reading stdin would fail.
    let unreadable = || fs::File::create(dir.join("write-only")).unwrap();
    for args in [&["file"][..], &["-", "-"][..]] {
        let bad = Command::new(exe)
            .args(args)
            .stdin(unreadable())
            .output()
            .unwrap();
        expect_filter(bad, 4, b"", &format!("usage: {name} [-]\n"));
    }
    check_filter_stream_errors(name, exe, &[], dir, file);
}

fn check_filter_stream_errors(name: &str, exe: &Path, args: &[&str], dir: &Path, file: &Path) {
    let unreadable = || fs::File::create(dir.join("write-only")).unwrap();
    let bad = Command::new(exe)
        .args(args)
        .stdin(unreadable())
        .output()
        .unwrap();
    expect_filter(bad, 6, b"", &format!("{name}: failed to read stdin\n"));

    // A failed diagnostic write must preserve the original status.
    let silent = Command::new(exe)
        .args(args)
        .stdin(unreadable())
        .stderr(fs::File::open(file).unwrap())
        .output()
        .unwrap();
    expect_filter(silent, 6, b"", "");

    check_filter_broken_pipe(name, exe, args, file);
}

fn check_filter_broken_pipe(name: &str, exe: &Path, args: &[&str], file: &Path) {
    let (reader, writer) = std::io::pipe().unwrap();
    drop(reader);
    let bad = Command::new(exe)
        .args(args)
        .stdin(fs::File::open(file).unwrap())
        .stdout(writer)
        .output()
        .unwrap();
    expect_filter(bad, 5, b"", &format!("{name}: failed to write stdout\n"));
}

#[test]
fn linefreq_cli_preserves_bytes_and_reports_stream_failures() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/linefreq");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("linefreq");
    let exe = dir.join("linefreq");
    let tiny = dir.join("tiny");
    fs::write(&tiny, b"x\n").unwrap();
    let file = dir.join("lines");
    let long = "z".repeat(65537);
    fs::write(&file, format!("{long}\n{}end\n{long}", "a\n".repeat(12))).unwrap();
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(
            pipe_through(&exe, b"z\n\n\xff\0\t\nz\r\n\nz\n\xff\0\t"),
            0,
            b"2\tz\n2\t\n2\t\xff\0\t\n1\tz\r\n",
            "",
        );
        // Exercise the first matching lane, unaligned loads and the short
        // tail with a final unterminated key in both build modes.
        let keys: Vec<_> = (0..=65).map(|len| "x".repeat(len)).collect();
        let expected: String = keys.iter().map(|k| format!("1\t{k}\n")).collect();
        expect_filter(
            pipe_through(&exe, keys.join("\n").as_bytes()),
            0,
            expected.as_bytes(),
            "",
        );
        let redirected = Command::new(&exe)
            .arg("-")
            .stdin(fs::File::open(&file).unwrap())
            .output()
            .unwrap();
        expect_filter(
            redirected,
            0,
            format!("2\t{long}\n12\ta\n1\tend\n").as_bytes(),
            "",
        );

        // End just before, at and after the 64 KiB flush boundary. The
        // first key is repeated after the long key, so its count must be
        // final even when the buffer fills before the last newline.
        for size in [65535, 65536, 65537] {
            let key = "x".repeat(size - b"2\ta\n1\t\n".len());
            let input = format!("a\n{key}\na");
            let expected = format!("2\ta\n1\t{key}\n");
            expect_filter(
                pipe_through(&exe, input.as_bytes()),
                0,
                expected.as_bytes(),
                "",
            );
        }

        // A long row fails while formatting. A tiny row can only hit
        // the broken pipe when finish flushes the final partial buffer.
        check_filter_errors("linefreq", &exe, &dir, &file);
        check_filter_broken_pipe("linefreq", &exe, &[], &tiny);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn pcmstat_cli_writes_one_summary_only_after_successful_eof() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/pcmstat");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("pcmstat-cli");
    let exe = dir.join("pcmstat");
    let file = dir.join("input.pcm");
    // A full read of silence, then three samples including both rails.
    let mut audio = vec![0; 8192];
    audio.extend([0x00, 0x80, 0xff, 0x7f, 0xff, 0xff]);
    fs::write(&file, &audio).unwrap();

    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(
            pipe_through(&exe, b""),
            0,
            b"samples=0 peak=0.0 rms=0.0 rail_hits=0\n",
            "",
        );
        expect_filter(
            pipe_through(&exe, &[0x00, 0x40, 0x00, 0xc0]),
            0,
            b"samples=2 peak=0.5 rms=0.5 rail_hits=0\n",
            "",
        );
        let redirected = Command::new(&exe)
            .arg("-")
            .stdin(fs::File::open(&file).unwrap())
            .output()
            .unwrap();
        expect_filter(
            redirected,
            0,
            b"samples=4099 peak=1.0 rms=0.0220886621159654 rail_hits=2\n",
            "",
        );
        // A trailing low byte invalidates the entire stream, even after
        // complete buffers have been analyzed.
        expect_filter(
            pipe_through(&exe, &audio[..audio.len() - 1]),
            2,
            b"",
            "pcmstat: truncated sample\n",
        );
        check_filter_errors("pcmstat", &exe, &dir, &file);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn pcmstat_matches_a_wide_integer_reference_in_both_pipelines() {
    fn compare(exe: &Path, samples: impl IntoIterator<Item = i16>) {
        let mut bytes = Vec::new();
        let mut peak = 0;
        let mut energy = 0u128;
        let mut rails = 0;
        for sample in samples {
            bytes.extend(sample.to_le_bytes());
            peak = peak.max(sample.unsigned_abs());
            energy += u128::from(sample.unsigned_abs()).pow(2);
            if matches!(sample, i16::MIN | i16::MAX) {
                rails += 1;
            }
        }
        let count = bytes.len() / 2;
        let peak = f64::from(peak) / 32768.0;
        let rms = if count == 0 {
            0.0
        } else {
            (energy as f64 / count as f64).sqrt() / 32768.0
        };
        let expected = format!("{count} {} {} {rails}\n", peak.to_bits(), rms.to_bits());
        let run = pipe_through(exe, &bytes);
        assert!(run.status.success() && run.stderr.is_empty(), "{run:?}");
        assert_eq!(stdout(&run), expected, "samples={count}");
    }

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/pcmstat_stream");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("pcmstat");
    let exe = dir.join("stream");
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        compare(&exe, []);
        compare(&exe, [0, -1, 0x1234, -0x4321]);
        compare(&exe, [i16::MAX, -i16::MAX]);
        compare(&exe, i16::MIN..=i16::MAX);
        // Every possible final vector length after a block of rail hits.
        // Stale bytes from the previous block must never enter the sum.
        let last = [3, -257, 1, -1, i16::MAX, 1234, -17];
        for tail in 0..8 {
            compare(
                &exe,
                std::iter::repeat_n(i16::MIN, 4096).chain(last[..tail].iter().copied()),
            );
        }
        // At 2^53, adding each of the final unit squares directly to an
        // f64 accumulator would lose all three. The exact sum rounds up.
        compare(
            &exe,
            std::iter::repeat_n(i16::MIN, 1 << 23).chain([1, 1, 1]),
        );

        let odd = pipe_through(&exe, &[0; 8193]);
        assert_eq!(odd.status.code(), Some(12), "{odd:?}");
        assert!(odd.stdout.is_empty() && odd.stderr.is_empty());
        let input = fs::File::create(dir.join("write-only")).unwrap();
        let bad = Command::new(&exe).stdin(input).output().unwrap();
        assert_eq!(bad.status.code(), Some(11), "{bad:?}");
        assert!(bad.stdout.is_empty() && bad.stderr.is_empty());
    }
    fs::remove_dir_all(dir).unwrap();
}

// Use all nine pixels independently of the library's rolling, separable passes.
fn pgm_reference(pixels: &[u8], w: usize, h: usize, max: u8) -> Vec<u8> {
    let weights = [[1u32, 2, 1], [2, 4, 2], [1, 2, 1]];
    let mut out = format!("P5\n{w} {h}\n{max}\n").into_bytes();
    for y in 0..h {
        for x in 0..w {
            let mut sum = 0;
            for (dy, row) in weights.iter().enumerate() {
                let yy = (y + dy).saturating_sub(1).min(h - 1);
                for (dx, weight) in row.iter().enumerate() {
                    let xx = (x + dx).saturating_sub(1).min(w - 1);
                    sum += weight * u32::from(pixels[yy * w + xx]);
                }
            }
            out.push(((sum + 8) / 16) as u8);
        }
    }
    out
}

#[test]
fn iwc_counts_binary_streams_across_windows_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/iwc");
    let dir = scratch("iwc");
    let exe = dir.join("iwc");
    let file = dir.join("-data");
    let mut bytes: Vec<u8> = (0..=255).cycle().take(65537).collect();
    // The last word before the window boundary continues into a short tail.
    bytes.resize((4 << 20) + 23, b'x');
    bytes.extend(b"\r\n\0tail");
    fs::write(&file, &bytes).unwrap();
    let lines = bytes.iter().filter(|&&b| b == b'\n').count();
    let words = bytes
        .split(|b| matches!(b, 9..=13 | 32))
        .filter(|piece| !piece.is_empty())
        .count();
    let expected = format!("{lines} {words} {}\n", bytes.len());
    let usage = concat!(
        "usage: iwc [--mode scalar|partitioned|chunked] [--chunk BYTES] ",
        "[--workers N] [--timing] [--lines] [--words] [--bytes] [--] [FILE|-]\n"
    );
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"0 0 0\n", "");
        expect_filter(pipe_through(&exe, &bytes), 0, expected.as_bytes(), "");
        for mode in ["scalar", "partitioned", "chunked"] {
            let run = Command::new(&exe)
                .current_dir(&dir)
                .args([
                    "--mode",
                    mode,
                    "--chunk",
                    "4093",
                    "--workers",
                    "4",
                    "--",
                    "-data",
                ])
                .output()
                .unwrap();
            expect_filter(run, 0, expected.as_bytes(), "");
        }

        let run = Command::new(&exe)
            .args(["--bytes", "--words", "--timing", "--workers", "1", "-"])
            .stdin(fs::File::open(&file).unwrap())
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(run.stdout, format!("{words} {}\n", bytes.len()).as_bytes());
        let timing = std::str::from_utf8(&run.stderr).unwrap();
        let ns = timing
            .strip_prefix("count_ns=")
            .unwrap()
            .strip_suffix('\n')
            .unwrap();
        assert!(ns.parse::<u64>().unwrap() > 0);
        let scalar = Command::new(&exe)
            .env("INGOT_KERNEL_WORKERS", "invalid")
            .args(["--scalar", "--lines"])
            .arg(&file)
            .output()
            .unwrap();
        expect_filter(scalar, 0, format!("{lines}\n").as_bytes(), "");

        for args in [
            &["--chunk"][..],
            &["--mode", "unknown"],
            &["--chunk", "0"],
            &["--chunk", "9223372036854775808"],
            &["--workers", "65"],
            &["--workers", "-1"],
            &["not-found", "-"],
        ] {
            let run = Command::new(&exe).args(args).output().unwrap();
            expect_filter(run, 4, b"", usage);
        }
        let missing = Command::new(&exe)
            .current_dir(&dir)
            .args(["--timing", "missing"])
            .output()
            .unwrap();
        expect_filter(missing, 6, b"", "iwc: missing: file not found\n");
        check_filter_stream_errors("iwc", &exe, &[], &dir, &file);
    }
    fs::remove_dir_all(dir).unwrap();
}

// Model the initial cloud and all interactions without the CLI's scratch buffer.
fn nbody_reference(count: usize, steps: usize) -> Vec<[f64; 5]> {
    let mut seed = 1u64;
    let mut sample = || {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (seed >> 32) as f64 / 4294967296.0
    };
    let mut bodies: Vec<_> = (0..count)
        .map(|_| {
            let x = 2.0 * sample() - 1.0;
            let y = 2.0 * sample() - 1.0;
            [x, y, -0.5 * y, 0.5 * x, (0.5 + sample()) / count as f64]
        })
        .collect();
    for _ in 0..steps {
        let previous = bodies.clone();
        for [x, y, vx, vy, _] in &mut bodies {
            for &[px, py, _, _, mass] in &previous {
                let dx = px - *x;
                let dy = py - *y;
                let r2 = dx * dx + dy * dy + 0.01;
                let factor = 0.001 * mass / (r2 * r2.sqrt());
                *vx += factor * dx;
                *vy += factor * dy;
            }
            *x += 0.001 * *vx;
            *y += 0.001 * *vy;
        }
    }
    bodies
}

#[test]
fn nbody_matches_a_reference_and_reports_errors_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/nbody");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("nbody");
    let exe = dir.join("nbody");
    let expected = nbody_reference(97, 3);
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |extra: &[&str]| {
            let mut cmd = Command::new(&exe);
            cmd.env_remove("INGOT_KERNEL_WORKERS")
                .args(["--bodies", "97", "--steps", "3"])
                .args(extra);
            cmd
        };
        let scalar = run(&["--mode", "scalar"]).output().unwrap();
        assert!(
            scalar.status.success() && scalar.stderr.is_empty(),
            "{scalar:?}"
        );
        let mut lines = std::str::from_utf8(&scalar.stdout)
            .unwrap()
            .strip_suffix('\n')
            .unwrap()
            .split('\n');
        assert_eq!(lines.next(), Some("x\ty\tvx\tvy\tmass"));
        for want in &expected {
            let got: Vec<_> = lines
                .next()
                .unwrap()
                .split('\t')
                .map(|f| f.parse::<f64>().unwrap().to_bits())
                .collect();
            assert_eq!(got, want.map(f64::to_bits));
        }
        assert!(lines.next().is_none());
        for workers in ["1", "2", "4"] {
            let timed = run(&["--workers", workers, "--timing"])
                .env("INGOT_KERNEL_WORKERS", "bad")
                .output()
                .unwrap();
            assert!(timed.status.success(), "{timed:?}");
            assert_eq!(timed.stdout, scalar.stdout);
            let timing = stderr(&timed);
            let nanos = timing
                .strip_prefix("simulate_ns=")
                .unwrap()
                .strip_suffix('\n')
                .unwrap();
            assert!(nanos.parse::<u64>().unwrap() > 0);
        }
        let usage = concat!(
            "usage: nbody [--bodies N] [--steps N] [--mode scalar|par] ",
            "[--workers N] [--timing]\n",
        );
        for bad in [
            &["--workers", "0"][..],
            &["--workers", "65"],
            &["--mode", "scalar", "--workers", "1"],
            &["--bodies", "115292150460684698"],
            &["--steps", "-1"],
            &["--mode", "simd"],
            &["--steps"],
        ] {
            expect_filter(run(bad).output().unwrap(), 4, b"", usage);
        }
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let pipe = run(&["--timing"]).stdout(writer).output().unwrap();
        expect_filter(pipe, 5, b"", "nbody: failed to write stdout\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn mandel_matches_a_reference_pgm_on_every_executor_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/mandel");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("mandel");
    let exe = dir.join("mandel");
    // Odd dimensions span many chunks, a partial vector and an output buffer boundary.
    let args = ["--width", "193", "--height", "129", "--iterations", "128"];
    let mut expected = b"P5\n193 129\n255\n".to_vec();
    for row in 0..129 {
        for col in 0..193 {
            let x = -2.0 + (col as f32 + 0.5) * (3.0 / 193.0);
            let y = -1.5 + (row as f32 + 0.5) * (3.0 / 129.0);
            let (mut a, mut b, mut count) = (0f32, 0f32, 0);
            while count < 128 && a * a + b * b <= 4.0 {
                (a, b) = (a * a - b * b + x, 2.0 * a * b + y);
                count += 1;
            }
            expected.push((255 - (count - 1) * 255 / 127) as u8);
        }
    }
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |extra: &[&str]| {
            let mut cmd = Command::new(&exe);
            cmd.env_remove("INGOT_KERNEL_WORKERS")
                .args(args)
                .args(extra);
            cmd
        };
        for executor in ["scalar", "seq", "simd", "par"] {
            let output = run(&["--executor", executor]).output().unwrap();
            expect_filter(output, 0, &expected, "");
        }
        let timed = run(&["--workers", "4", "--timing"])
            .env("INGOT_KERNEL_WORKERS", "bad")
            .output()
            .unwrap();
        assert!(timed.status.success());
        assert_eq!(timed.stdout, expected);
        let timing = stderr(&timed);
        let nanos = timing
            .strip_prefix("render_ns=")
            .unwrap()
            .strip_suffix('\n')
            .unwrap();
        assert!(nanos.parse::<u64>().unwrap() > 0);

        let usage = concat!(
            "usage: mandel [--width N] [--height N] [--iterations N] ",
            "[--executor scalar|seq|simd|par] [--workers N] ",
            "[--view full|interior|exterior|boundary] [--timing]\n",
        );
        for bad in [
            &["--workers", "65"][..],
            &["--executor", "simd", "--workers", "1"],
            &["--width", "2147483647", "--height", "2"],
            &["--iterations", "0"],
            &["--view", "other"],
            &["--width"],
        ] {
            expect_filter(run(bad).output().unwrap(), 4, b"", usage);
        }
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let pipe = run(&["--workers", "2"]).stdout(writer).output().unwrap();
        expect_filter(pipe, 5, b"", "mandel: failed to write stdout\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn ipalette_cli_filters_one_binary_image_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/ipalette");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("ipalette-cli");
    let exe = dir.join("ipalette");
    let file = dir.join("input.ppm");
    // The first pixel ties black and maroon. Reversing their order
    // changes that decision. The final blue is a short chunk.
    fs::write(
        &file,
        b"P6# comment\n05 1 255\n@\0\0\x80\0\0\xff\xff\xff\0\0\0\0\0\xff",
    )
    .unwrap();
    let basic = b"P6\n5 1\n255\n\0\0\0\x80\0\0\xff\xff\xff\0\0\0\0\0\xff";
    let custom = b"P6\n5 1\n255\n\x80\0\0\x80\0\0\xff\xff\xff\0\0\0\0\0\0";
    let usage = "usage: ipalette [--indices] [--dither] [--decode WIDTH HEIGHT] [--mode scalar|zip|par-for|parallel] [--workers N] [--chunk PIXELS] [--palette RRGGBB,...] [--timing] [-]\n";
    // With these grays, the output index of mid-gray is the Bayer rank.
    let tile = dir.join("tile.ppm");
    let header = &b"P6\n4 4\n255\n"[..];
    fs::write(&tile, [header, &[128; 48]].concat()).unwrap();
    let grays = (0..16)
        .map(|i| format!("{:02x}", 68 + 8 * i).repeat(3))
        .collect::<Vec<_>>()
        .join(",");
    let ranks = [0u8, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    let raw = dir.join("ranks.idx");
    fs::write(&raw, ranks).unwrap();
    let mut rgb = header.to_vec();
    for rank in ranks {
        rgb.extend([68 + 8 * rank; 3]);
    }
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        let run = |args: &[&str]| {
            let mut cmd = Command::new(&exe);
            cmd.args(args).stdin(fs::File::open(&file).unwrap());
            cmd
        };
        expect_filter(run(&[]).output().unwrap(), 0, basic, "");
        let par = ["--mode", "parallel", "--workers", "2", "--chunk", "2"];
        for options in [&[][..], &par] {
            expect_filter(run(options).arg("-").output().unwrap(), 0, basic, "");
        }
        let zip = ["--mode", "zip", "--chunk", "2"];
        for options in [&[][..], &zip, &par] {
            // One raw byte per pixel. Black wins the default tie at index 0.
            expect_filter(
                run(options).args(["--indices", "-"]).output().unwrap(),
                0,
                &[0, 1, 15, 0, 12],
                "",
            );
        }
        let decode = ["--decode", "4", "4"];
        for options in [&[][..], &zip, &par] {
            let output = run(options)
                .stdin(fs::File::open(&raw).unwrap())
                .args(decode)
                .args(["--palette", &grays])
                .output()
                .unwrap();
            expect_filter(output, 0, &rgb, "");
        }
        let invalid = dir.join("bad.idx");
        let mut bytes = ranks;
        bytes[9] = 255;
        fs::write(&invalid, bytes).unwrap();
        expect_filter(
            run(&par)
                .stdin(fs::File::open(&invalid).unwrap())
                .args(decode)
                .arg("--timing")
                .output()
                .unwrap(),
            1,
            b"",
            "ipalette: invalid palette index 255 at pixel 9\n",
        );
        for (width, code, message) in [
            ("3", 1, "trailing input"),
            ("5", 1, "truncated raster"),
            ("9223372036854775807", 2, "invalid dimensions"),
        ] {
            let output = run(&["--decode", width, "4"])
                .stdin(fs::File::open(&raw).unwrap())
                .output()
                .unwrap();
            expect_filter(output, code, b"", &format!("ipalette: {message}\n"));
        }
        let indices: &[u8] = &[0, 0, 2, 1, 1];
        for mode in ["scalar", "zip", "par-for", "parallel"] {
            for (extra, expected) in [(&[][..], &rgb[..]), (&["--indices"][..], &ranks[..])] {
                let mut cmd = Command::new(&exe);
                cmd.stdin(fs::File::open(&tile).unwrap())
                    .args(["--mode", mode, "--dither", "--palette", &grays])
                    .args(extra);
                if mode != "scalar" {
                    cmd.args(["--chunk", "3"]);
                }
                if matches!(mode, "par-for" | "parallel") {
                    cmd.args(["--workers", "2"]);
                }
                expect_filter(cmd.output().unwrap(), 0, expected, "");
            }
        }
        for (options, expected) in [
            (&[][..], &custom[..]),
            (&par, custom),
            (&["--indices"], indices),
            (&["--indices", "--mode", "zip"], indices),
            (&["--indices", "--mode", "parallel"], indices),
        ] {
            let timed = run(options)
                .args(["--palette", "800000,000000,fFffFF", "--timing", "-"])
                .output()
                .unwrap();
            assert!(timed.status.success(), "{timed:?}");
            assert_eq!(timed.stdout, expected);
            let ns = stderr(&timed);
            let digits = ns
                .strip_prefix("quantize_ns=")
                .unwrap()
                .strip_suffix('\n')
                .unwrap();
            assert!(
                !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit()),
                "{ns:?}"
            );
        }
        let full = "000000,".repeat(255) + "ffffff";
        expect_filter(
            run(&par)
                .args(["--indices", "--palette", &full])
                .output()
                .unwrap(),
            0,
            &[0, 0, 255, 0, 0],
            "",
        );
        for (input, code, message) in [
            (&b"P5 1 1 255\nx"[..], 1, "invalid P6 header"),
            (b"P6 1 1 255\nxy", 1, "truncated raster"),
            (b"P6 1 1 255\nxyz\n", 1, "trailing input"),
            (b"P6 1 0 255\n", 2, "invalid dimensions"),
            (b"P6 1 1 65535\n", 2, "maxval must be 255"),
        ] {
            expect_filter(
                pipe_through(&exe, input),
                code,
                b"",
                &format!("ipalette: {message}\n"),
            );
        }
        for args in [
            &["file"][..],
            &["-", "--timing"],
            &["-", "-"],
            &["--unknown"],
            &["--timing", "--timing"],
            &["--palette"],
            &["--palette", "aa00FF,"],
            &["--mode", "other"],
            &["--workers", "2"],
            &["--mode", "scalar", "--chunk", "1"],
            &["--mode", "parallel", "--workers", "65"],
            &["--mode", "parallel", "--chunk", "0"],
            &["--indices", "--indices"],
            &["--mode", "zip"],
            &["--indices", "--mode", "zip", "--workers", "2"],
            &["--indices", "--mode", "zip", "--chunk", "0"],
            &["--dither", "--dither"],
            &["--indices", "--mode", "par-for"],
            &["--dither", "--mode", "zip", "--workers", "2"],
            &["--dither", "--mode", "par-for", "--chunk", "0"],
            &["--decode", "1"],
            &["--decode", "1", "0"],
            &["--decode", "2", "1", "--indices"],
            &["--dither", "--decode", "1", "2"],
            &["--decode", "2", "2", "--mode", "par-for"],
        ] {
            let output = run(args)
                .stdin(fs::File::create(dir.join("write-only")).unwrap())
                .output()
                .unwrap();
            expect_filter(output, 4, b"", usage);
        }
        check_filter_stream_errors("ipalette", &exe, &["--timing"], &dir, &file);
        check_filter_stream_errors(
            "ipalette",
            &exe,
            &["--indices", "--mode", "zip"],
            &dir,
            &file,
        );
        check_filter_stream_errors(
            "ipalette",
            &exe,
            &["--dither", "--mode", "parallel"],
            &dir,
            &file,
        );
        let bad_timing = run(&["--timing"])
            .stderr(fs::File::open(&file).unwrap())
            .output()
            .unwrap();
        expect_filter(bad_timing, 5, basic, "");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn pgmblur_cli_filters_binary_pixels_and_reports_errors_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/pgmblur");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("pgmblur-cli");
    let exe = dir.join("pgmblur");
    let file = dir.join("input.pgm");
    // A partial vector on every row, a raster spanning two reads and
    // first pixels that would have special meaning in the header.
    let (w, h) = (1025, 9);
    let mut pixels: Vec<u8> = (0..w * h).map(|i| (37 * i + i / w) as u8).collect();
    pixels[..4].copy_from_slice(b"#\n\0\xff");
    let mut input = format!("P5\n# test\n0{w}\t{h}\n255\n").into_bytes();
    input.extend_from_slice(&pixels);
    fs::write(&file, &input).unwrap();
    let expected = pgm_reference(&pixels, w, h, 255);
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        for mode in [None, Some("--scalar"), Some("--seq"), Some("--simd")] {
            for dash in [false, true] {
                let run = Command::new(&exe)
                    .args(mode)
                    .args(dash.then_some("-"))
                    .stdin(fs::File::open(&file).unwrap())
                    .output()
                    .unwrap();
                expect_filter(run, 0, &expected, "");
            }
        }

        for (input, code, reason) in [
            (&b"P2\n1 1\n255\n0"[..], 1, "invalid P5 header"),
            (b"P5\n1 0\n255\n", 2, "invalid dimensions"),
            (b"P5\n1 1\n256\n", 2, "maxval must be 1..255"),
            (b"P5\n1 1\n7\n\x08", 2, "sample exceeds maxval"),
            (b"P5\n2 1\n255\n\x00", 1, "truncated raster"),
        ] {
            expect_filter(
                pipe_through(&exe, input),
                code,
                b"",
                &format!("pgmblur: {reason}\n"),
            );
        }
        // The first row is already written when the final EOF check fails.
        expect_filter(
            pipe_through(&exe, b"P5\n1 2\n255\n##!"),
            1,
            b"P5\n1 2\n255\n#",
            "pgmblur: trailing input\n",
        );
        for args in [
            &["file"][..],
            &["--unknown"],
            &["-", "-"],
            &["-", "--simd"],
            &["--scalar", "--seq"],
            &["--seq", "file"],
            &["--simd", "-", "-"],
        ] {
            let bad = Command::new(&exe)
                .args(args)
                .stdin(fs::File::create(dir.join("write-only")).unwrap())
                .output()
                .unwrap();
            expect_filter(bad, 4, b"", "usage: pgmblur [--scalar|--seq|--simd] [-]\n");
        }
        check_filter_stream_errors("pgmblur", &exe, &[], &dir, &file);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn pgmblur_matches_a_direct_3x3_filter_with_fixed_storage() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/pgmblur_stream");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("pgmblur");
    let exe = dir.join("blur");
    let file = dir.join("source.pgm");
    // Cross a buffer boundary in a comment as well as in the raster.
    let comment = "x".repeat(8192);
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        // Regular files allow the child to write before EOF even for images
        // larger than a pipe. The tall raster alone exceeds the 192 KiB pool.
        // Cover every tail length both inside and after a four-lane batch.
        for (w, h, max) in [
            (1, 1, 255),
            (1, 13, 1),
            (2, 2, 255),
            (3, 4, 255),
            (4, 3, 255),
            (5, 2, 127),
            (6, 3, 255),
            (7, 4, 255),
            (8, 5, 255),
            (9, 1, 17),
            (31, 23, 127),
            (8193, 4, 255),
            (257, 1201, 255),
        ] {
            let mut state = 42u32;
            let pixels: Vec<u8> = (0..w * h)
                .map(|_| {
                    state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                    ((state >> 16) % (u32::from(max) + 1)) as u8
                })
                .collect();
            let mut pgm = format!("P5\n#{comment}\r\n0{w}\t{h}\n{max}\n").into_bytes();
            pgm.extend_from_slice(&pixels);
            fs::write(&file, pgm).unwrap();
            let run = Command::new(&exe)
                .stdin(fs::File::open(&file).unwrap())
                .output()
                .unwrap();
            let want = pgm_reference(&pixels, w, h, max);
            assert!(run.status.success(), "{w}x{h}: {}", stderr(&run));
            assert!(run.stderr.is_empty(), "{}", stderr(&run));
            assert_eq!(run.stdout.len(), want.len(), "{w}x{h}");
            if let Some(i) = run.stdout.iter().zip(&want).position(|(a, b)| a != b) {
                panic!(
                    "{w}x{h} at byte {i}: got {}, want {}",
                    run.stdout[i], want[i]
                );
            }
        }

        // Check the public error variants, including failures from the real streams.
        for (input, code) in [
            (&b"P2\n1 1\n255\n0"[..], 14),
            (b"P5\n1 0\n255\n", 15),
            (b"P5\n2 9223372036854775807\n255\n", 15),
            (b"P5\n1 1\n256\n", 16),
            (b"P5\n2 1\n255\n\xff", 17),
            (b"P5\n1 1\n7\n\x08", 18),
        ] {
            expect_filter(pipe_through(&exe, input), code, b"", "");
        }
        // A late error leaves a prefix. The final row waits for EOF.
        expect_filter(
            pipe_through(&exe, b"P5\n1 2\n255\n##\n"),
            19,
            b"P5\n1 2\n255\n#",
            "",
        );
        let unreadable = fs::File::create(dir.join("write-only")).unwrap();
        let bad = Command::new(&exe).stdin(unreadable).output().unwrap();
        expect_filter(bad, 11, b"", "");
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let bad = Command::new(&exe)
            .stdin(fs::File::open(&file).unwrap())
            .stdout(writer)
            .output()
            .unwrap();
        expect_filter(bad, 12, b"", "");
        let mut wide = b"P5\n196609 1\n255\n".to_vec();
        wide.resize(wide.len() + 196609, 0);
        fs::write(&file, wide).unwrap();
        let input = fs::File::open(&file).unwrap();
        let bad = Command::new(&exe).stdin(input).output().unwrap();
        expect_filter(bad, 13, b"", "");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn bytehist_cli_counts_every_byte_in_all_modes_and_both_pipelines() {
    fn reference(input: &[u8]) -> String {
        use std::fmt::Write;

        let mut bins = [0u64; 256];
        for &byte in input {
            bins[byte as usize] += 1;
        }
        let mut output = String::new();
        for (byte, count) in bins.iter().enumerate() {
            writeln!(output, "{byte}\t{count}").unwrap();
        }
        output
    }

    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/bytehist");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("bytehist-cli");
    let exe = dir.join("bytehist");
    let file = dir.join("bytes");
    // Two full reads with different distributions, then fewer bytes than
    // scratch slots. Stale input or inactive bins would change the counts.
    let mut input = vec![0; 64 * 1024];
    for byte in 0..=255u8 {
        input.extend(std::iter::repeat_n(byte, byte as usize + 1));
    }
    input.resize(2 * 64 * 1024, 255);
    let full_len = input.len();
    let full_blocks = reference(&input);
    input.extend_from_slice(b"\x80\0\xff");
    fs::write(&file, &input).unwrap();
    let expected = reference(&input);
    let empty = reference(&[]);
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        // EOF exactly on a block boundary, regardless of pipe read sizes.
        expect_filter(
            pipe_through(&exe, &input[..full_len]),
            0,
            full_blocks.as_bytes(),
            "",
        );
        for mode in [
            None,
            Some("--scalar"),
            Some("--partitioned"),
            Some("--chunked"),
        ] {
            let run = Command::new(&exe).args(mode).output().unwrap();
            expect_filter(run, 0, empty.as_bytes(), "");
            let run = Command::new(&exe)
                .args(mode)
                .arg("-")
                .stdin(fs::File::open(&file).unwrap())
                .output()
                .unwrap();
            expect_filter(run, 0, expected.as_bytes(), "");
        }

        for args in [
            &["file"][..],
            &["--unknown"],
            &["-", "-"],
            &["-", "--chunked"],
            &["--scalar", "--partitioned"],
            &["--partitioned", "file"],
            &["--chunked", "-", "-"],
        ] {
            let bad = Command::new(&exe)
                .args(args)
                .stdin(fs::File::create(dir.join("write-only")).unwrap())
                .output()
                .unwrap();
            expect_filter(
                bad,
                4,
                b"",
                "usage: bytehist [--scalar|--partitioned|--chunked] [-]\n",
            );
        }
        check_filter_stream_errors("bytehist", &exe, &[], &dir, &file);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn mutex_only_build_finds_the_stack_switch_relative_to_std() {
    // No spawn to root the scheduler. The contention path can still
    // reference the switch and its indirect entry in an unoptimized build.
    let dir = package(
        "mutex-only",
        "name = \"app\"\n",
        r#"import std.Env;
import std.sync.Mutex;

pub fn main(env: &Env) {
    let m = Mutex[i64].init(17);
    var guard = m.lock();
    @assert(guard.get().* == 17);
    guard.unlock();
}
"#,
    );
    let built = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .current_dir(&dir)
        .args(["build", "--fast", "--json", ".", "-o", "app"])
        .output()
        .unwrap();
    assert!(built.status.success(), "{built:?}");
    assert!(stdout(&built).contains(r#""asm":["sys/switch.s"]"#));
    let run = Command::new(dir.join("app")).output().unwrap();
    assert!(run.status.success(), "{run:?}");
    fs::remove_dir_all(dir).unwrap();
}

// A producer can wait for a complete line or block before sending more.
// Keep stdin open until that whole output arrives.
fn output_before_eof(exe: &Path, args: &[&str], input: &[u8], expected: &[u8]) {
    use std::io::{Read, Write};
    use std::process::Stdio;
    use std::sync::mpsc;
    use std::time::Duration;

    let mut child = Command::new(exe)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut stdout = child.stdout.take().unwrap();
    let (tx, rx) = mpsc::channel();
    std::thread::scope(|s| {
        s.spawn(move || {
            let mut block = vec![0; expected.len()];
            for chunk in input.chunks(997) {
                stdin.write_all(chunk).unwrap();
            }
            let read = stdout.read_exact(&mut block);
            drop(stdin);
            tx.send((read, block, stdout)).unwrap();
        });
        let Ok((read, block, stdout)) = rx.recv_timeout(Duration::from_secs(10)) else {
            let _ = child.kill();
            let _ = child.wait();
            panic!("{exe:?} {args:?} failed to stream before EOF");
        };
        child.stdout = Some(stdout);
        expect_filter(child.wait_with_output().unwrap(), 0, b"", "");
        read.unwrap();
        assert_eq!(block, expected);
    });
}

#[test]
fn b64_cli_streams_blocks_and_rejects_noncanonical_input_in_both_pipelines() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/b64");
    let check = ingot(&["check", "--all-targets"], &source);
    assert!(check.status.success(), "{check:?}");
    let dir = scratch("b64-cli");
    let exe = dir.join("b64");
    let file = dir.join("input");
    let run = |args: &[&str], bytes: &[u8]| {
        fs::write(&file, bytes).unwrap();
        Command::new(&exe)
            .args(args)
            .stdin(fs::File::open(&file).unwrap())
            .output()
            .unwrap()
    };
    // Two distinct full blocks and a padded tail. Use known encodings so
    // neither direction depends on the other to compute the expected output.
    let groups = 16 * 1024;
    let mut raw = b"\x00\xff\x80".repeat(groups);
    raw.extend(b"\xfb\xef\xff".repeat(groups));
    raw.extend_from_slice(b"\xfe\x01");
    let mut encoded = b"AP+A".repeat(groups);
    encoded.extend(b"++//".repeat(groups));
    encoded.extend_from_slice(b"/gE=");
    for fast in [true, false] {
        build_native(&source, &exe, fast);
        expect_filter(pipe_through(&exe, b""), 0, b"", "");
        expect_filter(pipe_through(&exe, b"f"), 0, b"Zg==", "");
        for flags in [&[][..], &["--pipeline"]] {
            let mut decode = flags.to_vec();
            decode.push("--decode");
            expect_filter(run(flags, b""), 0, b"", "");
            expect_filter(run(&decode, b""), 0, b"", "");
            expect_filter(run(flags, b"f"), 0, b"Zg==", "");
            expect_filter(run(&[flags, &["-"]].concat(), &raw), 0, &encoded, "");
            let decode_dash = [&["--decode"][..], flags, &["-"]].concat();
            expect_filter(run(&decode_dash, &encoded), 0, &raw, "");
            output_before_eof(&exe, flags, &raw[..3 * groups], &encoded[..4 * groups]);
            output_before_eof(&exe, &decode, &encoded[..4 * groups], &raw[..3 * groups]);

            let invalid = |bytes: &[u8], at: usize, prefix: &[u8]| {
                expect_filter(
                    run(&decode, bytes),
                    1,
                    prefix,
                    &format!("b64: invalid base64 at byte {at}\n"),
                );
            };
            invalid(b"YQ=", 3, b"");
            invalid(b"YQ=A", 3, b"");
            invalid(b"YWJj\n", 4, b"");
            invalid(b"YR==", 1, b"");
            invalid(b"YWJ=", 2, b"");
            // Padding at the worker split and at the stream block boundary
            // is legal only at EOF. Neither half may escape on error.
            for n in [groups / 2, groups] {
                let mut padded = b"YWFh".repeat(n - 1);
                padded.extend_from_slice(b"YQ==");
                expect_filter(run(&decode, &padded), 0, &vec![b'a'; 3 * n - 2], "");
                padded.extend_from_slice(b"Yg==");
                invalid(&padded, 4 * n, b"");
            }
            // Preserve earlier output and translate errors in either half
            // of a later block to absolute stream offsets.
            for n in [0, groups / 2] {
                let mut late = b"YWJj".repeat(groups + n);
                late.extend_from_slice(b"YR==");
                invalid(&late, 4 * (groups + n) + 1, &b"abc".repeat(groups));
            }
            let mut both_invalid = encoded.clone();
            both_invalid[7] = b'!';
            both_invalid[2 * groups] = b'!';
            invalid(&both_invalid, 7, b"");
            // Lose stdout while there is more input, in both directions.
            fs::write(&file, &encoded).unwrap();
            check_filter_stream_errors("b64", &exe, flags, &dir, &file);
            check_filter_stream_errors("b64", &exe, &decode, &dir, &file);
        }

        for args in [
            &["file"][..],
            &["--unknown"],
            &["-", "--decode"],
            &["--decode", "--decode"],
            &["--pipeline", "--pipeline"],
            &["--pipeline", "-", "--decode"],
            &["--decode", "--pipeline", "file"],
            &["--decode", "-", "-"],
        ] {
            let bad = Command::new(&exe)
                .args(args)
                .stdin(fs::File::create(dir.join("write-only")).unwrap())
                .output()
                .unwrap();
            expect_filter(bad, 4, b"", "usage: b64 [--decode] [--pipeline] [-]\n");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn vector_dispatch_updates_each_element_once_on_the_requested_executor() {
    let source = r#"import std.Env;
import std.exec;

kernel fn twice(i: Idx, xs: []mut f32x4) {
    xs[i] = xs[i] + xs[i];
}

fn check[E: Executor](executor: E) {
    var xs: [519]f32x4 = @zero;
    for j in 0..xs.len {
        xs[j] = @splat(f32x4, @nearest(f32, j)) + @iota(f32x4);
    }
    dispatch twice(&mut xs[..]) over 1..518 on executor;
    for j in 0..xs.len {
        let v = @splat(f32x4, @nearest(f32, j)) + @iota(f32x4);
        let expected = if j == 0 || j == 518 { v } else { v + v };
        @assert(@all(xs[j] == expected));
    }
}

pub fn main(env: &Env) {
    check(exec.seq);
    check(exec.simd);
    check(exec.par);
}
"#;
    let dir = package("vector-elements", "name = \"app\"\n", source);
    let exe = dir.join("vector-elements");
    for fast in [true, false] {
        build_native(&dir, &exe, fast);
        expect_filter(Command::new(&exe).output().unwrap(), 0, b"", "");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn parallel_reduction_folds_in_chunk_order_at_every_worker_count() {
    let dir = package(
        "par",
        "name = \"app\"\n",
        r#"import std.Env;
import std.exec;

// Each nonzero value is in a different chunk. Reordering the final two
// partials loses 3.25 when it is added to a much larger value.
kernel fn partial(i: Idx) -> f32 reduce(+) {
    if i.pos() == 1 { return 1.0e30; }
    if i.pos() == 257 { return -1.0e30; }
    if i.pos() == 513 { return 3.25; }
    return 0.0;
}

kernel fn parts(i: Idx) -> f64x4 reduce(+) {
    if i.pos() == 1 { return @splat(f64x4, 1.0e30); }
    if i.pos() == 257 { return @splat(f64x4, -1.0e30); }
    if i.pos() == 513 { return @iota(f64x4); }
    return @zero;
}

pub fn main(env: &Env) {
    for _ in 0..32 {
        let x = dispatch partial() over 1..514 on exec.par;
        @assert(x == 3.25);
        let y = dispatch parts() over 1..514 on exec.par;
        @assert(@all(y == @iota(f64x4)));
    }
}
"#,
    );
    let exe = dir.join("ordered");
    for fast in [true, false] {
        build_native(&dir, &exe, fast);
        for workers in [1, 2, 4, 8] {
            let mut cmd = Command::new(&exe);
            cmd.env("INGOT_KERNEL_WORKERS", workers.to_string())
                .stderr(std::process::Stdio::piped());
            expect_filter(finish_workers(cmd.spawn().unwrap()), 0, b"", "");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn unsupported_executables_refuse_builds_without_writing_artifacts() {
    let dir = package(
        "build-target",
        "name = \"app\"\n",
        "import std.Env;\n\npub fn main(env: &Env) -> u8 {\n    return 0;\n}\n",
    );
    let name = "x86_64-windows-znver4";
    let o = ingot(&["build", "--target", name], &dir);
    assert_eq!(o.status.code(), Some(2), "{}{}", stdout(&o), stderr(&o));
    assert!(
        stderr(&o).contains(&format!("not implemented: building for {name}")),
        "{}",
        stderr(&o)
    );
    assert!(
        !dir.join("target").exists(),
        "a refused target wrote an artifact"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn execution_commands_reject_explicit_cross_targets() {
    let dir = scratch("host-only");
    for command in ["run", "test", "bench"] {
        let out = Command::new(env!("CARGO_BIN_EXE_ingot"))
            .args([command, "--target", "x86_64-linux-baseline"])
            .current_dir(&dir)
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(2), "{out:?}");
        assert!(stderr(&out).contains("--target"), "{out:?}");
        assert!(!dir.join("target").exists());
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn linux_elf_rejects_incomplete_link_inputs_before_writing_artifacts() {
    let dir = package(
        "linux-tools",
        "name = \"app\"\n",
        "import std.Env;\npub fn main(env: &Env) {}\n",
    );
    for target in ["x86_64-linux-baseline", "x86_64-linux-znver4"] {
        let out = Command::new(env!("CARGO_BIN_EXE_ingot"))
            .args(["build", "--target", target])
            .arg(&dir)
            .env("INGOT_LINUX_SYSROOT", &dir)
            .env("INGOT_LINUX_LD", dir.join("missing-ld"))
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(2), "{out:?}");
        if ingot_codegen::llvm::find().is_err() {
            assert!(stderr(&out).contains("LLVM 22"), "{out:?}");
        } else {
            for name in ["INGOT_LINUX_SYSROOT", "INGOT_LINUX_LD"] {
                assert!(stderr(&out).contains(name), "{out:?}");
            }
        }
        assert!(!dir.join("target").exists());
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn linux_elf_objects_are_reproducible_and_have_no_process_entry() {
    let dir = package(
        "elf",
        "name = \"app\"\n",
        "import std.Env;\npub fn main(env: &Env) -> u8 { return env.args[0][0]; }\n",
    );
    let path = dir.join("target/ingot/app.o");
    for target in ["x86_64-linux-baseline", "x86_64-linux-znver4"] {
        let args = ["build", "--emit=obj", "--target", target, "--json"];
        let first = ingot(&args, &dir);
        // The offline compiler-host image ships GCC but no pinned LLVM.
        if cfg!(target_os = "linux") && ingot_codegen::llvm::find().is_err() {
            assert_eq!(first.status.code(), Some(2), "{first:?}");
            assert!(stdout(&first).contains("LLVM 22"), "{first:?}");
            assert!(!path.exists() && !path.with_extension("ll").exists());
            continue;
        }
        assert!(first.status.success(), "{first:?}");
        assert!(stdout(&first).contains(&format!("\"target\":\"{target}\"")));
        assert!(stdout(&first).contains("target/ingot/app.o"));
        let bytes = fs::read(&path).unwrap();
        assert_eq!(&bytes[..6], b"\x7fELF\x02\x01");
        assert_eq!(&bytes[16..20], &[1, 0, 62, 0]); // ET_REL, EM_X86_64
        let ir = fs::read_to_string(path.with_extension("ll")).unwrap();
        assert!(ir.contains("target triple = \"x86_64-unknown-linux-gnu\""));
        assert!(ir.contains("define hidden ") && ir.contains("call void @ingot.rt.trap("));
        assert!(ir.contains("define weak void @ingot.rt.trap("));
        assert!(ir.contains("\"stack-probe-size\"=\"4096\""));
        for absent in ["@main(", "apple-m4", "llvm.aarch64", "std.sys.posix"] {
            assert!(!ir.contains(absent), "unexpected {absent}");
        }
        let other = dir.join("different.o");
        let mut args = args.to_vec();
        args.extend(["-o", other.to_str().unwrap()]);
        let second = ingot(&args, &dir);
        assert!(second.status.success(), "{second:?}");
        assert_eq!(fs::read(&other).unwrap(), bytes);
        assert_eq!(fs::read_to_string(other.with_extension("ll")).unwrap(), ir);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn linux_elf_rejects_missing_roots_platform_hooks_and_unsupported_outputs() {
    let dir = package("elf-refuse", "name = \"app\"\n", "pub fn helper() {}\n");
    let args = ["build", "--emit=obj", "--target", "x86_64-linux-baseline"];
    let empty = ingot(&args, &dir);
    assert_eq!(empty.status.code(), Some(2), "{empty:?}");
    assert!(stderr(&empty).contains("export fn"), "{empty:?}");
    fs::write(
        dir.join("main.ingot"),
        "import std.Env;\npub fn main(env: &Env) { env.stderr.write_all(\"ok\") catch _ => {}; }\n",
    )
    .unwrap();
    let runtime = ingot(&args, &dir);
    assert_eq!(runtime.status.code(), Some(2), "{runtime:?}");
    assert!(stderr(&runtime).contains("Linux runtime"), "{runtime:?}");
    for target in ["x86_64-windows-znver4", "aarch64-macos-m4"] {
        let other = ingot(&["build", "--emit=obj", "--target", target], &dir);
        assert_eq!(other.status.code(), Some(2), "{other:?}");
        assert!(stderr(&other).contains("object"), "{other:?}");
    }
    let unknown = ingot(&["build", "--emit=bogus"], &dir);
    assert_eq!(unknown.status.code(), Some(2), "{unknown:?}");
    for command in ["run", "test", "bench"] {
        let misuse = Command::new(env!("CARGO_BIN_EXE_ingot"))
            .current_dir(&dir)
            .args([command, "--emit=obj"])
            .output()
            .unwrap();
        assert_eq!(misuse.status.code(), Some(2), "{misuse:?}");
        assert!(stderr(&misuse).contains("--emit=obj"), "{misuse:?}");
    }
    assert!(!dir.join("target").exists());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_c_abi_export_is_callable_from_ingot() {
    let dir = package(
        "export-aggregate",
        "name = \"app\"\n",
        r#"import std.Env;
copy struct Fp { x: f64, y: f64 }
export fn swap_fp(p: Fp) -> Fp {
    return Fp.{ x: p.y, y: p.x };
}
pub fn main(env: &Env) {
    let q = swap_fp(Fp.{ x: 1.5, y: 2.5 });
    @assert(q.x == 2.5 && q.y == 1.5);
}
"#,
    );
    for fast in [true, false] {
        let exe = dir.join("swap");
        build_native(&dir, &exe, fast);
        let run = Command::new(exe).output().unwrap();
        assert!(run.status.success(), "{run:?}");
    }
    fs::remove_dir_all(dir).unwrap();
}
