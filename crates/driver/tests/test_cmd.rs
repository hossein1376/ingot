//! `ingot test` (tools.md section 3, 05 section 32): the test executable, its entry
//! `std.sys.rt.test_start`, and the harness that runs it once per test.
//!
//! Every scenario that depends on the code a test compiles to runs under both
//! pipelines, the default one (`--fast`) and `--opt`. A missing toolchain fails these
//! tests, as it does the conformance ratchet; nothing here skips.

use ingot_diag::json::{self, Json};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicUsize, Ordering};

#[path = "test_cmd/chunk_workers.rs"]
mod chunk_workers;
#[path = "test_cmd/custom_format.rs"]
mod custom_format;
#[path = "test_cmd/ipack.rs"]
mod ipack;
#[path = "test_cmd/isudoku.rs"]
mod isudoku;
#[path = "test_cmd/performance.rs"]
mod performance;
#[path = "test_cmd/scheduler_workers.rs"]
mod scheduler_workers;
#[path = "test_cmd/sort_workers.rs"]
mod sort_workers;
#[path = "test_cmd/stream_io.rs"]
mod stream_io;
#[path = "test_cmd/task_workers.rs"]
mod task_workers;
#[path = "test_cmd/try_each_workers.rs"]
mod try_each_workers;

fn scratch(label: &str) -> PathBuf {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let dir = std::env::temp_dir().join(format!(
        "ingot-test-cmd-{}-{label}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::SeqCst)
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn write(dir: &Path, rel: &str, text: &str) {
    let path = dir.join(rel);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

/// What one `ingot test` run printed and returned.
struct Run {
    code: i32,
    stdout: String,
    stderr: String,
    /// The JSON lines of a `--json` run.
    lines: Vec<Json>,
}

impl Run {
    fn of(output: &Output, json: bool) -> Run {
        let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
        let lines = if json {
            stdout
                .lines()
                .map(|line| json::parse(line).unwrap_or_else(|e| panic!("{line}: {e:?}")))
                .collect()
        } else {
            Vec::new()
        };
        Run {
            code: output.status.code().expect("ingot ended by a signal"),
            stdout,
            stderr: String::from_utf8_lossy(&output.stderr).into_owned(),
            lines,
        }
    }

    fn tests(&self) -> Vec<&Json> {
        self.lines.iter().filter(|l| ty(l) == "test").collect()
    }

    fn summary(&self) -> &Json {
        let last = self.lines.last().expect("no lines");
        assert_eq!(ty(last), "summary", "the last line is the summary");
        last
    }

    fn names(&self) -> Vec<String> {
        self.tests().iter().map(|t| text(t, "name")).collect()
    }
}

fn command(args: &[&str], dir: &Path) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_ingot"));
    command.args(args).current_dir(dir);
    command
}

/// `ingot test --json ARGS`, under `--opt` or not.
fn ingot_test(dir: &Path, args: &[&str], opt: bool) -> Run {
    let mut all = vec!["test", "--json"];
    if opt {
        all.push("--opt");
    }
    all.extend_from_slice(args);
    Run::of(&command(&all, dir).output().unwrap(), true)
}

fn ty(value: &Json) -> &str {
    value.get("type").and_then(Json::as_str).expect("a type")
}

fn text(value: &Json, key: &str) -> String {
    value
        .get(key)
        .and_then(Json::as_str)
        .unwrap_or_else(|| panic!("`{key}` is a string in {value:?}"))
        .to_string()
}

fn int(value: &Json, key: &str) -> i64 {
    value
        .get(key)
        .and_then(Json::as_i64)
        .unwrap_or_else(|| panic!("`{key}` is an integer in {value:?}"))
}

/// `{"line":L,"col":C,"offset":O}` as `(line, col, offset)`.
fn position(span: &Json, which: &str) -> (i64, i64, usize) {
    let at = span.get(which).expect("a position");
    (int(at, "line"), int(at, "col"), int(at, "offset") as usize)
}

/// The text a span covers in `source`.
fn covered<'a>(span: &Json, source: &'a str) -> &'a str {
    let (_, _, start) = position(span, "start");
    let (_, _, end) = position(span, "end");
    &source[start..end]
}

const BOTH: [bool; 2] = [false, true];

// ------------------------------------------------------------------ the fixture

const MAIN: &str = r#"import pkg.shapes;
import std.Env;
import std.testing;

extern "c" {
    fn abort() -> never;
    fn _exit(status: i32) -> never;
    fn access(path: *u8, mode: i32) -> i32;
}

pub fn main(env: &Env) -> void {
    _ = env;
}

enum ParseErr {
    empty,
    bad_digit: u8,
}

fn parse(x: i64) -> i64 ! ParseErr {
    if x == 0 {
        fail .empty;
    }
    return x;
}

fn check_it(x: i64) -> void ! ParseErr {
    if x == 0 {
        fail .bad_digit(120);
    }
}

test "passes and sees its environment" {
    let t = @test_env();
    let u = @test_env();
    let p: *testing.TestEnv = t as *testing.TestEnv;
    let q: *testing.TestEnv = u as *testing.TestEnv;
    @assert(p == q);
    @assert(t.dir.len > 0);
    @assert(t.env.args.len == 1);
    let dir: *u8 = t.dir.ptr;
    unsafe("the directory comes from argv, so it ends in NUL") {
        @assert(access(dir, 0) == 0);
    }
}

test "void result fails" {
    try check_it(0);
}

test "value result fails" {
    let v = try parse(0);
    _ = v;
}

test "hidden field prints as two dots" {
    let v = try shapes.make();
    _ = v;
}

test "index traps" {
    let a: [3]i64 = [3]i64.{ 1, 2, 3 };
    var i: i64 = 5;
    i += 0;
    _ = a[i];
}

test "exits with 7" {
    unsafe("leaves the process") {
        _exit(7);
    }
}

test "aborts" {
    unsafe("leaves the process") {
        abort();
    }
}
"#;

const SHAPES: &str = r#"pub struct Shape {
    pub w: i64,
    h: i64,
}

pub fn make() -> i64 ! Shape {
    fail Shape.{ w: 1, h: 2 };
}

test "own view of a private field" {
    let v = try make();
    _ = v;
}

test "shapes pass" {
    @assert(1 < 2);
}
"#;

fn fixture(label: &str) -> PathBuf {
    let dir = scratch(label);
    write(&dir, "ingot.toml", "name = \"pkg\"\n");
    write(&dir, "main.ingot", MAIN);
    write(&dir, "shapes.ingot", SHAPES);
    dir
}

/// (name, module, file, status) in the order the specification gives.
const EXPECTED: [(&str, &str, &str, &str); 9] = [
    ("passes and sees its environment", "pkg", "main.ingot", "ok"),
    ("void result fails", "pkg", "main.ingot", "failed"),
    ("value result fails", "pkg", "main.ingot", "failed"),
    (
        "hidden field prints as two dots",
        "pkg",
        "main.ingot",
        "failed",
    ),
    ("index traps", "pkg", "main.ingot", "trapped"),
    ("exits with 7", "pkg", "main.ingot", "crashed"),
    ("aborts", "pkg", "main.ingot", "crashed"),
    (
        "own view of a private field",
        "pkg.shapes",
        "shapes.ingot",
        "failed",
    ),
    ("shapes pass", "pkg.shapes", "shapes.ingot", "ok"),
];

fn by_name<'a>(run: &'a Run, name: &str) -> &'a Json {
    run.tests()
        .into_iter()
        .find(|t| text(t, "name") == name)
        .unwrap_or_else(|| panic!("no test line for {name:?}"))
}

#[test]
fn two_modules_run_in_order_with_their_spans_and_a_summary() {
    for opt in BOTH {
        let dir = fixture(&format!("order-{opt}"));
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "opt={opt}: {}{}", run.stdout, run.stderr);
        // Test lines first, then exactly one summary.
        assert!(
            run.lines[..run.lines.len() - 1]
                .iter()
                .all(|l| ty(l) == "test")
        );
        let got: Vec<(String, String, String, String)> = run
            .tests()
            .iter()
            .map(|t| {
                (
                    text(t, "name"),
                    text(t, "module"),
                    text(t.get("span").unwrap(), "file"),
                    text(t, "status"),
                )
            })
            .collect();
        let want: Vec<(String, String, String, String)> = EXPECTED
            .iter()
            .map(|(a, b, c, d)| (a.to_string(), b.to_string(), c.to_string(), d.to_string()))
            .collect();
        assert_eq!(got, want, "opt={opt}");
        for test in run.tests() {
            let name = text(test, "name");
            let file = text(test.get("span").unwrap(), "file");
            let source = if file == "main.ingot" { MAIN } else { SHAPES };
            // The span is the whole `test` item, keyword to closing brace.
            let item = covered(test.get("span").unwrap(), source);
            assert!(item.starts_with(&format!("test \"{name}\" {{")), "{item}");
            assert!(item.ends_with('}'), "{item}");
            // `ms` is a float: written with a decimal point.
            let ms = test.get("ms").expect("ms");
            let Json::Number(written) = ms else {
                panic!("ms is a number: {ms:?}");
            };
            assert!(
                written.contains('.') && ms.as_f64().unwrap() >= 0.0,
                "{written}"
            );
        }
        let summary = run.summary();
        assert_eq!(summary.get("ok"), Some(&Json::Bool(false)));
        assert_eq!(text(summary, "command"), "test");
        assert_eq!(int(summary, "protocol"), 1);
        assert_eq!(int(summary, "passed"), 2, "opt={opt}");
        assert_eq!(int(summary, "failed"), 7, "opt={opt}");
        assert!(summary.get("seed").is_some());
        assert!(summary.get("ms").is_some());
    }
}

#[test]
fn failed_tests_carry_the_error_of_their_own_try() {
    for opt in BOTH {
        let dir = fixture(&format!("failed-{opt}"));
        let run = ingot_test(&dir, &[], opt);
        // A `try` on `void ! E` and on `T ! E`, two error types in one package; a
        // struct with a private field prints `..` from another module and in full from
        // its own.
        let errors = [
            ("void result fails", "ParseErr.bad_digit(120)"),
            ("value result fails", "ParseErr.empty"),
            ("hidden field prints as two dots", "Shape.{ w: 1, .. }"),
            ("own view of a private field", "Shape.{ w: 1, h: 2 }"),
        ];
        for (name, error) in errors {
            let line = by_name(&run, name);
            assert_eq!(text(line, "status"), "failed", "{name} (opt={opt})");
            assert_eq!(text(line, "error"), error, "{name} (opt={opt})");
        }
    }
}

#[test]
fn simd_load_reports_the_original_index_and_length_without_overflow() {
    let dir = scratch("simd-bounds");
    write(&dir, "ingot.toml", "name = \"bounds\"\n");
    write(
        &dir,
        "main.ingot",
        r#"fn block(xs: []u8, i: i64) -> u8x16 {
    return @load(u8x16, xs, i);
}

fn tail(xs: []u8, i: i64) -> u8x16 {
    return @load_tail(u8x16, xs, i);
}

test "last full block" {
    let v = block("0123456789abcdefg", 1);
    @assert(v[0] == '1' && v[15] == 'g');
}
test "end of slice" { @assert(@reduce_or(tail("abc", 3)) == 0); }
test "tail negative" { _ = tail("abc", -1); }
test "tail past" { _ = tail("abc", 4); }
test "tail maximum" { _ = tail("abc", 9223372036854775807); }
test "one short" { _ = block("0123456789abcdefg", 2); }
test "empty" { _ = block("", 0); }
test "negative" { _ = block("0123456789abcdefg", -1); }
test "minimum" { _ = block("0123456789abcdefg", -9223372036854775808); }
test "maximum" { _ = block("0123456789abcdefg", 9223372036854775807); }
test "changed lane count" {
    var width = @lanes(u8x16);
    width -= 1;
    let xs = "0123456789abcde";
    if width <= xs.len {
        _ = @load(u8x16, xs, 0);
    }
}
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 2, "{}", run.stdout);
        for (name, index, len) in [
            ("tail negative", -1, 3),
            ("tail past", 4, 3),
            ("tail maximum", i64::MAX, 3),
            ("one short", 2, 17),
            ("empty", 0, 0),
            ("negative", -1, 17),
            ("minimum", i64::MIN, 17),
            ("maximum", i64::MAX, 17),
            ("changed lane count", 0, 15),
        ] {
            let line = by_name(&run, name);
            assert_eq!(text(line, "status"), "trapped", "{line:?}");
            let trap = line.get("trap").expect("trap details");
            assert_eq!(text(trap, "code"), "T14", "{name} (opt={opt})");
            assert_eq!(
                text(trap, "text"),
                format!("vector access at {index} out of bounds for length {len}")
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn simd_shift_checks_the_count_before_narrowing_it_to_the_lane_type() {
    let dir = scratch("simd-shift");
    write(&dir, "ingot.toml", "name = \"shifts\"\n");
    write(
        &dir,
        "main.ingot",
        r#"fn shift(n: i64) -> u8x16 {
    return @splat(u8x16, 1) << n;
}
fn unsigned_shift(n: u64) -> u8x16 {
    return @splat(u8x16, 1) >> n;
}
test "last bit" { @assert(@reduce_min(shift(7)) == 128); }
test "negative" { _ = shift(-1); }
test "width" { _ = shift(8); }
test "truncates to zero" { _ = shift(256); }
test "unsigned maximum" { _ = unsigned_shift(0xffff_ffff_ffff_ffff); }
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 1, "{}", run.stdout);
        for (name, count) in [
            ("negative", -1),
            ("width", 8),
            ("truncates to zero", 256),
            ("unsigned maximum", i128::from(u64::MAX)),
        ] {
            let line = by_name(&run, name);
            assert_eq!(text(line, "status"), "trapped", "{line:?}");
            let trap = line.get("trap").expect("trap details");
            assert_eq!(text(trap, "code"), "T06", "{name} (opt={opt})");
            assert_eq!(
                text(trap, "text"),
                format!("shift count {count} out of range for 8-bit value")
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dispatch_checks_the_whole_domain_and_each_buffer_at_the_call() {
    for executor in ["exec.seq", "exec.simd", "exec.par"] {
        check_dispatch_bounds(executor);
    }
}

fn check_dispatch_bounds(executor: &str) {
    let dir = scratch("dispatch-bounds");
    write(&dir, "ingot.toml", "name = \"coverage\"\n");
    let source = r#"import std.exec;

kernel fn copy(i: Idx, src: []i32, dst: []mut i32) {
    dst[i] = src[i];
}

fn run(lo: i64, hi: i64, n: i64, m: i64) {
    let xs = [4]i32.{ 1, 2, 3, 4 };
    var ys: [4]i32 = @zero;
    dispatch copy(&xs[..n], &mut ys[..m]) over lo..hi on EXECUTOR;
    @assert(ys[0] == 0 && ys[3] == 0);
}

test "empty" { run(0, 0, 0, 0); }
test "subrange" { run(1, 3, 3, 3); }
test "negative" { run(-1, 2, 4, 4); }
test "both negative" { run(-2, -1, 4, 4); }
test "reversed" { run(2, 1, 4, 4); }
test "excess" { run(0, 2147483648, 4, 4); }
test "extremes" { run(-9223372036854775808, 9223372036854775807, 4, 4); }
test "short input" { run(2, 4, 3, 4); }
test "short output" { run(1, 4, 4, 3); }
test "both short" { run(0, 4, 2, 1); }
test "empty past end" { run(3, 3, 2, 4); }

copy struct Sample {
    valid: bool,
    value: f64x4,
}

kernel fn totals(i: Idx, src: []Sample, unused: []mut boolx4) -> f64x4 reduce(+) {
    return src[i].value;
}

test "short unused mask buffer" {
    let data: [4]Sample = @zero;
    var flags: [2]boolx4 = @zero;
    _ = dispatch totals(&data[..], &mut flags[..]) over 3..3 on EXECUTOR;
}
"#
    .replace("EXECUTOR", executor);
    write(&dir, "main.ingot", &source);
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 2, "{}", run.stdout);
        for (name, lo, hi, len) in [
            ("negative", -1, 2, None),
            ("both negative", -2, -1, None),
            ("reversed", 2, 1, None),
            ("excess", 0, 2147483648, None),
            ("extremes", i64::MIN, i64::MAX, None),
            ("short input", 2, 4, Some(3)),
            ("short output", 1, 4, Some(3)),
            ("both short", 0, 4, Some(2)),
            ("empty past end", 3, 3, Some(2)),
            ("short unused mask buffer", 3, 3, Some(2)),
        ] {
            let line = by_name(&run, name);
            assert_eq!(text(line, "status"), "trapped", "{line:?}");
            let trap = line.get("trap").expect("trap details");
            assert_eq!(text(trap, "code"), "T16", "{executor} {name} (opt={opt})");
            let reason = match len {
                Some(n) => format!("exceeds a buffer of length {n}"),
                None => "is outside 0..2147483647".into(),
            };
            assert_eq!(
                text(trap, "text"),
                format!("dispatch range {lo}..{hi} {reason}")
            );
            let span = trap.get("span").expect("trap position");
            let call = if name == "short unused mask buffer" {
                "dispatch totals"
            } else {
                "dispatch copy"
            };
            assert_eq!(position(span, "start").2, source.find(call).unwrap());
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn mutable_slice_split_and_swap_trap_on_the_original_bounds() {
    let dir = scratch("mutable-slice-bounds");
    write(&dir, "ingot.toml", "name = \"bounds\"\n");
    write(
        &dir,
        "main.ingot",
        r#"fn split(mid: i64) {
    var a: [2]i64 = @zero;
    _ = (&mut a[..]).split_at_mut(mid);
}
fn exchange(i: i64, j: i64) {
    var a: [2]i64 = @zero;
    (&mut a[..]).swap(i, j);
}
test "negative" { split(-1); }
test "past end" { split(3); }
test "first invalid" { exchange(4, -1); }
test "second invalid" { exchange(1, 2); }
test "equal invalid" { exchange(2, 2); }
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert_eq!(run.tests().len(), 5, "{}", run.stdout);
        for (name, code, op) in [
            ("negative", "T02", "slice 0..-1"),
            ("past end", "T02", "slice 0..3"),
            ("first invalid", "T01", "index 4"),
            ("second invalid", "T01", "index 2"),
            ("equal invalid", "T01", "index 2"),
        ] {
            let case = by_name(&run, name);
            let trap = case.get("trap").expect("trap details");
            assert_eq!(text(trap, "code"), code, "{case:?}");
            assert_eq!(
                text(trap, "text"),
                format!("{op} out of bounds for length 2")
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn for_each_split_instances_run_inline_and_report_both_callers() {
    let dir = scratch("for-each");
    let src = include_str!("../../../conformance/concurrency/for_each.ingot");
    write(&dir, "for_each.ingot", src);

    for opt in BOTH {
        let mut build = command(&["build", "for_each.ingot", "-o", "run"], &dir);
        let mut cost = command(&["cost", "--json", "for_each.ingot"], &dir);
        if !opt {
            build.arg("--fast");
            cost.arg("--fast");
        }
        let out = build.output().unwrap();
        assert!(out.status.success(), "{out:?}");
        let out = Command::new(dir.join("run")).output().unwrap();
        assert!(out.status.success(), "{out:?}");

        // The two substitutions of the same library loop need different
        // runtime and callback instances, even though its CFG is shared.
        let ir = fs::read_to_string(dir.join("run.ll")).unwrap();
        for element in ["u8", "for_each.Record[]"] {
            let chunks = format!("std.par.Chunks[[{element}]]");
            let body = ir
                .split("\ndefine ")
                .find(|body| {
                    let header = body.lines().next().unwrap();
                    header.contains("std.par.for_each")
                        && !header.contains("{par for")
                        && header.contains(&chunks)
                })
                .expect("missing specialized for_each");
            assert!(body.contains("; par_for: inline"), "{body}");
            let dispatch = body
                .lines()
                .find(|line| line.contains("std.sys.rt.par_for_split"))
                .unwrap();
            assert!(dispatch.contains("std.par.for_each.{par for"), "{dispatch}");
            assert_eq!(dispatch.matches(&chunks).count(), 2, "{dispatch}");
        }
        assert!(!ir.contains(".par_for_pool"));

        // The wrapper's direct call has one route per instance. Both
        // closures capture atomics outside the worker data subset.
        let run = Run::of(&cost.output().unwrap(), true);
        assert_eq!(run.code, 0, "{} {}", run.stdout, run.stderr);
        let mut parks = Vec::new();
        for row in run.lines.iter().filter(|row| ty(row) == "cost") {
            let kind = text(row, "kind");
            assert_ne!(kind, "task_spawn");
            if kind == "park_point" {
                if text(row, "fn") == "for_each.visit" {
                    assert_eq!(text(row, "route"), "inline");
                    assert_eq!(text(row, "reason"), "unsupported_data");
                    let part = if parks.len() == 2 {
                        "u8"
                    } else {
                        "for_each.Record[]"
                    };
                    assert!(text(row, "symbol").contains(&format!("std.par.Chunks[[{part}]]")));
                } else {
                    assert!(row.get("route").is_none() && row.get("reason").is_none());
                }
                let call = covered(row.get("span").unwrap(), src);
                parks.push((text(row, "fn"), call));
            }
        }
        assert_eq!(parks.len(), 4, "{}", run.stdout);
        assert_eq!(parks[0].0, "for_each.main");
        assert!(parks[0].1.starts_with("visit(") && parks[0].1.contains("parts,"));
        assert_eq!(parks[1].0, "for_each.main");
        assert!(parks[1].1.starts_with("visit(") && parks[1].1.contains("&records"));
        assert_eq!(parks[2].0, "for_each.visit");
        assert_eq!(parks[2].1, "for_each(xs, f);");
        assert_eq!(parks[3], parks[2]);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn split_rejects_invalid_chunk_sizes_boundaries_and_iterator_lengths() {
    let dir = scratch("split-contract");
    write(&dir, "ingot.toml", "name = \"bad_split\"\n");
    write(
        &dir,
        "main.ingot",
        r#"import std.par.Split;
import std.par.enumerate;
import std.par.map_reduce;
import std.par.zip;

struct Bad {
    n: i64,
    remaining: i64,
}

impl Iter for Bad {
    type Item = i64;
    fn next(self: &mut Bad) -> ?i64 {
        if self.remaining > 0 {
            self.remaining -= 1;
            return .some(1);
        }
        return .none;
    }
}

impl Split for Bad {
    fn len(self: &Bad) -> i64 { return self.n; }
    fn split_at(self: Bad, mid: i64) -> (Bad, Bad) {
        return (self, Bad.{ n: 0, remaining: 0 });
    }
}

fn run(n: i64, remaining: i64) {
    let bad = Bad.{ n: n, remaining: remaining };
    par for _ in bad {}
}

fn reduce(n: i64, remaining: i64) {
    let bad = Bad.{ n: n, remaining: remaining };
    let map = fn [](v: i64) -> i64 { return v; };
    let add = fn [](a: i64, b: i64) -> i64 { return a + b; };
    _ = map_reduce(bad, 0, map, add);
}

test "zero width on empty input" { _ = "".chunks(0); }
test "negative width" { _ = "a".chunks(-1); }
test "negative split" { _ = "a".chunks(1).split_at(-1); }
test "split past last chunk" { _ = "abc".chunks(2).split_at(3); }
test "zero mutable width on empty input" {
    var data: [1]i64 = @zero;
    _ = (&mut data[..0]).chunks_mut(0);
}
test "negative mutable width" {
    var data: [1]i64 = @zero;
    _ = (&mut data[..]).chunks_mut(-1);
}
test "negative mutable split" {
    var data: [1]i64 = @zero;
    _ = (&mut data[..]).chunks_mut(1).split_at(-1);
}
test "split past remaining mutable chunks" {
    var data: [3]i64 = @zero;
    var chunks = (&mut data[..]).chunks_mut(2);
    _ = chunks.next();
    _ = chunks.split_at(2);
}
test "negative length" { run(-1, 0); }
test "invalid halves" { run(2, 0); }
test "early end" { run(1, 0); }
test "extra item" { run(0, 1); }
test "negative reduction length" { reduce(-1, 0); }
test "invalid reduction halves" { reduce(2, 0); }
test "false empty" { reduce(0, 1); }
test "missing leaf" { reduce(1, 0); }
test "extra leaf" { reduce(1, 2); }
test "negative zip split" { _ = zip("".chunks(1), "a".chunks(1)).split_at(-1); }
test "split past shorter remainder" {
    var pairs = zip("abc".chunks(1), "de".chunks(1));
    _ = pairs.next();
    _ = pairs.split_at(2);
}
test "negative zip length beside empty input" {
    _ = zip("".chunks(1), Bad.{ n: -1, remaining: 0 }).len();
}
test "missing first component" {
    var pairs = zip(Bad.{ n: 1, remaining: 0 }, "x".chunks(1));
    _ = pairs.next();
}
test "missing second component" {
    var pairs = zip("x".chunks(1), Bad.{ n: 1, remaining: 0 });
    _ = pairs.next();
}
test "negative enumeration split" { _ = enumerate("".chunks(1)).split_at(-1); }
test "split past enumerated remainder" {
    var numbered = enumerate("abc".chunks(2));
    _ = numbered.next();
    _ = numbered.split_at(2);
}
test "negative enumeration length" {
    _ = enumerate(Bad.{ n: -1, remaining: 0 }).len();
}
test "enumeration endpoint exceeds i64 maximum" {
    // Bad.next returns an item without decreasing the reported length.
    var numbered = enumerate(Bad.{ n: 9223372036854775807, remaining: 1 });
    _ = numbered.next();
    _ = numbered.len();
}
test "missing numbered item" {
    var numbered = enumerate(Bad.{ n: 1, remaining: 0 });
    _ = numbered.next();
}
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(run.tests().len(), 27, "{}", run.stdout);
        for case in run.tests() {
            assert_eq!(text(case, "status"), "trapped", "{case:?}");
            let trap = case.get("trap").expect("trap details");
            let code = match text(case, "name").as_str() {
                "false empty"
                | "missing leaf"
                | "extra leaf"
                | "missing first component"
                | "missing numbered item"
                | "missing second component" => "T09",
                _ => "T08",
            };
            assert_eq!(text(trap, "code"), code, "{case:?}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_trap_names_its_code_text_and_position() {
    for opt in BOTH {
        let dir = fixture(&format!("trap-{opt}"));
        let run = ingot_test(&dir, &[], opt);
        let line = by_name(&run, "index traps");
        assert_eq!(text(line, "status"), "trapped");
        let trap = line.get("trap").expect("a trap");
        assert_eq!(text(trap, "code"), "T01");
        assert_eq!(text(trap, "text"), "index 5 out of bounds for length 3");
        let span = trap.get("span").expect("a span");
        assert_eq!(text(span, "file"), "main.ingot");
        // The line names a position and nothing more: the span is empty, and its
        // start is the byte `a[i]` begins at.
        let (line_no, col, start) = position(span, "start");
        let (_, _, end) = position(span, "end");
        assert_eq!(start, end);
        assert!(MAIN[start..].starts_with("a[i]"), "{:?}", &MAIN[start..]);
        let want_line = MAIN.lines().position(|l| l.contains("_ = a[i];")).unwrap() + 1;
        assert_eq!(line_no as usize, want_line);
        assert_eq!(
            col as usize,
            MAIN.lines()
                .nth(want_line - 1)
                .unwrap()
                .find("a[i]")
                .unwrap()
                + 1
        );
        // The trap is the ordinary trap path: it has a seed like every failure.
        assert!(line.get("seed").is_some());
    }
}

#[test]
fn a_process_that_ends_another_way_is_crashed() {
    for opt in BOTH {
        let dir = fixture(&format!("crash-{opt}"));
        let run = ingot_test(&dir, &[], opt);
        let exited = by_name(&run, "exits with 7");
        assert_eq!(text(exited, "status"), "crashed");
        assert_eq!(int(exited, "exit"), 7);
        assert!(exited.get("signal").is_none());
        // `abort` ends the process with SIGABRT.
        let aborted = by_name(&run, "aborts");
        assert_eq!(text(aborted, "status"), "crashed");
        assert_eq!(int(aborted, "signal"), 6);
        assert!(aborted.get("exit").is_none());
    }
}

#[test]
fn both_pipelines_report_the_same_results() {
    let dir = fixture("same");
    let strip = |run: &Run| -> Vec<String> {
        run.tests()
            .iter()
            .map(|t| {
                // Everything but the timing and the drawn seed.
                let Json::Object(members) = t else { panic!() };
                let kept: Vec<(String, Json)> = members
                    .iter()
                    .filter(|(k, _)| k != "ms" && k != "seed")
                    .cloned()
                    .collect();
                Json::Object(kept).to_text()
            })
            .collect()
    };
    let fast = ingot_test(&dir, &[], false);
    let optimized = ingot_test(&dir, &[], true);
    assert_eq!(strip(&fast), strip(&optimized));
}

#[test]
fn the_filter_keeps_the_tests_whose_name_contains_it() {
    for opt in BOTH {
        let dir = fixture(&format!("filter-{opt}"));
        let run = ingot_test(&dir, &["--filter", "result fails"], opt);
        assert_eq!(
            run.names(),
            ["void result fails", "value result fails"],
            "opt={opt}"
        );
        let summary = run.summary();
        assert_eq!(int(summary, "passed"), 0);
        assert_eq!(int(summary, "failed"), 2);
        // Tests that were not selected print nothing and are not counted.
        let run = ingot_test(&dir, &["--filter", "shapes pass"], opt);
        assert_eq!(run.names(), ["shapes pass"]);
        assert_eq!(run.code, 0);
        assert_eq!(int(run.summary(), "passed"), 1);
        assert_eq!(int(run.summary(), "failed"), 0);
        assert_eq!(run.summary().get("ok"), Some(&Json::Bool(true)));
        let run = ingot_test(&dir, &["--filter", "no such test"], opt);
        assert!(run.names().is_empty());
        assert_eq!(run.code, 0);
        assert_eq!(int(run.summary(), "passed"), 0);
    }
}

#[test]
fn the_seed_is_reported_on_failures_and_in_the_summary() {
    let dir = fixture("seed");
    let run = ingot_test(&dir, &["--seed", "7731"], false);
    for test in run.tests() {
        match text(test, "status").as_str() {
            "ok" => assert!(test.get("seed").is_none(), "{test:?}"),
            _ => assert_eq!(int(test, "seed"), 7731, "{test:?}"),
        }
    }
    assert_eq!(int(run.summary(), "seed"), 7731);
    // Without `--seed` one is drawn per run: the same on every line of the run.
    let run = ingot_test(&dir, &[], true);
    let seed = int(run.summary(), "seed");
    for test in run.tests() {
        match text(test, "status").as_str() {
            "ok" => assert!(test.get("seed").is_none(), "{test:?}"),
            _ => assert_eq!(int(test, "seed"), seed, "{test:?}"),
        }
    }
}

#[test]
fn select_replays_the_same_ready_arms_in_both_pipelines() {
    let dir = scratch("select-seed");
    write(&dir, "ingot.toml", "name = \"choices\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.sync.Atomic;
import std.task.Wait;
import std.task.WaitCx;

static commits: Atomic[i64] = Atomic[i64].init(0);

struct Source {}
struct Op { id: i64 }
impl Wait for Op {
    type Output = i64;
    fn poll(self: &mut Op, cx: &mut WaitCx) -> ?i64 {
        _ = commits.add(1, .relaxed);
        return .some(self.id);
    }
}
impl Source {
    waitable fn get(self: &Source, id: i64) -> i64 {
        return Op.{ id: id };
    }
}

// Send the entire trace through the test protocol's error field.
fn trace() -> void ! i64 {
    let s = Source.{};
    var bits: i64 = 0;
    for i in 0..48 {
        select {
            x = s.get(0) => { bits = bits * 2 + x; }
            y = s.get(1) => { bits = bits * 2 + y; }
        }
        @assert(commits.load(.relaxed) == i + 1);
    }
    fail bits;
}

test "trace" { try trace(); }
"#,
    );
    let trace = |seed: &str, opt| {
        let run = ingot_test(&dir, &["--seed", seed], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        let cases = run.tests();
        assert_eq!(cases.len(), 1, "{}", run.stdout);
        assert_eq!(text(cases[0], "status"), "failed", "{}", run.stdout);
        let bits = text(cases[0], "error").parse::<u64>().unwrap();
        assert!(bits > 0 && bits < (1 << 48) - 1);
        bits
    };
    let first = trace("0", false);
    assert_eq!(first, trace("0", true));
    // Identical low 32 bits must not collapse distinct 64-bit seeds.
    let second = trace("4294967296", false);
    assert_ne!(first, second);
    assert_eq!(second, trace("4294967296", true));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn scheduler_seed_replays_spawn_yield_and_join_in_both_pipelines() {
    let dir = scratch("schedule");
    write(&dir, "ingot.toml", "name = \"schedule\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.sync.Atomic;
import std.task;

static digits: Atomic[i64] = Atomic[i64].init(0);

// Only the cooperative worker writes this trace. No switch between
// computing and recording a digit.
fn mark(id: i64) {
    digits.store(digits.load(.relaxed) * 10 + id, .relaxed);
}

fn child(id: i64) -> i64 {
    for _ in 0..3 {
        mark(id);
        task.yield();
    }
    return id;
}

fn trace() -> void ! i64 {
    scope s {
        let a = spawn child(1) in s;
        mark(5);
        let b = spawn child(2) in s;
        let c = spawn child(3) in s;
        let d = spawn child(4) in s;
        task.yield();
        @assert(a.join() == 1);
        mark(6);
        @assert(b.join() == 2);
        @assert(c.join() == 3);
        @assert(d.join() == 4);
    }
    fail digits.load(.relaxed);
}

test "schedule trace" { try trace(); }
"#,
    );
    let trace = |args: &[&str], opt| {
        let run = ingot_test(&dir, args, opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        let cases = run.tests();
        assert_eq!(cases.len(), 1, "{}", run.stdout);
        assert_eq!(text(cases[0], "status"), "failed", "{}", run.stdout);
        let order = text(cases[0], "error");
        let mut digits = order.as_bytes().to_vec();
        digits.sort_unstable();
        assert_eq!(digits, b"11122233344456");
        assert!(order.rfind('1') < order.find('6'), "{order}");
        (int(cases[0], "seed").to_string(), order)
    };
    let (drawn, original) = trace(&[], false);
    assert_eq!(original, trace(&["--seed", &drawn], true).1);
    let mut traces = std::collections::BTreeSet::new();
    for seed in ["0", "4294967296", "17", "42"] {
        let args = ["--seed", seed];
        let order = trace(&args, false).1;
        assert_eq!(order, trace(&args, true).1, "seed {seed}");
        traces.insert(order);
    }
    assert!(traces.len() > 1, "{traces:?}");
    // The child and the parent must each be able to win the first spawn.
    assert!(traces.iter().any(|t| t.starts_with('1')), "{traces:?}");
    assert!(traces.iter().any(|t| t.starts_with('5')), "{traces:?}");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn task_stack_budget_applies_to_cached_stacks_recursion_and_large_frames() {
    let dir = scratch("task-stack");
    write(
        &dir,
        "main.ingot",
        concat!(
            include_str!("../../../conformance/concurrency/stack_exhausted.ingot"),
            r#"
noinline fn recurse(n: i64) -> i64 {
    var bytes: [4096]u8 = @zero;
    _ = touch(&mut bytes[..], n);
    if n == 0 {
        return bytes[0] as i64;
    }
    let count = recurse(n - 1);
    return count + (bytes[n] as i64);
}

test "recycle before recursion" {
    scope s {
        for _ in 0..40 {
            let child = spawn recurse(2) in s;
            @assert(child.join() == 126);
        }
        let deep = spawn recurse(100) in s;
        @assert(deep.join() == 4242);
    }
}

test "single large frame" {
    scope s {
        let child = spawn large(1) in s;
        @assert(child.join() == 0);
    }
}
"#,
        ),
    );
    for (size, exhausted) in [("128KiB", true), ("4MiB", false)] {
        write(
            &dir,
            "ingot.toml",
            &format!("name = \"stacks\"\n[runtime]\ntask_stack = \"{size}\"\n"),
        );
        for opt in BOTH {
            let run = ingot_test(&dir, &[], opt);
            assert_eq!(
                run.code,
                i32::from(exhausted),
                "{}{}",
                run.stdout,
                run.stderr
            );
            let cases = run.tests();
            assert_eq!(cases.len(), 2, "{}", run.stdout);
            for case in cases {
                if exhausted {
                    assert_eq!(text(case, "status"), "trapped", "{}", run.stdout);
                    assert_eq!(text(case.get("trap").unwrap(), "code"), "T11");
                } else {
                    assert_eq!(text(case, "status"), "ok", "{}", run.stdout);
                }
            }
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn manual_timer_deadlock_and_stepped_select_in_both_pipelines() {
    let dir = scratch("manual-timer");
    write(&dir, "ingot.toml", "name = \"timer_client\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.task;
import std.testing.ManualClock;
import std.time.Duration;

fn step(control: &ManualClock) {
    // Spawn can pick the child first. Give the parent its turn to register.
    task.yield();
    control.step(Duration.from_nanos(7000000));
}

test "select the earlier timer" {
    let t = @test_env();
    let clock = t.env.clock;
    let start = clock.monotonic();
    for _ in 0..16 {
        scope s {
            spawn step(t.clock) in s;
            select {
                _ = try clock.after_ms(60000) => { @panic("late winner"); }
                _ = try clock.after_ms(7) => {}
            }
        }
    }
    @assert(clock.monotonic().duration_since(start).as_millis() == 112);
}

test "manual time cannot advance by itself" {
    try @test_env().env.clock.after_ms(1);
}
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &["--seed", "76"], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        let cases = run.tests();
        assert_eq!(cases.len(), 2, "{}", run.stdout);
        assert_eq!(text(cases[0], "status"), "ok", "{}", run.stdout);
        assert_eq!(text(cases[1], "status"), "trapped", "{}", run.stdout);
        assert_eq!(text(cases[1].get("trap").unwrap(), "code"), "T13");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn task_wait_loses_to_timer_then_observes_canceled_child_in_both_pipelines() {
    let dir = scratch("task-wait");
    write(&dir, "ingot.toml", "name = \"wait_client\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.sync.Chan;
import std.mem.Heap;
import std.task;
import std.testing.ManualClock;
import std.time.Duration;

type Gate = Chan[i64, Heap];

fn pending(gate: &Gate, clock: &ManualClock, value: i64) -> i64 {
    task.yield();
    clock.step(Duration.from_nanos(1000000));
    match gate.recv() {
        .err(.canceled) => { return value; }
        else => { @panic("expected cancellation"); }
    }
}

test "only joining takes the canceled child's result" {
    let t = @test_env();
    let gate = try Gate.init(t.env.heap, 1);
    defer { gate.deinit(); }
    for i in 0..128 {
        scope s {
            let child = spawn pending(&gate, t.clock, i) in s;
            select {
                _ = child.wait() => { @panic("early completion"); }
                msg = gate.recv() => { _ = msg catch _ => -1; @panic("empty queue"); }
                timer = t.env.clock.after_ms(1) => {
                    _ = timer catch _ => { @panic("unexpected cancellation"); };
                    s.cancel();
                }
            }
            child.wait();
            select {
                _ = child.wait() => { @assert(child.join() == i); }
                else => { @panic("lost completion"); }
            }
        }
    }
}
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &["--seed", "173"], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 1);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_seed_that_is_not_a_number_is_a_named_failure() {
    let dir = fixture("badseed");
    let output = command(&["test", "--json", "--seed", "soon"], &dir)
        .output()
        .unwrap();
    let run = Run::of(&output, true);
    assert_eq!(run.code, 2);
    assert_eq!(ty(&run.lines[0]), "error");
    assert_eq!(run.summary().get("ok"), Some(&Json::Bool(false)));
}

// -------------------------------------------------------------------- the temporary directory

#[cfg(unix)]
#[test]
fn fs_uses_the_test_directory_and_rejects_symlinks_at_any_depth() {
    use std::os::unix::fs::symlink;

    let dir = scratch("rooted");
    write(&dir, "ingot.toml", "name = \"rooted\"\n");
    write(&dir, "outside", "ambient");
    let root = dir.join("root");
    write(&root, "sub/input", "inside");
    symlink("root", dir.join("root-link")).unwrap();
    symlink("../outside", root.join("leaf")).unwrap();
    symlink("..", root.join("via")).unwrap();
    symlink("sub/input", root.join("alias")).unwrap();
    write(&dir, "main.ingot", include_str!("data/rooted.ingot"));
    for opt in BOTH {
        let run = ingot_test(&dir, &["--filter", "empty root"], opt);
        assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
        assert_eq!(run.tests().len(), 1);
        // Supply a prepared root through the same entry point as the harness.
        let run_with_root = |path: &Path| {
            Command::new(dir.join("target/ingot/rooted-test"))
                .current_dir(&dir)
                .arg("1")
                .arg(path)
                .output()
                .unwrap()
        };
        let output = run_with_root(&root);
        assert!(output.status.success(), "{output:?}");
        assert_eq!(fs::read(root.join("sub/output")).unwrap(), b"rooted");
        assert_eq!(fs::read(dir.join("outside")).unwrap(), b"ambient");
        assert!(!dir.join("sub/output").exists());
        for invalid in ["missing", "outside", "root-link"] {
            let output = run_with_root(&dir.join(invalid));
            assert_eq!(output.status.code(), Some(2), "{output:?}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[cfg(unix)]
#[test]
fn metadata_classifies_without_opening_the_leaf() {
    use std::os::unix::fs::{PermissionsExt, symlink};

    let dir = scratch("metadata");
    write(&dir, "ingot.toml", "name = \"metadata\"\n");
    write(&dir, "main.ingot", include_str!("data/metadata.ingot"));
    write(&dir, "tree/empty", "");
    write(&dir, "tree/sub/raw", "abc");
    let tree = dir.join("tree");
    #[cfg(target_os = "linux")]
    let sample = {
        use std::os::unix::ffi::OsStrExt;
        let path = tree.join(std::ffi::OsStr::from_bytes(b"sub/\xff"));
        fs::write(&path, b"abc").unwrap();
        path
    };
    #[cfg(not(target_os = "linux"))]
    let sample = tree.join("sub/raw");
    let large = fs::File::create(tree.join("large")).unwrap();
    large.set_len((1 << 32) + 13).unwrap();
    large
        .set_permissions(fs::Permissions::from_mode(0o000))
        .unwrap();
    drop(large);
    symlink("tree", dir.join("tree-link")).unwrap();
    symlink("sub", tree.join("via")).unwrap();
    symlink("../large", tree.join("sub/link")).unwrap();
    symlink("missing", tree.join("broken")).unwrap();
    assert!(
        Command::new("mkfifo")
            .arg(tree.join("fifo"))
            .status()
            .unwrap()
            .success()
    );
    let exe = dir.join("probe");
    for opt in BOTH {
        let mut build = command(&["build"], &dir);
        if !opt {
            build.arg("--fast");
        }
        let out = build.arg("-o").arg(&exe).output().unwrap();
        assert!(out.status.success(), "{out:?}");
        // Bound the wait if a regression opens the FIFO for reading.
        let out = run_workers(Command::new(&exe).current_dir(&dir).arg(&sample), "1");
        assert!(out.status.success(), "{out:?}");
    }
    fs::remove_dir_all(dir).unwrap();
}

const TMPDIRS: &str = r#"import std.testing;

extern "c" {
    fn _exit(status: i32) -> never;
    fn access(path: *u8, mode: i32) -> i32;
    fn chdir(path: *u8) -> i32;
    fn mkdir(path: *u8, mode: i32) -> i32;
    fn write(fd: i32, buf: *u8, n: i64) -> i64;
}

// The directory exists while the test runs, and it can hold something.
fn use_dir(t: &testing.TestEnv) -> void {
    let dir: *u8 = t.dir.ptr;
    let name: []u8 = "inner\0";
    let inner: *u8 = name.ptr;
    unsafe("libc calls on a NUL-terminated path from argv and on a literal") {
        @assert(access(dir, 0) == 0);
        @assert(chdir(dir) == 0);
        @assert(mkdir(inner, 493) == 0);
    }
}

// Tell the harness where the directory is.
fn say_dir(t: &testing.TestEnv) -> void {
    let dir: *u8 = t.dir.ptr;
    unsafe("write to standard output") {
        _ = write(1, dir, t.dir.len);
    }
}

fn boom() -> void ! i64 {
    fail 3;
}

test "passes" {
    use_dir(@test_env());
}

test "fails" {
    use_dir(@test_env());
    say_dir(@test_env());
    try boom();
}

test "traps" {
    use_dir(@test_env());
    var i: i64 = 0;
    i += 1;
    @assert(i == 0);
}

test "crashes" {
    use_dir(@test_env());
    unsafe("leaves the process") {
        _exit(3);
    }
}
"#;

fn entries(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

#[test]
fn the_harness_makes_the_directory_before_and_removes_it_after_every_outcome() {
    for opt in BOTH {
        let dir = scratch(&format!("tmpdir-{opt}"));
        write(&dir, "ingot.toml", "name = \"tmpdirs\"\n");
        write(&dir, "main.ingot", TMPDIRS);
        // The harness makes the directories under the system temporary directory;
        // give it one of its own to look at.
        let tmp = dir.join("tmp");
        fs::create_dir_all(&tmp).unwrap();
        let mut args = vec!["test"];
        if opt {
            args.push("--opt");
        }
        let output = command(&args, &dir).env("TMPDIR", &tmp).output().unwrap();
        let run = Run::of(&output, false);
        // The text form: a line per test, the output of those that did not pass, a
        // summary.
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert!(run.stdout.contains("tmpdirs passes: ok"), "{}", run.stdout);
        assert!(
            run.stdout.contains("tmpdirs fails: FAILED  error: 3"),
            "{}",
            run.stdout
        );
        assert!(
            run.stdout.contains("tmpdirs traps: TRAPPED T08"),
            "{}",
            run.stdout
        );
        assert!(
            run.stdout.contains("tmpdirs crashes: CRASHED exit 3"),
            "{}",
            run.stdout
        );
        assert!(run.stdout.contains("stderr: error: 3"), "{}", run.stdout);
        assert!(
            run.stdout.contains("1 passed, 3 failed (seed "),
            "{}",
            run.stdout
        );
        // The directory the failing test reported was under the temporary directory,
        // existed while the test ran (its `access` and `mkdir` succeeded, so `passes`
        // is ok), and is gone now, `inner` and all, for every outcome.
        let reported = run
            .stdout
            .lines()
            .find_map(|l| l.trim().strip_prefix("stdout: "))
            .expect("the failing test printed its directory")
            .to_string();
        let reported = PathBuf::from(reported);
        let parent = reported.parent().unwrap().canonicalize().unwrap();
        assert_eq!(parent, tmp.canonicalize().unwrap());
        assert!(!reported.exists());
        let left: Vec<String> = entries(&tmp)
            .into_iter()
            .filter(|n| n.starts_with("ingot-test-"))
            .collect();
        assert!(left.is_empty(), "left behind: {left:?}");
    }
}

// ------------------------------------------------------------------ one file

#[test]
fn a_file_with_no_manifest_is_a_package_of_its_own() {
    for opt in BOTH {
        let dir = scratch(&format!("solo-{opt}"));
        write(
            &dir,
            "solo.ingot",
            "test \"solo works\" {\n    @assert(2 > 1);\n}\n\ntest \"solo fails\" {\n    @assert(2 < 1);\n}\n",
        );
        let run = ingot_test(&dir, &["solo.ingot"], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert_eq!(run.names(), ["solo works", "solo fails"]);
        let ok = by_name(&run, "solo works");
        assert_eq!(text(ok, "status"), "ok");
        // Paths are bare file names.
        assert_eq!(text(ok.get("span").unwrap(), "file"), "solo.ingot");
        // The package is named after the file's stem (tools.md section 1).
        assert_eq!(text(ok, "module"), "solo");
        let failed = by_name(&run, "solo fails");
        assert_eq!(text(failed, "status"), "trapped");
        assert_eq!(
            text(failed.get("trap").unwrap(), "text"),
            "assertion failed: 2 < 1"
        );
        assert_eq!(int(run.summary(), "passed"), 1);
        assert_eq!(int(run.summary(), "failed"), 1);
    }
}

#[test]
fn a_file_of_a_package_runs_only_the_tests_of_its_module() {
    for opt in BOTH {
        let dir = fixture(&format!("file-{opt}"));
        let run = ingot_test(&dir, &["shapes.ingot"], opt);
        assert_eq!(
            run.names(),
            ["own view of a private field", "shapes pass"],
            "opt={opt}"
        );
        for test in run.tests() {
            assert_eq!(text(test, "module"), "pkg.shapes");
            assert_eq!(text(test.get("span").unwrap(), "file"), "shapes.ingot");
        }
        assert_eq!(int(run.summary(), "passed"), 1);
        assert_eq!(int(run.summary(), "failed"), 1);
        // From another directory, by path.
        let elsewhere = scratch(&format!("file-elsewhere-{opt}"));
        let path = dir.join("main.ingot");
        let run = ingot_test(
            &elsewhere,
            &[path.to_str().unwrap(), "--filter", "env"],
            opt,
        );
        assert_eq!(run.names(), ["passes and sees its environment"]);
        assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
    }
}

// ------------------------------------------------------------------ build outcomes

#[test]
fn a_build_error_prints_diagnostics_runs_nothing_and_exits_1() {
    for opt in BOTH {
        let dir = scratch(&format!("broken-{opt}"));
        write(&dir, "ingot.toml", "name = \"broken\"\n");
        write(
            &dir,
            "main.ingot",
            "test \"never runs\" {\n    let x: bool = 1;\n    _ = x;\n}\n\ntest \"neither\" {\n    @assert(true);\n}\n",
        );
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert!(run.tests().is_empty());
        assert_eq!(ty(&run.lines[0]), "diagnostic");
        let summary = run.summary();
        assert_eq!(summary.get("ok"), Some(&Json::Bool(false)));
        assert_eq!(int(summary, "errors"), 1);
        assert_eq!(int(summary, "passed"), 0);
        assert_eq!(int(summary, "failed"), 0);
        // No executable was made.
        assert!(!dir.join("target/ingot/broken-test").exists());
        // The text form prints the diagnostic as `check` does, and no test line.
        let output = command(&["test"], &dir).output().unwrap();
        let text_run = Run::of(&output, false);
        assert_eq!(text_run.code, 1);
        assert!(
            text_run.stdout.contains("main.ingot:2:"),
            "{}",
            text_run.stdout
        );
        assert!(
            !text_run.stdout.contains("never runs"),
            "{}",
            text_run.stdout
        );
    }
}

#[test]
fn a_file_whose_package_has_errors_elsewhere_prints_them_and_runs_nothing() {
    // `ingot test FILE` builds the package, so an error in another file stops it and
    // is printed, unlike `check FILE` (tools.md section 1). Before, the other file's
    // diagnostics were dropped and the build reached the back end: an internal error.
    let dir = scratch("elsewhere-broken");
    write(&dir, "ingot.toml", "name = \"pr\"\n");
    write(
        &dir,
        "main.ingot",
        "import pr.other;\n\ntest \"reaches the broken file\" {\n    @assert(other.broken() == 1);\n}\n",
    );
    write(
        &dir,
        "other.ingot",
        "pub fn broken() -> i64 {\n    return true;\n}\n",
    );
    let run = ingot_test(&dir, &["main.ingot"], false);
    assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
    assert!(run.tests().is_empty());
    assert_eq!(ty(&run.lines[0]), "diagnostic");
    assert_eq!(
        text(run.lines[0].get("span").unwrap(), "file"),
        "other.ingot"
    );
    assert_eq!(int(run.summary(), "errors"), 1);
    // `check` of the same file still reports only that file.
    let output = command(&["check", "--json", "main.ingot"], &dir)
        .output()
        .unwrap();
    let check = Run::of(&output, true);
    assert_eq!(check.code, 0, "{}", check.stdout);
}

#[test]
fn formatting_bool_width_and_a_mask_in_a_test_error() {
    let dir = scratch("bool-width");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
fn fail_mask() -> void ! boolx4 {
    let x = @bits(i32x4, [4]i32.{ -1, 0, 1, 2 });
    fail x > @splat(i32x4, 0);
}

test "bool width" {
    @debug("[{:8}]\n", true);
    try fail_mask();
}
"#,
    );
    for opt in BOTH {
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert_eq!(
            text(by_name(&run, "bool width"), "error"),
            "boolx4.{ false, false, true, true }"
        );
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_package_with_no_tests_succeeds_with_none() {
    let dir = scratch("none");
    write(&dir, "ingot.toml", "name = \"none\"\n");
    write(
        &dir,
        "main.ingot",
        "import std.Env;\n\npub fn main(env: &Env) -> void {\n    _ = env;\n}\n",
    );
    let run = ingot_test(&dir, &[], false);
    assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
    assert!(run.tests().is_empty());
    let summary = run.summary();
    assert_eq!(summary.get("ok"), Some(&Json::Bool(true)));
    assert_eq!(int(summary, "passed"), 0);
    assert_eq!(int(summary, "failed"), 0);
}

#[test]
fn the_standard_library_tests_pass_under_both_pipelines() {
    let std = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../std");
    for opt in BOTH {
        let run = ingot_test(&std, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(
            run.summary().get("ok"),
            Some(&Json::Bool(true)),
            "opt={opt}"
        );
        assert_eq!(int(run.summary(), "failed"), 0, "opt={opt}");
        assert!(int(run.summary(), "passed") > 0, "opt={opt}");
        assert!(!run.tests().is_empty(), "opt={opt}");
    }
}

#[test]
fn the_json_package_runs_its_ownership_and_conversion_tests_in_both_pipelines() {
    let package = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../packages/json");
    for opt in BOTH {
        let run = ingot_test(&package, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        // The seven suites previously ran together in the example's main.
        // An empty package or undiscovered test module also exits successfully.
        assert!(int(run.summary(), "passed") >= 7, "{}", run.stdout);
        assert_eq!(int(run.summary(), "failed"), 0, "{}", run.stdout);
    }
}

#[test]
fn linefreq_runs_its_table_and_stream_tests_in_both_pipelines() {
    let package = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../packages/linefreq");
    for opt in BOTH {
        let run = ingot_test(&package, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        // Five table tests and four streaming tests span the root and
        // tests modules. A missing module can still produce a zero exit.
        assert!(int(run.summary(), "passed") >= 9, "{}", run.stdout);
        assert_eq!(int(run.summary(), "failed"), 0, "{}", run.stdout);
    }
}

#[test]
fn linefreq_cli_tests_counting_errors_in_both_pipelines() {
    // Exercise overflow and allocation errors without exhausting the host.
    let app = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../examples/linefreq");
    for opt in BOTH {
        let run = ingot_test(&app, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert!(int(run.summary(), "passed") > 0, "{}", run.stdout);
    }
}

#[test]
fn pcmstat_runs_its_stream_and_simd_tests_in_both_pipelines() {
    let package = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../packages/pcmstat");
    for opt in BOTH {
        let run = ingot_test(&package, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        // Three arithmetic tests in the root and five in the stream module.
        assert!(int(run.summary(), "passed") >= 8, "{}", run.stdout);
        assert_eq!(int(run.summary(), "failed"), 0, "{}", run.stdout);
    }
}

#[test]
fn pcmstat_cli_tests_the_overflow_diagnostic_in_both_pipelines() {
    // Reaching the u64 limit via stdin would require 32 EiB of PCM.
    let app = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../examples/pcmstat");
    for opt in BOTH {
        let run = ingot_test(&app, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert!(int(run.summary(), "passed") > 0, "{}", run.stdout);
    }
}

fn check_package_tests(sources: &[(&str, i64)]) {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    for &(source, minimum) in sources {
        for opt in BOTH {
            let run = ingot_test(&root.join(source), &[], opt);
            assert_eq!(
                run.code, 0,
                "{source} opt={opt}: {}{}",
                run.stdout, run.stderr
            );
            assert!(int(run.summary(), "passed") >= minimum, "{}", run.stdout);
            assert_eq!(int(run.summary(), "failed"), 0, "{}", run.stdout);
        }
    }
}

#[test]
fn idu_runs_its_library_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/idu", 7), ("examples/idu", 2)]);
}

#[test]
fn iserve_runs_its_library_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/iserve", 5), ("examples/iserve", 3)]);
}

#[test]
fn ifetch_runs_its_library_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/ifetch", 7), ("examples/ifetch", 4)]);
}

#[test]
fn iechod_runs_its_session_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/iechod", 4), ("examples/iechod", 3)]);
}

#[test]
fn iwc_runs_its_counting_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/iwc", 6), ("examples/iwc", 4)]);
}

#[test]
fn nbody_runs_its_simulation_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/nbody", 4), ("examples/nbody", 3)]);
}

#[test]
fn mandel_runs_its_render_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/mandel", 4), ("examples/mandel", 3)]);
}

#[test]
fn ipalette_runs_its_stream_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/ipalette", 22), ("examples/ipalette", 6)]);
}

#[test]
fn pgmblur_runs_its_stream_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/pgmblur", 7), ("examples/pgmblur", 2)]);
}

#[test]
fn bytehist_runs_its_counting_merge_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/bytehist", 7), ("examples/bytehist", 2)]);
}

#[test]
fn b64_runs_its_codec_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/base64", 5), ("examples/b64", 6)]);
}

#[test]
fn hexview_runs_its_renderer_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/hexview", 7), ("examples/hexview", 2)]);
}

#[test]
fn itee_runs_its_transfer_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/itee", 6), ("examples/itee", 2)]);
}

#[test]
fn isort_runs_its_line_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/isort", 6), ("examples/isort", 3)]);
}

#[test]
fn ijoin_runs_its_index_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/ijoin", 9), ("examples/ijoin", 3)]);
}

#[test]
fn ifollow_runs_its_follower_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/ifollow", 5), ("examples/ifollow", 3)]);
}

#[test]
fn jsonlcheck_runs_its_validation_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/jsonlcheck", 7), ("examples/jsonlcheck", 3)]);
}

#[test]
fn igrep_runs_its_matcher_and_cli_tests_in_both_pipelines() {
    check_package_tests(&[("packages/igrep", 4), ("examples/igrep", 4)]);
}

#[test]
fn the_tests_of_a_dependency_are_not_built_or_run() {
    for opt in BOTH {
        let dir = scratch(&format!("dep-{opt}"));
        write(
            &dir,
            "ingot.toml",
            "name = \"app\"\n\n[deps]\nlib = { path = \"lib\" }\n",
        );
        write(
            &dir,
            "main.ingot",
            "import lib;\n\ntest \"uses the dependency\" {\n    @assert(lib.twice(3) == 6);\n}\n",
        );
        write(&dir, "lib/ingot.toml", "name = \"lib\"\n");
        write(
            &dir,
            "lib/main.ingot",
            "pub fn twice(x: i64) -> i64 {\n    return x * 2;\n}\n\ntest \"the dependency's own test\" {\n    @assert(false);\n}\n",
        );
        let run = ingot_test(&dir, &[], opt);
        assert_eq!(run.code, 0, "opt={opt}: {}{}", run.stdout, run.stderr);
        assert_eq!(run.names(), ["uses the dependency"]);
        assert_eq!(int(run.summary(), "passed"), 1);
        assert_eq!(int(run.summary(), "failed"), 0);
        // Not built either: the dependency's test is in no object of the executable.
        let ir = fs::read_to_string(dir.join("target/ingot/app-test.ll")).unwrap();
        assert!(
            !ir.contains("dependency's own test"),
            "the test was compiled"
        );
    }
}

#[test]
fn formatting_snapshots_arguments_and_writes_exact_bytes() {
    let dir = scratch("format");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.io.Writer;
import std.io.WriteErr;

fn writer(w: &Writer) -> &Writer from w {
    @debug("first");
    return w;
}

fn next(n: &mut i64) -> i64 {
    n.* += 1;
    @debug(":{}", n.*);
    return n.*;
}

pub fn main(env: &Env) -> void ! WriteErr {
    var n: i64 = 0;
    try @format(writer(env.stderr), ("={{ {:02} {:>2} {:<2} }}"), n, next(&mut n), next(&mut n));
    @assert(n == 2);
    let max: u64 = 18446744073709551615;
    let min: i8 = -128;
    var buf = [2]u8.{ 'x', 'y' };
    let s = &mut buf[..];
    try @format(env.stdout, "{{{} {} {} {} {}}}\n", s, min, max, -9223372036854775808, "hi\0");
    s[1] = 'z';
    @debug("!{}", s);
}

test "test streams" {
    let env = @test_env().env;
    try env.stdout.write_all("one");
    try @format(env.stderr, "two");
    @debug(":{}\n", 3);
    @assert(false);
}
"#,
    );
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let build = command(args, &dir).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(dir.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(
            run.stdout,
            b"{xy -128 18446744073709551615 -9223372036854775808 hi\0}\n"
        );
        assert_eq!(run.stderr, b"first:1:2={ 00  1 2  }!xz");
        let ir = fs::read_to_string(dir.join("target/ingot/prog.ll")).unwrap();
        assert!(!ir.contains("std.sys.rt.format_float"));

        // The test harness shows the two captured streams on failure.
        let args = if fast {
            &["test"][..]
        } else {
            &["test", "--opt"][..]
        };
        let run = Run::of(&command(args, &dir).output().unwrap(), false);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert!(run.stdout.contains("    stdout: one\n"), "{}", run.stdout);
        assert!(run.stdout.contains("    stderr: two:3\n"), "{}", run.stdout);
    }
}

#[test]
fn checked_formats_and_float_errors_run_in_both_pipelines() {
    let dir = scratch("formats");
    write(
        &dir,
        "ingot.toml",
        "name = \"prog\"\n\n[deps]\nlib = { path = \"lib\" }\n",
    );
    write(&dir, "lib/ingot.toml", "name = \"lib\"\n");
    write(
        &dir,
        "lib/main.ingot",
        r#"
pub struct Rec { pub id: i64, secret: i64 }
pub fn make() -> Rec { return Rec.{ id: 23, secret: 99 }; }
pub fn show[T](r: &T) { @debug("{}", r.*); }
"#,
    );
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import lib.make;
import lib.show;

fn fail_float() -> void ! f64 { fail 1.5; }
test "float error" { try fail_float(); }

pub fn main(env: &Env) -> void ! f64 {
    let r = make();
    show(&r);
    let a = [2]bool.{ true, false };
    let s: ?[]u8 = .some("a\n\xff\"");
    let pair: (i64, ?[]u8) = (-1, s);
    let f: f32 = 0.1;
    let min: u32 = 1;
    let max: u32 = 0x7f7f_ffff;
    let inf: u32 = 0x7f80_0000;
    let nan: u32 = 0xffc0_0000;
    let lo: i64 = -9223372036854775808;
    let hi: u64 = 18446744073709551615;
    var buf = [3]u8.{ 0, 15, 255 };
    @format(env.stdout, "{} {} {} {} {}\n", r, a, &a[..], pair, false) catch _ => { fail 1.0; };
    @debug("\n{} {} {} {} {}\n", f, -0.0, @bits(f32, min), @bits(f32, max), 5e-324);
    @debug("{} {} {}\n", @bits(f32, inf), -@bits(f32, inf), @bits(f32, nan));
    @debug("{{{:x} {:X} {:o} {:b} {:x} {:X}}}\n", lo, hi, 8, -5, "\x01\xab", &mut buf[..]);
    try fail_float();
}
"#,
    );
    let check = command(&["check", "--all-targets"], &dir).output().unwrap();
    assert!(check.status.success(), "{check:?}");
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let build = command(args, &dir).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(dir.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(1), "{run:?}");
        assert_eq!(
            run.stdout,
            b"Rec.{ id: 23, .. } [true, false] [true, false] (-1, .some(\"a\\n\\xff\\\"\")) false\n"
        );
        assert_eq!(
            run.stderr,
            concat!(
                "Rec.{ id: 23, secret: 99 }\n",
                "0.1 -0.0 1e-45 3.4028235e38 5e-324\n",
                "inf -inf NaN\n",
                "{-8000000000000000 FFFFFFFFFFFFFFFF 10 -101 01ab 000FFF}\n",
                "error: 1.5\n"
            )
            .as_bytes()
        );
        let args = if fast {
            &["test"][..]
        } else {
            &["test", "--opt"][..]
        };
        let run = Run::of(&command(args, &dir).output().unwrap(), false);
        assert_eq!(run.code, 1, "{}{}", run.stdout, run.stderr);
        assert!(
            run.stdout.contains("stderr: error: 1.5\n"),
            "{}",
            run.stdout
        );
    }
}

#[test]
fn formatting_widths_count_rendered_bytes_and_preserve_complete_values() {
    let dir = scratch("format-width");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.io.WriteErr;

pub fn main(env: &Env) -> void ! WriteErr {
    let offset: u64 = 31;
    let data: []u8 = "Hi";
    try @format(env.stdout, "{:08x}  {:<32x}  |{}|\n", offset, data, data);
    let min: i64 = -9223372036854775808;
    let max: u64 = 18446744073709551615;
    let small: i8 = -128;
    try @format(env.stdout, "{:067b} {:018X} {:06} {:05o} {:02}\n", min, max, small, -8, 0);
    var bytes: [65]u8 = @zero;
    bytes[0] = 171;
    bytes[64] = 255;
    try @format(env.stdout, "[{:>133X}]", &mut bytes[..]);
    try @format(env.stdout, "[{:3x}]\n", &bytes[..2]);
    try @format(env.stdout, "[{:>4097}][{:<4}]\n", "", "!");
    @debug("{{{:4}}}[{:>3}][{:2}]\n", "\x00\xff", "é", "long");
}
"#,
    );
    let expected = format!(
        "0000001f  {:<32}  |Hi|\n-001{} 00FFFFFFFFFFFFFFFF -00128 -0010 00\n[   AB{}FF][ab00]\n[{}][!   ]\n",
        "4869",
        "0".repeat(63),
        "00".repeat(63),
        " ".repeat(4097),
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &dir).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(dir.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(run.stdout, expected.as_bytes());
        assert_eq!(run.stderr, b"{\0\xff  }[ \xc3\xa9][long]\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn float_formatting_matches_fixed_decimal_at_both_exponent_limits() {
    let dir = scratch("float-format");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.io.BufferedWriter;
import std.io.WriteErr;

pub fn main(env: &Env) -> void ! WriteErr {
    let tiny64: u64 = 1;
    let tiny32: u32 = 1;
    let max64: u64 = 0x7fef_ffff_ffff_ffff;
    let max32: u32 = 0x7f7f_ffff;
    let d = -@bits(f64, tiny64);
    let s = @bits(f32, tiny32);
    var storage: [7]u8 = @zero;
    let output = BufferedWriter.init(env.stdout, &mut storage[..]);
    {
        errdefer { output.discard(); }
        let w = output.writer();
        try @format(w, "{:.1073}|{:01100.1074}|{:<1100.1080}\n", d, d, d);
        try @format(w, "{:.148}|{:.149}|{:0160.151}\n", s, s, s);
        try @format(w, "{:.0}|{:.3}|{:.4097}\n", @bits(f64, max64), @bits(f32, max32), 1.25);
    }
    try output.finish();
    @debug("{:.2}", 1.5);
}
"#,
    );
    let d = -f64::from_bits(1);
    let s = f32::from_bits(1);
    let expected = format!(
        "{d:.1073}|{d:01100.1074}|{d:<1100.1080}\n{s:.148}|{s:.149}|{s:0160.151}\n{:.0}|{:.3}|{:.4097}\n",
        f64::MAX,
        f32::MAX,
        1.25,
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &dir).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(dir.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(String::from_utf8(run.stdout).unwrap(), expected);
        assert_eq!(run.stderr, b"1.50");
    }
    let cost = command(&["cost", "--json"], &dir).output().unwrap();
    assert!(cost.status.success(), "{cost:?}");
    fs::remove_dir_all(dir).unwrap();
}

fn isolated_std(label: &str) -> (PathBuf, PathBuf) {
    let dir = scratch(label);
    let std = dir.join("std");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std");
    for sub in ["", "sys"] {
        fs::create_dir_all(std.join(sub)).unwrap();
        for file in fs::read_dir(source.join(sub)).unwrap() {
            let file = file.unwrap();
            if file.path().is_file() {
                fs::copy(file.path(), std.join(sub).join(file.file_name())).unwrap();
            }
        }
    }
    let app = dir.join("app");
    write(&app, "ingot.toml", "name = \"prog\"\n");
    (std, app)
}

#[test]
fn switch_assembly_uses_current_source_and_publishes_only_on_success() {
    let (std, app) = isolated_std("switch");
    let source = std.join(if cfg!(target_os = "macos") {
        "sys/switch.s"
    } else {
        "sys/switch_linux.s"
    });
    let original = fs::read_to_string(&source).unwrap();
    let build = || {
        command(&["build", "--fast", "-o", "prog"], &app)
            .env("INGOT_STD", &std)
            .output()
            .unwrap()
    };
    write(
        &app,
        "main.ingot",
        include_str!("../../../conformance/concurrency/spawn_join.ingot"),
    );
    let built = build();
    assert!(built.status.success(), "{built:?}");
    let previous = fs::read(app.join("prog")).unwrap();
    let ir = fs::read(app.join("prog.ll")).unwrap();

    // Darwin preprocesses even lowercase .s. Preserve that behavior when
    // building the switch object independently of the final link.
    let bad = if cfg!(target_os = "macos") {
        "#error broken_switch"
    } else {
        "broken_switch"
    };
    fs::write(&source, format!("{original}\n{bad}\n")).unwrap();
    let failed = build();
    assert!(!failed.status.success(), "{failed:?}");
    assert!(
        String::from_utf8_lossy(&failed.stderr).contains("broken_switch"),
        "{failed:?}"
    );
    assert!(fs::read(app.join("prog")).unwrap() == previous);
    assert!(fs::read(app.join("prog.ll")).unwrap() == ir);
    assert!(fs::read_dir(&app).unwrap().all(|e| {
        !e.unwrap()
            .file_name()
            .to_string_lossy()
            .starts_with(".ingot-llvm-")
    }));

    // A scheduler-free program does not need the switch source at all.
    write(
        &app,
        "main.ingot",
        "import std.Env;\npub fn main(env: &Env) {}\n",
    );
    let built = build();
    assert!(built.status.success(), "{built:?}");
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

// Replace syscall sites in an isolated std copy. EINTR, short transfers
// and zero progress are otherwise timing- and OS-dependent.
fn scripted_io(sites: &[(&str, &str)], script: &str) -> (PathBuf, PathBuf) {
    let (std, app) = isolated_std(sites[0].1);
    let os = std.join("sys/posix.ingot");
    let mut calls = fs::read_to_string(&os).unwrap();
    for (prefix, op) in sites {
        let site = format!("{prefix}{op}(");
        assert!(calls.contains(&site), "missing {site}");
        calls = calls.replace(&site, &format!("{prefix}scripted_{op}("));
    }
    fs::write(os, format!("import std.sync.Atomic;\n{calls}{script}")).unwrap();
    (std, app)
}

fn run_workers(cmd: &mut Command, workers: &str) -> Output {
    use std::process::Stdio;
    use std::time::{Duration, Instant};

    let mut child = cmd
        .env("INGOT_KERNEL_WORKERS", workers)
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        if start.elapsed() > Duration::from_secs(10) {
            let _ = child.kill();
            panic!(
                "worker shutdown hung for {workers}: {:?}",
                child.wait_with_output()
            );
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    child.wait_with_output().unwrap()
}

#[test]
fn par_for_concurrent_bounds_traps_report_one_complete_diagnostic() {
    check_concurrent_traps(
        "par_for",
        "main.ingot:5:15",
        r#"import std.Env;

fn fail_all(src: []i64, dst: []mut i64) {
    par for x in dst {
        x.* = src[1];
    }
}

pub fn main(env: &Env) {
    var data: [16384]i64 = @zero;
    let one = [1]i64.{ 1 };
    fail_all(&one[..], &mut data[..]);
}
"#,
    );
}

#[test]
fn map_reduce_concurrent_bounds_traps_report_one_complete_diagnostic() {
    check_concurrent_traps(
        "map_reduce",
        "main.ingot:5:12",
        r#"import std.Env;
import std.par.map_reduce;

fn fail_all(src: []i64) -> i64 {
    return src[1];
}

fn add(a: i64, b: i64) -> i64 {
    return a + b;
}

pub fn main(env: &Env) {
    let data: [1024]i64 = @zero;
    _ = map_reduce((&data[..]).chunks(1), 0, fail_all, add);
}
"#,
    );
}

fn check_concurrent_traps(operation: &str, location: &str, source: &str) {
    let dir = scratch(&format!("{operation}-traps"));
    write(&dir, "ingot.toml", "name = \"bounds\"\n");
    write(&dir, "main.ingot", source);
    let exe = dir.join("traps");
    for opt in BOTH {
        let mut build = command(&["build"], &dir);
        if !opt {
            build.arg("--fast");
        }
        let built = build.arg("-o").arg(&exe).output().unwrap();
        assert!(built.status.success(), "{built:?}");
        let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
        assert!(ir.contains(&format!("; {operation}: pool-eligible")));
        for workers in ["1", "4", "12"] {
            let out = run_workers(&mut Command::new(&exe), workers);
            assert_eq!(out.status.code(), Some(101), "{out:?}");
            assert_eq!(
                out.stderr,
                format!("{location}: trap T01: index 1 out of bounds for length 1\n").as_bytes()
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn zip_worker_traps_report_the_second_chunk_once() {
    check_concurrent_traps(
        "for_each",
        "main.ingot:7:14",
        r#"import std.Env;
import std.par.for_each;
import std.par.zip;

fn fail_pair(pair: ([]mut i64, []u8)) {
    let (dst, src) = pair;
    dst[0] = src[1] as i64;
}

pub fn main(env: &Env) {
    var dst: [8192]i64 = @zero;
    let src: [4096]u8 = @zero;
    for_each(zip((&mut dst[..]).chunks_mut(2), (&src[..]).chunks(1)), fail_pair);
}
"#,
    );
}

#[test]
fn enumerate_worker_reports_one_bounds_trap_with_an_advanced_base() {
    check_concurrent_traps(
        "par_for",
        "main.ingot:8:9",
        r#"import std.Env;
import std.par.enumerate;

pub fn main(env: &Env) {
    var dst: [4097]i64 = @zero;
    let (_, tail) = enumerate((&mut dst[..]).chunks_mut(1)).split_at(1);
    par for i, item in tail {
        item.1[item.0 - i] = 1;
    }
}
"#,
    );
}

#[test]
fn positional_read_pool_is_lazy_bounded_and_recovers_notification_failures() {
    // There is no scope, spawn or other scheduler entry here. Stall pread
    // until the scheduler tries to poll, break the queue once, then lose
    // one trigger on the replacement. Completion must survive both faults.
    let (std, dir) = scripted_io(
        &[
            ("let n = ", "kevent64"),
            ("let n = ", "pread"),
            ("let result = ", "pthread_create"),
            ("let result = ", "pthread_join"),
        ],
        r#"
static polling: Atomic[bool] = Atomic[bool].init(false);
static registered: Atomic[i64] = Atomic[i64].init(0);
static helpers: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_kevent64(
    q: i32, changes: *Event64, nchanges: i32, events: *mut Event64,
    nevents: i32, flags: u32, timeout: *i64,
) -> i32 {
    unsafe("one user registration or trigger, or one timed poll") {
        let errno = __error() as *mut i32;
        if nchanges == 0 {
            if !polling.swap(true, .release) {
                errno.* = 5;
                return -1;
            }
        } else {
            @assert(changes.*.filter == -10 && changes.*.udata == 0);
            if changes.*.flags == 0x21 {
                _ = registered.add(1, .relaxed);
                _ = write(2, "r".ptr, 1);
            } else if registered.load(.relaxed) == 2 {
                @assert(changes.*.fflags == 0x01000000);
                errno.* = 5;
                return -1;
            }
        }
        return kevent64(q, changes, nchanges, events, nevents, flags, timeout);
    }
}

unsafe fn scripted_pread(fd: i32, buf: *mut u8, len: i64, offset: i64) -> i64 {
    while !polling.load(.acquire) { os_sleep_ns(100000); }
    return unsafe("forward the live submitted request") { pread(fd, buf, len, offset) };
}

unsafe fn scripted_pthread_create(
    out: *mut *mut u8, attr: *u8,
    start: extern fn(*mut u8) -> *mut u8, data: *mut u8,
) -> i32 {
    if os_io_workers() == 3 && helpers.add(1, .relaxed) == 2 { return 11; }
    return unsafe("forward the thread start") { pthread_create(out, attr, start, data) };
}

unsafe fn scripted_pthread_join(handle: *mut u8, result: *mut *mut u8) -> i32 {
    unsafe("consume each thread once before marking it joined") {
        let rc = pthread_join(handle, result);
        if rc == 0 { _ = write(2, "j".ptr, 1); }
        return rc;
    }
}
"#,
    );
    write(&dir, "input", "abcd");
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;

pub fn main(env: &Env) -> u8 {
    let f = env.fs.open_read_at("input") catch _ => @panic("open");
    defer { f.close() catch _ => @panic("close"); }
    var b: [1]u8 = @zero;
    @assert((f.read_at(0, &mut b[..0]) catch _ => -1) == 0);
    for i in 0..4 {
        let n = f.read_at(i, &mut b[..]) catch _ => { return 1; };
        @assert(n == 1 && b[0] as i64 == 97 + i);
    }
    return 0;
}
"#,
    );
    let exe = dir.join("read");
    for opt in BOTH {
        let mut build = command(&["build"], &dir);
        if !opt {
            build.arg("--fast");
        }
        let out = build
            .arg("-o")
            .arg(&exe)
            .env("INGOT_STD", &std)
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
        for (workers, expected, joins) in [
            (None, 0, 4),
            (Some("1"), 0, 1),
            (Some("16"), 0, 16),
            (Some("3"), 1, 2),
            (Some("0"), 1, 0),
            (Some("17"), 1, 0),
            (Some("x"), 1, 0),
        ] {
            let mut cmd = Command::new(&exe);
            cmd.current_dir(&dir).env_remove("INGOT_IO_WORKERS");
            if let Some(count) = workers {
                cmd.env("INGOT_IO_WORKERS", count);
            }
            let out = run_workers(&mut cmd, "bad");
            assert_eq!(out.status.code(), Some(expected), "{workers:?} {out:?}");
            let posts = if expected == 0 { "rrr" } else { "" };
            assert_eq!(
                out.stderr,
                format!("{posts}{}", "j".repeat(joins)).as_bytes(),
                "{workers:?}"
            );
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn positional_read_retries_only_interrupted_syscalls_and_consumes_a_failed_close() {
    let (std, dir) = scripted_io(
        &[("let n = ", "pread"), ("return ", "close")],
        r#"
static read_fd: Atomic[i32] = Atomic[i32].init(-1);
static attempts: Atomic[i64] = Atomic[i64].init(0);
static closes: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_pread(fd: i32, buf: *mut u8, len: i64, offset: i64) -> i64 {
    read_fd.store(fd, .relaxed);
    @assert(len == 3 && offset == 12);
    let step = attempts.add(1, .relaxed);
    unsafe("the caller lends three writable bytes and errno is thread local") {
        let errno = errno_ptr() as *mut i32;
        if step == 1 {
            errno.* = 4; // stale EINTR with positive progress
            buf.* = 99;
            return 1;
        }
        errno.* = if step == 0 { 4 } else { 5 };
        return -1;
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    let result = unsafe("close the real descriptor exactly once") { close(fd) };
    if fd == read_fd.load(.relaxed) {
        _ = closes.add(1, .relaxed);
        return -1;
    }
    return result;
}

test "scripted positional read" {
    let fs = @test_env().env.fs;
    let out = try fs.create("file");
    try out.close();
    let file = try fs.open_read_at("file");
    var buf = [3]u8.{ 1, 2, 3 };
    @assert((file.read_at(12, &mut buf[..]) catch _ => 0) == 1);
    @assert(buf[0] == 99 && buf[1] == 2 && buf[2] == 3);
    match file.read_at(12, &mut buf[..]) {
        .err(.failed) => {}
        else => { @panic("expected read failure"); }
    }
    match file.close() {
        .err(.failed) => {}
        else => { @panic("expected close failure"); }
    }
    @assert(attempts.load(.relaxed) == 3 && closes.load(.relaxed) == 1);
}
"#,
    );
    for opt in BOTH {
        let mut cmd = command(&["test", "--json", "--filter", "scripted positional"], &dir);
        if opt {
            cmd.arg("--opt");
        }
        let output = cmd
            .arg(std.join("sys/posix.ingot"))
            .env("INGOT_STD", &std)
            .output()
            .unwrap();
        let run = Run::of(&output, true);
        assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 1, "{}", run.stdout);
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn positional_read_retains_a_canceled_buffer_and_keeps_timers_live() {
    // A real helper blocks until a timer and a second scheduling turn on
    // the caller's worker have both completed. The test has a watchdog.
    let (std, dir) = scripted_io(
        &[("let n = ", "pread")],
        r#"
static started: Atomic[bool] = Atomic[bool].init(false);
static release: Atomic[bool] = Atomic[bool].init(false);
static retired: Atomic[bool] = Atomic[bool].init(false);

unsafe fn scripted_pread(fd: i32, buf: *mut u8, len: i64, offset: i64) -> i64 {
    if offset == 0 {
        started.store(true, .release);
        while !release.load(.acquire) {
            os_sleep_ns(100000);
        }
        let n = unsafe("the live job lends the descriptor and destination") {
            pread(fd, buf, len, offset)
        };
        retired.store(true, .release);
        return n;
    }
    return unsafe("forward the unchanged request") { pread(fd, buf, len, offset) };
}
pub(pkg) fn was_started() -> bool { return started.load(.acquire); }
pub(pkg) fn release_job() { release.store(true, .release); }
pub(pkg) fn has_retired() -> bool { return retired.load(.acquire); }
"#,
    );
    let fs_src = std.join("fs.ingot");
    let source = fs::read_to_string(&fs_src).unwrap();
    fs::write(
        &fs_src,
        format!(
            r#"import std.sys.posix;
{source}
pub fn entered() -> bool {{ return posix.was_started(); }}
pub fn resume_read() {{ posix.release_job(); }}
pub fn returned() -> bool {{ return posix.has_retired(); }}
"#
        ),
    )
    .unwrap();
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.fs;
import std.fs.ReadAtFile;
import std.task;
import std.sync.Atomic;
import std.time.Clock;

fn queued(f: &ReadAtFile, finished: &Atomic[i64]) {
    var b: [1]u8 = @zero;
    match f.read_at(1, &mut b[..]) {
        .err(.canceled) => { _ = finished.add(1, .relaxed); }
        else => { @panic("expected queued cancellation"); }
    }
}

fn load(f: &ReadAtFile) {
    var b: [1]u8 = @zero;
    match f.read_at(0, &mut b[..]) {
        .err(.canceled) => { @assert(fs.returned() && b[0] == 'a'); }
        else => { @panic("expected cancellation"); }
    }
}

fn cancel_later(scope_ref: &task.Scope, clock: &Clock) {
    clock.after_ms(2) catch _ => @panic("timer");
    scope_ref.cancel();
}

pub fn main(env: &Env) {
    let f = env.fs.open_read_at("input") catch _ => @panic("open");
    let finished = Atomic[i64].init(0);
    scope s {
        let child = spawn load(&f) in s;
        while !fs.entered() { task.yield(); }
        // Fill all 15 remaining slots, then block 17 more callers on capacity.
        for _ in 0..32 { spawn queued(&f, &finished) in s; }
        task.yield();
        // A stream write shares that same limit. Cancellation while waiting
        // for a slot must return before the helper drains, without writing.
        spawn cancel_later(s, env.clock) in s;
        match env.stderr.write_all("unexpected write") {
            .err(.canceled) => {}
            else => { @panic("writer bypassed the full file pool"); }
        }
        task.yield();
        // The 16 submitted buffers must remain lent until the worker returns.
        @assert(!fs.returned() && finished.load(.relaxed) == 17);
        fs.resume_read();
        child.join();
    }
    @assert(finished.load(.relaxed) == 32);
    var b: [1]u8 = @zero;
    @assert((f.read_at(1, &mut b[..]) catch _ => -1) == 1 && b[0] == 'b');
    f.close() catch _ => @panic("close");
}
"#,
    );
    write(&dir, "input", "ab");
    let exe = dir.join("read");
    for opt in BOTH {
        let mut build = command(&["build"], &dir);
        if !opt {
            build.arg("--fast");
        }
        let out = build
            .arg(".")
            .arg("-o")
            .arg(&exe)
            .env("INGOT_STD", &std)
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
        let out = run_workers(
            Command::new(&exe)
                .current_dir(&dir)
                .env("INGOT_IO_WORKERS", "1"),
            "1",
        );
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn tcp_connect_requires_socket_success_and_closes_on_cancellation() {
    // Keep the real freshly created fd, but control when the nonblocking
    // connect completes. No handshake, network timeout or sleep is needed.
    let (std, dir) = scripted_io(
        &[
            ("if ", "connect"),
            ("if ", "getsockopt"),
            ("let n = ", "kevent64"),
            ("return ", "close"),
        ],
        r#"
static attempts: Atomic[i64] = Atomic[i64].init(0);
static closes: Atomic[i64] = Atomic[i64].init(0);
static last_fd: Atomic[i32] = Atomic[i32].init(-1);
static dial_token: Atomic[u64] = Atomic[u64].init(0);
static checks: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_close(fd: i32) -> i32 {
    if last_fd.load(.relaxed) == fd {
        _ = closes.add(1, .relaxed);
    }
    unsafe("forward the descriptor exactly once") { return close(fd); }
}

unsafe fn scripted_connect(fd: i32, addr: *SockAddr, len: u32) -> i32 {
    last_fd.store(fd, .relaxed);
    let i = attempts.add(1, .relaxed);
    if i == 0 { return 0; }
    unsafe("set errno for this thread") {
        let errno = __error() as *mut i32;
        errno.* = if i == 1 { 61 } else if i == 3 { 4 } else { 36 };
    }
    return -1;
}

unsafe fn scripted_getsockopt(fd: i32, level: i32, opt: i32, error: *mut i32, len: *mut u32) -> i32 {
    @assert(fd == last_fd.load(.relaxed) && level == sol_socket && opt == 0x1007);
    let i = checks.add(1, .relaxed);
    unsafe("SO_ERROR returns an int") {
        @assert(len.* == 4);
        if i == 1 {
            let errno = __error() as *mut i32;
            errno.* = 4; // EINTR on getsockopt only
            return -1;
        }
        error.* = if i == 0 { 61 } else { 0 };
    }
    return 0;
}

unsafe fn scripted_kevent64(
    q: i32, changes: *Event64, nchanges: i32, events: *mut Event64,
    nevents: i32, flags: u32, timeout: *i64,
) -> i32 {
    unsafe("one change or a single writable event for the pending attempt") {
        if nchanges == 1 {
            @assert(changes.*.filter == -2);
            if changes.*.flags == ev_add_oneshot {
                dial_token.store(changes.*.udata, .relaxed);
            } else {
                dial_token.store(0, .relaxed);
            }
            return 0;
        }
        if attempts.load(.relaxed) == 5 { return 0; }
        events.*.udata = dial_token.swap(0, .relaxed);
        return 1;
    }
}

fn canceled_dial(net: &Net, addr: Ipv4Addr) {
    match net.connect(addr) {
        .err(.canceled) => {}
        else => { @panic("expected canceled dial"); }
    }
}

test "scripted connect lifecycle" {
    let net = @test_env().env.net;
    let addr = Ipv4Addr.loopback(12345);
    let first = try net.connect(addr);
    try first.close();
    for _ in 0..2 {
        match net.connect(addr) {
            .err(.refused) => {}
            else => { @panic("expected refusal"); }
        }
    }
    let later = try net.connect(addr);
    try later.close();
    @assert(attempts.load(.relaxed) == 4 && checks.load(.relaxed) == 3);
    @assert(closes.load(.relaxed) == 4);
    scope s {
        let h = spawn canceled_dial(net, addr) in s;
        for _ in 0..32 {
            if dial_token.load(.relaxed) != 0 { break; }
            task.yield();
        }
        @assert(dial_token.load(.relaxed) != 0);
        s.cancel();
        h.join();
    }
    @assert(attempts.load(.relaxed) == 5 && closes.load(.relaxed) == 5);
    @assert(dial_token.load(.relaxed) == 0 && checks.load(.relaxed) == 3);
}
"#,
    );
    let os = std.join("sys/posix.ingot");
    let src = fs::read_to_string(&os).unwrap();
    fs::write(&os, format!("import std.task;\nimport std.net.Net;\n{src}")).unwrap();
    for opt in BOTH {
        let mut cmd = command(
            &[
                "test",
                "--json",
                "--filter",
                "scripted connect",
                "--seed",
                "39",
            ],
            &dir,
        );
        if opt {
            cmd.arg("--opt");
        }
        let run = Run::of(&cmd.arg(&os).env("INGOT_STD", &std).output().unwrap(), true);
        assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 1, "{}", run.stdout);
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn tcp_poll_rejects_stale_tickets_and_recovers_after_failure() {
    // Inject at the syscall boundary. No real socket is required.
    let (std, dir) = scripted_io(
        &[("let n = ", "kevent64")],
        r#"
static polls: Atomic[i64] = Atomic[i64].init(0);

pub(pkg) fn poll_count() -> i64 { return polls.load(.relaxed); }

unsafe fn scripted_kevent64(
    q: i32, changes: *Event64, nchanges: i32, events: *mut Event64,
    nevents: i32, flags: u32, timeout: *i64,
) -> i32 {
    unsafe("mirror the ABI for one change or one event in the test runtime") {
        let errno = __error() as *mut i32;
        if nchanges == 1 {
            let add = changes.*.flags == ev_add_oneshot;
            if (add && changes.*.ident == 910) || (!add && changes.*.ident == 912) {
                errno.* = 5;
                return -1;
            }
            return 0;
        }
        if timeout as u64 != 0 && timeout.* == 0 && @offset(timeout, 1).* == 0 {
            return 0;
        }
        let n = polls.add(1, .relaxed) + 1;
        if n == 3 || n > 4 {
            errno.* = 5;
            return -1;
        }
        events.*.udata = @narrow(u64, n);
        return 1;
    }
}
"#,
    );
    let rt = std.join("sys/rt.ingot");
    let mut src = String::from("import std.sys.posix.poll_count;\n");
    src.push_str(&fs::read_to_string(&rt).unwrap());
    src.push_str(
        r#"
test "scripted poll stale generation then queue failure" {
    match park_io(910, false) {
        .err(.failed) => {}
        else => { @panic("registration should fail"); }
    }
    try park_io(911, false);
    @assert(poll_count() == 2);
    match park_io(911, false) {
        .err(.failed) => {}
        else => { @panic("poll should fail"); }
    }
    try park_io(911, false);
    @assert(poll_count() == 4);
    unsafe("only this task is running") {
        @assert(sched().*.io_waiting == 0);
        sched().*.last_token = 0xffff_ffff_ffff_ffff;
    }
    match park_io(911, false) {
        .err(.failed) => {}
        else => { @panic("token exhausted"); }
    }
}

fn queue_failure(fd: i32) -> bool {
    match park_io(fd, true) {
        .err(.failed) => { return true; }
        .ok(_) => { return false; }
        else => { @panic("unexpected"); }
    }
}

test "scripted poll failed disarm wakes remaining waiters" {
    scope outer {
        let a = spawn queue_failure(911) in outer;
        task_yield();
        scope inner {
            let b = spawn queue_failure(912) in inner;
            task_yield();
            inner.cancel();
            @assert(!b.join());
        }
        @assert(a.join());
    }
    @assert(poll_count() == 0);
    unsafe("all child tasks have joined") { @assert(sched().*.io_waiting == 0); }
}
"#,
    );
    fs::write(&rt, src).unwrap();
    for opt in BOTH {
        let mut cmd = command(
            &["test", "--json", "--filter", "scripted poll", "--seed", "5"],
            &dir,
        );
        if opt {
            cmd.arg("--opt");
        }
        let run = Run::of(&cmd.arg(&rt).env("INGOT_STD", &std).output().unwrap(), true);
        assert_eq!(run.code, 0, "{}{}", run.stdout, run.stderr);
        assert_eq!(int(run.summary(), "passed"), 2, "{}", run.stdout);
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn kernel_workers_reuse_threads_and_join_on_success_and_partial_failure() {
    // Simulate a foreign caller first, then run real helpers and count joins.
    // Refuse a fourth helper or the exit handler after three successful starts.
    let (std, dir) = scripted_io(
        &[
            ("let result = ", "pthread_create"),
            ("let result = ", "pthread_join"),
            ("return ", "pthread_main_np"),
            ("return ", "atexit"),
        ],
        r#"
static started: Atomic[i64] = Atomic[i64].init(0);
static foreign: Atomic[bool] = Atomic[bool].init(true);

unsafe fn scripted_pthread_main_np() -> i32 {
    if foreign.swap(false, .relaxed) {
        return 0;
    }
    unsafe("the real query has no arguments") {
        return pthread_main_np();
    }
}

unsafe fn scripted_pthread_create(
    out: *mut *mut u8, attr: *u8,
    start: extern fn(*mut u8) -> *mut u8, data: *mut u8,
) -> i32 {
    if started.add(1, .relaxed) == 3 {
        return 11;
    }
    unsafe("forward unchanged to the real thread creator") {
        return pthread_create(out, attr, start, data);
    }
}

unsafe fn scripted_pthread_join(handle: *mut u8, result: *mut *mut u8) -> i32 {
    unsafe("consume the joinable handle exactly once") {
        let rc = pthread_join(handle, result);
        if rc == 0 {
            _ = write(2, "joined\n".ptr, 7);
        }
        return rc;
    }
}

unsafe fn scripted_atexit(f: extern fn() -> void) -> i32 {
    if started.load(.relaxed) == 3 {
        return -1;
    }
    unsafe("the callback is valid until process exit") {
        return atexit(f);
    }
}
"#,
    );
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;
import std.exec;
import std.par.map_reduce;
import std.par.set_kernel_workers;

fn head(part: []i64) -> i64 { return part[0]; }
fn add(a: i64, b: i64) -> i64 { return a + b; }

kernel fn count(i: Idx) -> i64 reduce(+) {
    return 1;
}

pub fn main(env: &Env) {
    // An empty range must leave both configuration and startup untouched.
    let empty = dispatch count() over 0..0 on exec.par;
    @assert(empty == 0);
    // The simulated foreign call must stay inline even for invalid
    // INGOT_KERNEL_WORKERS. It must leave the override available.
    let pair = [2]i64.{ 10, 20 };
    @assert(map_reduce((&pair[..]).chunks(1), -1, head, add) == 30);
    if env.args.len > 1 {
        @assert(set_kernel_workers(2));
    }
    // An eligible loop starts the pool. Kernels and reductions reuse that
    // team, and thread creation failures take the same rollback path.
    var data: [65]i64 = @zero;
    par for n, x in &mut data[..] {
        x.* = n + 1;
    }
    @assert(!set_kernel_workers(1));
    for i in 0..data.len {
        @assert(data[i] == i + 1);
    }
    for i in 1..65 {
        let n = i * 257;
        let total = dispatch count() over 0..n on exec.par;
        @assert(total == n);
        @assert(map_reduce((&data[..i]).chunks(1), -1, head, add) == i * (i + 1) / 2);
    }
    @assert(!set_kernel_workers(1));
}
"#,
    );

    let bad = "<runtime>:0:0: trap T09: INGOT_KERNEL_WORKERS must be an integer from 1 to 64\n";
    let oom = "<runtime>:0:0: trap T12: no memory for a task\n";
    let exe = dir.join("workers");
    for opt in BOTH {
        let mut build = command(&["build"], &dir);
        if !opt {
            build.arg("--fast");
        }
        let built = build
            .arg("-o")
            .arg(&exe)
            .env("INGOT_STD", &std)
            .output()
            .unwrap();
        assert!(built.status.success(), "{built:?}");
        for (workers, override_count, joins, trap) in [
            ("1", false, 0, ""),
            ("003", false, 2, ""),
            ("bad", true, 1, ""),
            ("4", false, 3, oom),
            ("5", false, 3, oom),
            ("0", false, 0, bad),
            ("65", false, 0, bad),
            ("2x", false, 0, bad),
            ("", false, 0, bad),
        ] {
            let mut cmd = Command::new(&exe);
            if override_count {
                cmd.arg("override");
            }
            let out = run_workers(&mut cmd, workers);
            let code = if trap.is_empty() { 0 } else { 101 };
            assert_eq!(out.status.code(), Some(code), "workers={workers}: {out:?}");
            assert_eq!(
                out.stderr,
                ("joined\n".repeat(joins) + trap).as_bytes(),
                "workers={workers}"
            );
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

fn check_frame_reservation_failure(name: &str, args: &[&str]) {
    let (std, dir) = scripted_io(
        &[("p = ", "mmap")],
        r#"
static denied: Atomic[i64] = Atomic[i64].init(0);
unsafe fn scripted_mmap(
    addr: *mut u8, len: i64, prot: i32, flags: i32, fd: i32, offset: i64,
) -> *mut u8 {
    if len == 1024 * 1024 * 4 && denied.swap(1, .relaxed) == 0 {
        return @wrap(u64, -1) as *mut u8;
    }
    unsafe("forward other reservations unchanged") {
        return mmap(addr, len, prot, flags, fd, offset);
    }
}
"#,
    );
    for opt in BOTH {
        let run = scripted_example(name, &std, &dir, opt)
            .args(args)
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(3), "{run:?}");
        assert!(run.stdout.is_empty());
        assert_eq!(
            run.stderr,
            format!("{name}: allocation failed\n").as_bytes()
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn mandel_reports_a_failed_pixel_reservation_before_writing_a_header() {
    check_frame_reservation_failure("mandel", &[]);
}

#[test]
fn iwc_reports_a_failed_window_reservation_before_counting() {
    check_frame_reservation_failure("iwc", &["--timing"]);
}

#[test]
fn nbody_reports_a_failed_reservation_before_writing_a_header() {
    // Two frames of 52,428 bodies at 40 bytes each round up to 4 MiB.
    check_frame_reservation_failure("nbody", &["--bodies", "52428", "--steps", "0", "--timing"]);
}

#[test]
fn task_stack_reservation_failure_in_run_is_t12() {
    let (std, dir) = scripted_io(
        &[("p = ", "mmap")],
        r#"
// Deny the first task stack (256 KiB plus its guard). The scheduler's
// task records and unrelated reservations still use real VM.
static failed: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_mmap(
    addr: *mut u8, len: i64, prot: i32, flags: i32, fd: i32, offset: i64,
) -> *mut u8 {
    if len == 262144 + 16384 && failed.swap(1, .relaxed) == 0 {
        return @wrap(u64, -1) as *mut u8;
    }
    unsafe("forward the original VM reservation unchanged") {
        return mmap(addr, len, prot, flags, fd, offset);
    }
}
"#,
    );
    write(
        &dir,
        "ingot.toml",
        "name = \"prog\"\n[runtime]\ntask_stack = \"256KiB\"\n",
    );
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;

fn child() {}

pub fn main(env: &Env) {
    _ = env;
    scope s { spawn child() in s; }
}
"#,
    );
    for opt in BOTH {
        let mut cmd = command(&["run"], &dir);
        if !opt {
            cmd.arg("--fast");
        }
        let run = cmd.env("INGOT_STD", &std).output().unwrap();
        assert_eq!(run.status.code(), Some(101), "{run:?}");
        assert_eq!(
            run.stderr,
            b"<runtime>:0:0: trap T12: no memory for a task\n"
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn a_short_write_is_retried_and_failure_propagates() {
    let script = r#"
static calls: Atomic[i64] = Atomic[i64].init(0);

fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("the runtime passes a readable buffer and the current thread owns errno") {
        if fd == 1 {
            let step = calls.add(1, .relaxed);
            if step == 0 {
                let errno = __error() as *mut i32;
                errno.* = 4;
                return -1;
            }
            // After ab, cd, e, xy, [ and tr, return zero halfway through
            // the first element. Any further write will visibly succeed.
            if step == 7 {
                return 0;
            }
            if len > 2 {
                return write(fd, buf, 2);
            }
        }
        return write(fd, buf, len);
    }
}
"#;
    let (std, app) = scripted_io(&[("let n = ", "write")], script);
    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
pub fn main(env: &Env) -> u8 {
    env.stdout.write_all("") catch _ => { return 1; };
    env.stdout.write_all("abcde") catch _ => { return 2; };
    let flags = [2]bool.{ true, false };
    @format(env.stdout, "{}{}{}{}END", "xy", flags, flags, 0.1) catch e => {
        @assert(e == .failed);
        return 7;
    };
    return 0;
}
"#,
    );
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(app.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(7), "{run:?}");
        assert_eq!(run.stdout, b"abcdexy[tr");
    }
}

#[test]
fn buffered_writer_coalesces_formats_and_never_replays_a_partial_flush() {
    let (std, app) = scripted_io(
        &[("let n = ", "write")],
        r#"
static calls: Atomic[i64] = Atomic[i64].init(0);

fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("the runtime passes a readable buffer and this thread owns errno") {
        if fd == 1 {
            let step = calls.add(1, .relaxed);
            // Every fragment of the mixed row must arrive in one request.
            // Interrupt it once, then accept it in two pieces.
            if step == 0 {
                @assert(len == 37);
                let errno = __error() as *mut i32;
                errno.* = 4;
                return -1;
            }
            if step == 1 {
                @assert(len == 37);
                return write(fd, buf, 2);
            }
            if step == 2 {
                @assert(len == 35);
            } else if step == 3 {
                // The next buffer fills during zero padding. Only "ab"
                // reaches the stream before a zero-progress write.
                @assert(len == 8);
                return write(fd, buf, 2);
            } else {
                @assert(step == 4 && len == 6);
                return 0;
            }
        }
        return write(fd, buf, len);
    }
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
import std.io.BufferedWriter;
import std.io.WriteErr;

pub fn main(env: &Env) -> void ! WriteErr {
    var storage: [128]u8 = @zero;
    let output = BufferedWriter.init(env.stdout, &mut storage[..]);
    {
        errdefer { output.discard(); }
        let writer = output.writer();
        var raw = [2]u8.{ 'r', 0 };
        try writer.write_all(&raw[..]);
        raw[0] = 171;
        let flags = [2]bool.{ true, false };
        try @format(output.writer(), "|{:08x}|{:<6X}|{}|{}\n", 31, &raw[..], 1.5, flags);
        try output.flush();
        try output.flush();
    }
    try output.finish();

    let small = BufferedWriter.init(env.stdout, &mut storage[..8]);
    let writer = small.writer();
    match @format(writer, "ab{:08x}END", 31) {
        .err(.failed) => {}
        else => { @panic("lost the write error"); }
    }
    match small.writer().write_all("x") {
        .err(.failed) => {}
        else => { @panic("accepted bytes after failure"); }
    }
    match small.flush() {
        .err(.failed) => {}
        else => { @panic("lost the flush error"); }
    }
    match small.finish() {
        .err(.failed) => {}
        else => { @panic("lost the final error"); }
    }
    @debug("direct");
}
"#,
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(app.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(run.stdout, b"r\0|0000001f|AB00  |1.5|[true, false]\nab");
        assert_eq!(run.stderr, b"direct");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn formatting_stops_mid_padding_at_maximum_width_and_precision() {
    let (std, app) = scripted_io(
        &[("let n = ", "write")],
        r#"
static sent: Atomic[i64] = Atomic[i64].init(0);

fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("the runtime passes a readable buffer for the requested count") {
        if fd == 1 {
            // Fail after 80 bytes regardless of how the field is split.
            // Any write following the failure is a bug.
            let left = 80 - sent.load(.relaxed);
            @assert(left >= 0 && len > 0);
            if left == 0 {
                sent.store(81, .relaxed);
                return 0;
            }
            let amount = if len < left { len } else { left };
            _ = sent.add(amount, .relaxed);
            return write(fd, buf, amount);
        }
        return write(fd, buf, len);
    }
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
pub fn main(env: &Env) -> u8 {
    let result = if env.args.len == 1 {
        @format(env.stdout, "{:>9223372036854775807X}{:08x}END", "Hi", 31)
    } else if env.args.len == 2 {
        @format(env.stdout, "{:09223372036854775807.2}END", -1.25)
    } else if env.args.len == 3 {
        @format(env.stdout, "{:09223372036854775807.9223372036854775807}END", -1.25)
    } else if env.args.len == 4 {
        @format(env.stdout, "{:.9223372036854775807}END", -0.0)
    } else if env.args.len == 5 {
        @format(env.stdout, "{:>9223372036854775807}END", (true, 1))
    } else {
        @format(env.stdout, "{:<9223372036854775807}END", (true, 1))
    };
    match result {
        .err(.failed) => { return 7; }
        .err(.canceled) => { @panic("unexpected cancellation"); }
        .ok(_) => { return 0; }
    }
}
"#,
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        for (args, prefix) in [
            (&[][..], " ".repeat(80)),
            (&["width"][..], format!("-{}", "0".repeat(79))),
            (
                &["width", "precision"][..],
                format!("-1.25{}", "0".repeat(75)),
            ),
            (
                &["precision", "only", "zero"][..],
                format!("-0.{}", "0".repeat(77)),
            ),
            (&["structural"; 4][..], " ".repeat(80)),
            (
                &["structural"; 5][..],
                format!("(true, 1){}", " ".repeat(71)),
            ),
        ] {
            let run = Command::new(app.join("target/ingot/prog"))
                .args(args)
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(7), "{run:?}");
            assert_eq!(run.stdout, prefix.as_bytes());
            assert!(run.stderr.is_empty(), "{run:?}");
        }
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn stdin_retries_interruption_and_returns_one_raw_prefix() {
    use std::io::Write;
    let (std, app) = scripted_io(
        &[("let n = ", "read")],
        r#"
static calls: Atomic[i64] = Atomic[i64].init(0);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    // The empty read must not issue a syscall.
    @assert(fd == 0 && len == 4);
    let step = calls.add(1, .relaxed);
    unsafe("the runtime provides a writable buffer and the current thread owns errno") {
        if step == 0 || step == 4 {
            let errno = __error() as *mut i32;
            errno.* = if step == 0 { 4 } else { 5 };
            return -1;
        }
        return read(fd, buf, 2);
    }
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
import std.io.ReadErr;

pub fn main(env: &Env) -> void ! ReadErr {
    var bytes = [6]u8.{ 1, 2, 3, 4, 5, 6 };
    let empty = try env.stdin.read(&mut bytes[..0]);
    @assert(empty == 0);
    let buf = &mut bytes[1..5];
    let n = try env.stdin.read(buf);
    @assert(n == 2 && buf[0] == 0 && buf[1] == 255 && buf[2] == 4 && buf[3] == 5);
    let m = try env.stdin.read(buf);
    @assert(m == 1 && buf[0] == 128 && buf[1] == 255);
    let eof = try env.stdin.read(buf);
    @assert(eof == 0 && buf[0] == 128);
    match env.stdin.read(buf) {
        .ok(_) => { @panic("expected read failure"); }
        .err(e) => { @assert(e == .failed); }
    }
    @assert(bytes[0] == 1 && bytes[5] == 6);
}
"#,
    );
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let (input, mut feed) = std::io::pipe().unwrap();
        feed.write_all(&[0, 255, 128]).unwrap();
        drop(feed);
        let run = Command::new(app.join("target/ingot/prog"))
            .stdin(input)
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
    }
}

#[test]
fn line_reader_retries_the_same_line_after_allocation_and_read_failures() {
    let (std, app) = scripted_io(
        &[("let n = ", "read"), ("p = ", "malloc")],
        r#"
static reads: Atomic[i64] = Atomic[i64].init(0);
static allocations: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_malloc(size: i64) -> *mut u8 {
    // Fail the first attempt to save the unfinished "ab" prefix.
    if allocations.add(1, .relaxed) == 0 {
        return @wrap(u64, 0) as *mut u8;
    }
    unsafe("forward the original size to malloc") {
        return malloc(size);
    }
}

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    @assert(fd == 0 && len >= 5);
    let step = reads.add(1, .relaxed);
    @assert(step < 4);
    unsafe("the buffer is writable for len bytes and errno belongs to this thread") {
        if step == 0 { return read(fd, buf, 5); }
        if step == 1 {
            let errno = __error() as *mut i32;
            errno.* = 5;
            return -1;
        }
        return read(fd, buf, len);
    }
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"import std.Env;
import std.io.LineErr;
import std.io.LineReader;
import std.mem.Heap;
import std.mem.eq;

pub fn main(env: &Env) -> void ! LineErr {
    var lines = LineReader[Heap].init(env.stdin, env.heap);
    defer { lines.deinit(); }
    @assert(eq(try lines.next() orelse @panic("first"), "ok"));
    match lines.next() {
        .err(.alloc(.out_of_memory)) => {}
        else => { @panic("expected allocation failure"); }
    }
    match lines.next() {
        .err(.read(.failed)) => {}
        else => { @panic("expected read failure"); }
    }
    @assert(eq(try lines.next() orelse @panic("retry"), "abcdef"));
    @assert(eq(try lines.next() orelse @panic("suffix"), "last"));
    for _ in 0..2 {
        if let .some(_) = try lines.next() { @panic("extra line"); }
    }
}
"#,
    );
    write(&app, "input", "ok\nabcdef\nlast");
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(app.join("target/ingot/prog"))
            .stdin(fs::File::open(app.join("input")).unwrap())
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn fs_retries_interrupted_open_but_never_retries_close() {
    let (std, app) = scripted_io(
        &[("let fd = ", "openat"), ("return ", "close")],
        r#"
static calls: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_openat(dir: i32, path: *u8, flags: i32) -> i32 {
    @assert(dir == -2 && flags == 0x01000000);
    let step = calls.add(1, .relaxed);
    unsafe("the runtime provides a PATH_MAX array and this thread owns errno") {
        let name: []u8 = @slice_from_raw(path, 1024);
        @assert(name[0] == 255 && name[1022] == 255 && name[1023] == 0);
        if step == 1 { return 42; }
        @assert(step == 0 || step == 3);
        let errno = __error() as *mut i32;
        errno.* = if step == 0 { 4 } else { 13 };
        return -1;
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    @assert(fd == 42 && calls.add(1, .relaxed) == 2);
    unsafe("this thread owns errno") {
        let errno = __error() as *mut i32;
        errno.* = 4;
    }
    return -1;
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"import std.Env;

pub fn main(env: &Env) {
    var path: [1023]u8 = @zero;
    for i in 0..path.len { path[i] = 255; }
    let file = env.fs.open(&path[..]) catch _ => { @panic("open"); };
    match file.close() {
        .err(.failed) => {}
        else => { @panic("expected close failure"); }
    }
    match env.fs.open(&path[..]) {
        .err(.denied) => {}
        else => { @panic("expected permission error"); }
    }
}
"#,
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(app.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn fs_output_retries_open_and_short_writes_but_consumes_close_failure() {
    let (std, app) = scripted_io(
        &[
            ("let opened = ", "openat"),
            ("let n = ", "write"),
            ("return ", "close"),
        ],
        r#"
static calls: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_openat(dir: i32, path: *u8, flags: i32, mode: i32) -> i32 {
    @assert(dir == -2 && mode == 438);
    unsafe("the runtime supplies a terminated path and this thread owns errno") {
        let step = calls.add(1, .relaxed);
        if step == 0 {
            let errno = __error() as *mut i32;
            errno.* = 4;
            return -1;
        }
        @assert(step == 1);
        return openat(dir, path, flags, mode);
    }
}

unsafe fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("the runtime keeps len bytes of buf alive through the write") {
        if fd == 2 { return write(fd, buf, len); }
        @assert(fd >= 3 && len > 0);
        return write(fd, buf, 1);
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("close the real descriptor once before reporting interruption") {
        // file_descriptor releases the original slot after duplicating it.
        if fd == 1 { return close(fd); }
        @assert(calls.add(1, .relaxed) == 2 && close(fd) == 0);
        let errno = __error() as *mut i32;
        errno.* = 4;
        return -1;
    }
}
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"import std.Env;
import std.io.BufferedWriter;

extern "c" {
    fn close(fd: i32) -> i32;
}

pub fn main(env: &Env) {
    unsafe("simulate a process with no stdout") { @assert(close(1) == 0); }
    let file = env.fs.create_new("out") catch _ => { @panic("open"); };
    var scratch: [9]u8 = @zero;
    let b = BufferedWriter.init(file.writer(), &mut scratch[..]);
    @format(b.writer(), "{:08x}", 42) catch _ => { @panic("format"); };
    b.writer().write_all("\0end") catch _ => { @panic("write"); };
    b.finish() catch _ => { @panic("finish"); };
    match file.close() {
        .err(.failed) => {}
        else => { @panic("expected close failure"); }
    }
}
"#,
    );
    for args in [&["build", "--fast"][..], &["build"][..]] {
        let build = command(args, &app).env("INGOT_STD", &std).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let out = scratch("fs-output");
        let run = Command::new(app.join("target/ingot/prog"))
            .current_dir(&out)
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(fs::read(out.join("out")).unwrap(), b"0000002a\0end");
        fs::remove_dir_all(out).unwrap();
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

fn scripted_example(name: &str, std: &Path, dir: &Path, opt: bool) -> Command {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../examples")
        .join(name);
    let exe = dir.join(name);
    let mut build = command(&["build"], dir);
    if !opt {
        build.arg("--fast");
    }
    let output = build
        .arg(source)
        .arg("-o")
        .arg(&exe)
        .env("INGOT_STD", std)
        .output()
        .unwrap();
    assert!(output.status.success(), "{output:?}");
    let mut run = Command::new(exe);
    run.current_dir(dir);
    run
}

#[test]
fn itee_retires_failed_outputs_once_and_still_closes_every_file() {
    let (std, dir) = scripted_io(
        &[
            ("let n = ", "read"),
            ("let n = ", "write"),
            ("return ", "close"),
        ],
        r#"
static reads: Atomic[i64] = Atomic[i64].init(0);
static writes: Atomic[i64] = Atomic[i64].init(0);
static closes: Atomic[i64] = Atomic[i64].init(0);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    unsafe("read at most four bytes, or simulate a late input error") {
        @assert(len >= 4);
        if reads.add(1, .relaxed) == 2 {
            let errno = __error() as *mut i32;
            errno.* = 5;
            return -1;
        }
        return read(fd, buf, 4);
    }
}

fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("the caller supplies a readable buffer and this thread owns errno") {
        if fd > 2 {
            let step = writes.add(1, .relaxed);
            // First file accepts two bytes and fails on retry. The
            // second fails immediately. Both shift the remaining files.
            if step == 0 {
                @assert(len >= 2);
                return write(fd, buf, 2);
            }
            if step <= 2 {
                let errno = __error() as *mut i32;
                errno.* = 5;
                return -1;
            }
        }
        return write(fd, buf, len);
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("close the descriptor before failing the first and last close") {
        @assert(close(fd) == 0);
        let step = closes.add(1, .relaxed);
        @assert(step < 4);
        return if step == 0 || step == 3 { -1 } else { 0 };
    }
}
"#,
    );
    let diagnostics = concat!(
        "itee: a: failed to write\n",
        "itee: a: failed to close\n",
        "itee: b: failed to write\n",
        "itee: d: failed to close\n",
    );
    for opt in BOTH {
        let mut cmd = scripted_example("itee", &std, &dir, opt);
        cmd.args(["a", "b", "c", "d"]);
        for (data, status, extra) in [
            ("abcd", 5, ""),
            ("abcdefgh", 6, "itee: failed to read stdin\n"),
        ] {
            write(&dir, "input", data);
            let run = cmd
                .stdin(fs::File::open(dir.join("input")).unwrap())
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(status), "{run:?}");
            assert_eq!(run.stderr, format!("{diagnostics}{extra}").as_bytes());
            assert_eq!(run.stdout, data.as_bytes());
            for (name, expected) in [("a", "ab"), ("b", ""), ("c", data), ("d", data)] {
                assert_eq!(
                    fs::read(dir.join(name)).unwrap(),
                    expected.as_bytes(),
                    "{name}"
                );
            }
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn hexview_closes_files_after_stream_errors_and_preserves_the_first_status() {
    let (std, dir) = scripted_io(
        &[("let n = ", "read"), ("return ", "close")],
        r#"
static reads: Atomic[i64] = Atomic[i64].init(0);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    unsafe("the runtime provides a writable buffer and errno belongs to this thread") {
        if reads.add(1, .relaxed) == 0 {
            return read(fd, buf, len);
        }
        let errno = __error() as *mut i32;
        errno.* = 5;
        return -1;
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("relinquish the file before simulating a failed close") {
        @assert(close(fd) == 0);
    }
    return -1;
}
"#,
    );
    for opt in BOTH {
        let mut cmd = scripted_example("hexview", &std, &dir, opt);
        cmd.args(["-w", "4", "data"]);
        write(&dir, "data", "");
        let run = cmd.output().unwrap();
        assert_eq!(run.status.code(), Some(6), "{run:?}");
        assert_eq!(run.stderr, b"hexview: data: failed to close\n");

        // The failed second read does not turn the pending byte into an EOF row.
        write(&dir, "data", "ABCDE");
        let run = cmd.output().unwrap();
        assert_eq!(run.status.code(), Some(6), "{run:?}");
        assert_eq!(run.stdout, b"00000000  41424344  |ABCD|\n");
        assert_eq!(
            run.stderr,
            b"hexview: data: failed to read\nhexview: data: failed to close\n"
        );

        let run = cmd
            .stdout(fs::File::open(dir.join("data")).unwrap())
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(5), "{run:?}");
        assert_eq!(
            run.stderr,
            b"hexview: failed to write stdout\nhexview: data: failed to close\n"
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn isort_withholds_output_on_late_read_allocation_and_close_failures() {
    let (std, dir) = scripted_io(
        &[
            ("let n = ", "read"),
            ("p = ", "malloc"),
            ("return ", "close"),
        ],
        r#"
static reads: Atomic[i64] = Atomic[i64].init(0);
static fail_alloc: Atomic[i64] = Atomic[i64].init(0);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    unsafe("the caller provides a writable buffer and errno belongs to this thread") {
        // Replace EOF with an error after a successful stdin read.
        if fd == 0 && reads.add(1, .relaxed) > 0 {
            let errno = errno_ptr() as *mut i32;
            errno.* = 5;
            return -1;
        }
        let n = read(fd, buf, len);
        if n > 0 && buf.* == '!' {
            fail_alloc.store(1, .relaxed);
        }
        return n;
    }
}

unsafe fn scripted_malloc(size: i64) -> *mut u8 {
    if fail_alloc.swap(0, .relaxed) != 0 {
        return @wrap(u64, 0) as *mut u8;
    }
    unsafe("os_malloc supplies a nonnegative size") {
        return malloc(size);
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("close the descriptor exactly once before reporting failure") {
        @assert(close(fd) == 0);
    }
    return -1;
}
"#,
    );
    write(&dir, "input", "z\na\n");
    write(&dir, "oom", "!data\n");
    for opt in BOTH {
        let cmd = scripted_example("isort", &std, &dir, opt);
        for (path, code, diagnostic) in [
            ("-", 6, "isort: (standard input): failed to read\n"),
            ("input", 6, "isort: input: failed to close\n"),
            (
                "oom",
                3,
                "isort: allocation failed\nisort: oom: failed to close\n",
            ),
        ] {
            let run = Command::new(cmd.get_program())
                .current_dir(&dir)
                .stdin(fs::File::open(dir.join("input")).unwrap())
                .arg(path)
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(code), "{run:?}");
            assert!(run.stdout.is_empty(), "{run:?}");
            assert_eq!(run.stderr, diagnostic.as_bytes(), "{run:?}");
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

fn scripted_input_failures() -> (PathBuf, PathBuf) {
    scripted_io(
        &[
            ("let n = ", "read"),
            ("p = ", "malloc"),
            ("return ", "close"),
        ],
        r#"
static fail_read: Atomic[i32] = Atomic[i32].init(-1);
static fail_alloc: Atomic[i64] = Atomic[i64].init(0);
static fail_close: Atomic[i32] = Atomic[i32].init(-1);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    unsafe("the caller provides a writable buffer and errno belongs to this thread") {
        if fail_read.load(.relaxed) == fd {
            fail_read.store(-1, .relaxed);
            let errno = errno_ptr() as *mut i32;
            errno.* = 5;
            return -1;
        }
        let n = read(fd, buf, len);
        // Only the first byte of the selected fixture arms a failure.
        if n > 0 {
            if buf.* == '@' {
                fail_read.store(fd, .relaxed);
            }
            if buf.* == '!' {
                fail_alloc.store(1, .relaxed);
            }
            if buf.* == 'c' {
                fail_close.store(fd, .relaxed);
            }
        }
        return n;
    }
}

unsafe fn scripted_malloc(size: i64) -> *mut u8 {
    if fail_alloc.swap(0, .relaxed) != 0 {
        return @wrap(u64, 0) as *mut u8;
    }
    unsafe("os_malloc supplies a nonnegative size") {
        return malloc(size);
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("close the file once before reporting failure") {
        let status = close(fd);
        if fail_close.load(.relaxed) == fd {
            fail_close.store(-1, .relaxed);
            return -1;
        }
        return status;
    }
}
"#,
    )
}

#[test]
fn iwc_withholds_counts_and_timing_on_late_input_errors() {
    let (std, dir) = scripted_input_failures();
    // Arm an error after the first complete window has been counted.
    write(&dir, "read", &"@".repeat(4 << 20));
    write(&dir, "close", "count me\n");
    for opt in BOTH {
        let cmd = scripted_example("iwc", &std, &dir, opt);
        for name in ["read", "close"] {
            let run = Command::new(cmd.get_program())
                .current_dir(&dir)
                .args(["--timing", name])
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(6), "{run:?}");
            assert!(run.stdout.is_empty(), "{run:?}");
            assert_eq!(
                run.stderr,
                format!("iwc: {name}: failed to {name}\n").as_bytes()
            );
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn ifollow_reports_input_failures_and_cancels_the_other_worker() {
    let (std, dir) = scripted_input_failures();
    write(&dir, "quiet", "");
    write(&dir, "read", "@");
    write(&dir, "close", "c\n");
    write(&dir, "oom", &"!".repeat(65537));
    for opt in BOTH {
        let cmd = scripted_example("ifollow", &std, &dir, opt);
        for (name, code, output, diagnostic) in [
            ("read", 6, "", "ifollow: read: failed to read\n"),
            (
                "close",
                6,
                "close\tc\n",
                "ifollow: close: failed to close\n",
            ),
            ("oom", 3, "", "ifollow: allocation failed\n"),
        ] {
            let run = Command::new(cmd.get_program())
                .current_dir(&dir)
                .args(["--poll-ms", "5", "--idle-ms", "50", "quiet", name])
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(code), "{run:?}");
            assert_eq!(run.stdout, output.as_bytes(), "{run:?}");
            assert_eq!(run.stderr, diagnostic.as_bytes(), "{run:?}");
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn jsonlcheck_isolates_input_and_allocation_failures_across_batches() {
    let (std, dir) = scripted_input_failures();
    // The allocation fault is process-wide. Keep the sibling allocation-free
    // even if both reads finish together (an EOF fragment needs line storage).
    write(&dir, "good", "1\n2\n");
    write(&dir, "read", "@\n"); // Failure after a classified record.
    write(&dir, "close", "c\n");
    write(&dir, "spill", &"!".repeat(65537));
    write(&dir, "tree", "!\n[0,1]\n");
    for opt in BOTH {
        let cmd = scripted_example("jsonlcheck", &std, &dir, opt);
        for (file, status, reason) in [
            ("read", 6, "failed to read"),
            ("close", 6, "failed to close"),
            ("spill", 3, "allocation failed"),
            ("tree", 3, "allocation failed"),
        ] {
            // The failed file has no summary. The next batch must still run.
            let run = Command::new(cmd.get_program())
                .current_dir(&dir)
                .args(["--jobs", "2", "good", file, "absent", "good"])
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(status), "{run:?}");
            assert_eq!(run.stdout, b"good\t2\t0\ngood\t2\t0\n", "{run:?}");
            let errors =
                format!("jsonlcheck: {file}: {reason}\njsonlcheck: absent: file not found\n");
            assert_eq!(run.stderr, errors.as_bytes(), "{run:?}");
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn ijoin_checks_read_allocation_and_close_failures_on_both_sides() {
    let (std, dir) = scripted_input_failures();
    write(&dir, "good", "a\t1\nc\t2\n@\t3\n!\t4\n");
    write(&dir, "read", "@\tx\n");
    write(&dir, "close", "c\tx\n");
    write(&dir, "bad", "c\tx\n\n");
    // Both a key copy and an unterminated final line need an allocation.
    write(&dir, "oom", "!\tx\n!\ty");
    for opt in BOTH {
        let cmd = scripted_example("ijoin", &std, &dir, opt);
        for (lookup, input, code, output, diagnostic) in [
            (
                "read",
                "good",
                6,
                "",
                "ijoin: lookup read: failed to read\n",
            ),
            (
                "close",
                "good",
                6,
                "",
                "ijoin: lookup close: failed to close\n",
            ),
            ("oom", "good", 3, "", "ijoin: allocation failed\n"),
            (
                "good",
                "read",
                6,
                "@\tx\t3\n",
                "ijoin: input read: failed to read\n",
            ),
            (
                "good",
                "close",
                6,
                "c\tx\t2\n",
                "ijoin: input close: failed to close\n",
            ),
            ("good", "oom", 3, "!\tx\t4\n", "ijoin: allocation failed\n"),
            (
                "good",
                "bad",
                2,
                "c\tx\t2\n",
                "ijoin: input bad: missing tab at line 2\nijoin: input bad: failed to close\n",
            ),
        ] {
            let run = Command::new(cmd.get_program())
                .current_dir(&dir)
                .args([lookup, input])
                .output()
                .unwrap();
            assert_eq!(run.status.code(), Some(code), "{run:?}");
            assert_eq!(run.stdout, output.as_bytes(), "{run:?}");
            assert_eq!(run.stderr, diagnostic.as_bytes(), "{run:?}");
        }
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn igrep_withholds_counts_on_late_read_and_close_errors_and_continues() {
    let (std, dir) = scripted_io(
        &[("let n = ", "read"), ("return ", "close")],
        r#"
static reads: Atomic[i64] = Atomic[i64].init(0);
static closes: Atomic[i64] = Atomic[i64].init(0);

fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    unsafe("the runtime provides a writable buffer and errno belongs to this thread") {
        if fd == 0 && reads.add(1, .relaxed) > 0 {
            let errno = __error() as *mut i32;
            errno.* = 5;
            return -1;
        }
        return read(fd, buf, len);
    }
}

unsafe fn scripted_close(fd: i32) -> i32 {
    unsafe("relinquish the file before simulating a failed close") {
        @assert(close(fd) == 0);
    }
    return if closes.add(1, .relaxed) == 0 { -1 } else { 0 };
}
"#,
    );
    write(&dir, "input", "hit\n");
    write(&dir, "first", "hit\n");
    write(&dir, "last", "hit\nhit\n");
    for opt in BOTH {
        let run = scripted_example("igrep", &std, &dir, opt)
            .args(["-c", "hit", "-", "first", "last"])
            .stdin(fs::File::open(dir.join("input")).unwrap())
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(2), "{run:?}");
        assert_eq!(run.stdout, b"last:2\n", "{run:?}");
        assert_eq!(
            run.stderr, b"igrep: (standard input): failed to read\nigrep: first: failed to close\n",
            "{run:?}"
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

fn scripted_directory_io() -> (PathBuf, PathBuf) {
    scripted_io(
        &[("let entry = ", "readdir"), ("return ", "closedir")],
        r#"
static attempts: Atomic[i64] = Atomic[i64].init(0);
static closes: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_readdir(stream: *mut u8) -> *u8 {
    let step = attempts.add(1, .relaxed);
    unsafe("errno is thread-local and the caller owns the directory stream") {
        let errno = errno_ptr() as *mut i32;
        if step == 0 {
            errno.* = 4;
            return @wrap(u64, 0) as *u8;
        }
        let entry = readdir(stream);
        // Replace the first EOF with EIO after the real names are queued.
        if entry as u64 == 0 && closes.load(.relaxed) == 0 {
            errno.* = 5;
        }
        return entry;
    }
}

unsafe fn scripted_closedir(stream: *mut u8) -> i32 {
    unsafe("release the directory even when reporting a close error") {
        @assert(closedir(stream) == 0);
    }
    return if closes.add(1, .relaxed) == 1 { -1 } else { 0 };
}
"#,
    )
}

#[test]
fn idu_discards_partial_totals_on_directory_errors() {
    let (std, dir) = scripted_directory_io();
    // The second close is a child of the first genuine fork. It fails
    // after scanning that directory, while another task can still be live.
    for name in [
        "bad-read/data",
        "bad-close/a/data",
        "bad-close/b/data",
        "good/data",
    ] {
        write(&dir, name, "abc");
    }
    for opt in BOTH {
        let run = scripted_example("idu", &std, &dir, opt)
            .args(["--jobs", "2", "bad-read", "bad-close", "good"])
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(1), "{run:?}");
        assert_eq!(run.stdout, b"3\tgood\n", "{run:?}");
        assert_eq!(
            run.stderr, b"idu: bad-read: failed to read\nidu: bad-close: failed to close\n",
            "{run:?}"
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn igrep_retries_interrupted_directory_reads_and_reports_read_and_close_errors() {
    let (std, dir) = scripted_directory_io();
    for name in ["bad-read/input", "bad-close/input", "good/input"] {
        write(&dir, name, "hit\n");
    }
    for opt in BOTH {
        let run = scripted_example("igrep", &std, &dir, opt)
            .args(["-r", "hit", "bad-read", "bad-close", "good"])
            .output()
            .unwrap();
        assert_eq!(run.status.code(), Some(2), "{run:?}");
        assert_eq!(
            run.stdout, b"bad-read/input:hit\nbad-close/input:hit\ngood/input:hit\n",
            "{run:?}"
        );
        assert_eq!(
            run.stderr, b"igrep: bad-read: failed to read\nigrep: bad-close: failed to close\n",
            "{run:?}"
        );
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn large_byte_array_initialization_and_reset_clear_every_byte() {
    let dir = scratch("byte-zero");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(&dir, "main.ingot", include_str!("ir/byte_zero.ingot"));
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let build = command(args, &dir).output().unwrap();
        assert!(build.status.success(), "{build:?}");
        let run = Command::new(dir.join("target/ingot/prog"))
            .output()
            .unwrap();
        assert!(run.status.success(), "{run:?}");
    }
}

#[test]
fn replace_and_swap_execute_once_and_preserve_bounds_checks() {
    let dir = scratch("replace");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(&dir, "main.ingot", include_str!("ir/replace.ingot"));
    for fast in BOTH {
        let args = if fast {
            &["build", "--fast"][..]
        } else {
            &["build"][..]
        };
        let output = command(args, &dir).output().unwrap();
        assert!(output.status.success(), "{output:?}");
        let exe = dir.join("target/ingot/prog");
        let ok = Command::new(&exe).output().unwrap();
        assert!(ok.status.success(), "{ok:?}");
        for args in [&["replace"][..], &["swap", "out-of-bounds"][..]] {
            let bad = Command::new(&exe).args(args).output().unwrap();
            assert_eq!(bad.status.code(), Some(101), "{bad:?}");
            assert!(
                String::from_utf8_lossy(&bad.stderr).contains("T01"),
                "{bad:?}"
            );
        }
    }
}

#[test]
fn build_and_run_still_build_no_test_code() {
    for fast in BOTH {
        let dir = scratch(&format!("noteststuff-{fast}"));
        write(&dir, "ingot.toml", "name = \"prog\"\n");
        write(
            &dir,
            "main.ingot",
            "import std.Env;\n\npub fn main(env: &Env) -> void {\n    _ = env;\n}\n\ntest \"only for ingot test\" {\n    @assert(false);\n}\n",
        );
        let mut args = vec!["build"];
        if fast {
            args.push("--fast");
        }
        let output = command(&args, &dir).output().unwrap();
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
        let ir = fs::read_to_string(dir.join("target/ingot/prog.ll")).unwrap();
        assert!(!ir.contains("only for ingot test"), "a test was compiled");
        assert!(!ir.contains("test_start"), "the test entry was compiled");
        assert!(!ir.contains("_I.tests"), "the test table was emitted");
        // `ingot run` runs `main`, not the tests: it exits 0 although the test fails.
        let output = command(&["run"], &dir).output().unwrap();
        assert_eq!(output.status.code(), Some(0));
    }
}

#[test]
fn a_test_text_run_prints_a_line_per_test_and_the_output_of_failures() {
    let dir = fixture("text");
    let output = command(&["test", "--filter", "fails"], &dir)
        .output()
        .unwrap();
    let run = Run::of(&output, false);
    assert_eq!(run.code, 1);
    assert!(
        run.stdout
            .contains("pkg void result fails: FAILED  error: ParseErr.bad_digit(120)")
    );
    assert!(
        run.stdout
            .contains("    stderr: error: ParseErr.bad_digit(120)")
    );
    let last = run.stdout.lines().last().unwrap();
    assert!(last.starts_with("0 passed, 2 failed (seed "), "{last}");
}
