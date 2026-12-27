use super::*;
use ingot_diag::json::{self, Json};

fn build(dir: &Path, name: &str, flags: &[&str]) -> PathBuf {
    let exe = dir.join(name);
    let output = Command::new(env!("CARGO_BIN_EXE_ingot"))
        .arg("build")
        .args(flags)
        .arg("-o")
        .arg(&exe)
        .arg(dir)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}{}",
        stdout(&output),
        stderr(&output)
    );
    exe
}

fn rows(file: &Path, mode: &str) -> Vec<Json> {
    let output = ingot(&["profile", "--json"], file);
    assert!(
        output.status.success(),
        "{}{}",
        stdout(&output),
        stderr(&output)
    );
    assert!(output.stderr.is_empty());
    let mut rows = stdout(&output)
        .lines()
        .map(|s| json::parse(s).unwrap())
        .collect::<Vec<_>>();
    let summary = rows.pop().unwrap();
    assert_eq!(summary.get("command").unwrap().as_str(), Some("profile"));
    assert_eq!(summary.get("ok"), Some(&Json::Bool(true)));
    assert_eq!(
        summary.get("sites").unwrap().as_i64(),
        Some(rows.len() as i64)
    );
    assert_eq!(summary.get("pipeline").unwrap().as_str(), Some(mode));
    assert!(summary.get("target").unwrap().as_str().is_some());
    rows
}

#[test]
fn profile_counts_concrete_instances_before_inlining_and_keeps_normal_exit() {
    let dir = package(
        "profile",
        "name = \"app\"\n",
        r#"import std.Env;
inline fn identity[T](x: T) -> T { return x; }
fn recurse(n: i64) { if n != 0 { recurse(n - 1); } }
fn cold() { @panic("not requested"); }
pub fn main(env: &Env) -> u8 {
    env.stdout.write_all("hello\n") catch _ => { return 2; };
    if env.args.len > 1 { cold(); }
    for i in 0..9 { _ = identity(i); }
    recurse(4);
    let f = fn [](x: u8) -> u8 { return identity(x); };
    return f(7);
}
"#,
    );
    let mut baseline = None;
    for (mode, flags) in [
        ("fast", &["--profile", "--fast"][..]),
        ("opt", &["--profile"][..]),
    ] {
        let exe = build(&dir, mode, flags);
        let file = exe.with_extension("igprof");
        let output = Command::new(&exe)
            .env_remove("INGOT_PROFILE")
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(7), "{}", stderr(&output));
        assert_eq!(stdout(&output), "hello\n");
        assert!(output.stderr.is_empty());
        let data = fs::read(&file).unwrap();
        let redirected = dir.join("alternate profile");
        fs::write(&redirected, "old").unwrap();
        let output = Command::new(&exe)
            .env("INGOT_PROFILE", &redirected)
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(7));
        assert_eq!(fs::read(&redirected).unwrap(), data);
        // The failed publication must not replace the directory or emit a message.
        let output = Command::new(&exe)
            .env("INGOT_PROFILE", &dir)
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(7));
        assert_eq!(stdout(&output), "hello\n");
        assert!(output.stderr.is_empty());
        let failed = Command::new(&exe)
            .arg("trap")
            .env_remove("INGOT_PROFILE")
            .output()
            .unwrap();
        assert!(!failed.status.success());
        assert_eq!(fs::read(&file).unwrap(), data);
        let rows = rows(&file, mode)
            .into_iter()
            .filter(|row| text(row, "kind") == "function" && text(row, "fn").starts_with("app."))
            .collect::<Vec<_>>();
        assert_eq!(rows.len(), 6, "{rows:?}");
        let counts = rows
            .iter()
            .map(|r| r.get("count").unwrap().as_i64().unwrap())
            .collect::<Vec<_>>();
        assert_eq!(counts, [9, 5, 1, 1, 1, 0]);
        assert_eq!(rows[0].get("fn").unwrap().as_str(), Some("app.identity"));
        let generic = rows
            .iter()
            .filter(|r| r.get("fn").unwrap().as_str() == Some("app.identity"))
            .collect::<Vec<_>>();
        assert_eq!(generic.len(), 2);
        assert_ne!(generic[0].get("symbol"), generic[1].get("symbol"));
        assert_eq!(generic[0].get("span"), generic[1].get("span"));
        let human = stdout(&ingot(&["profile"], &file));
        assert!(human.contains("app.identity  main.ingot:2:11"), "{human}");
        assert!(human.contains("0 calls") && human.contains("app.cold"));
        assert!(
            human.contains("app.main.{closure") && human.contains("main.ingot:10:13"),
            "{human}"
        );
        if let Some(fast) = baseline {
            assert_eq!(rows, fast);
        }
        baseline = Some(rows);
    }
    let exe = build(&dir, "plain", &[]);
    let plain = fs::read_to_string(exe.with_extension("ll")).unwrap();
    assert!(!plain.contains("@_I.profile") && !plain.contains("mkstemp"));
    let path = dir.join("no-profile");
    let output = Command::new(exe)
        .env("INGOT_PROFILE", &path)
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(7));
    assert!(!path.exists());
}

#[test]
fn profile_snapshots_after_parallel_calls_and_scoped_tasks_join() {
    let dir = package(
        "profile-workers",
        "name = \"app\"\n",
        r#"import std.Env;
inline fn step(x: i64) -> i64 { return x + 1; }
fn work(n: i64) -> i64 {
    var s: i64 = 0;
    for i in 0..n { s += step(i); }
    return s;
}
pub fn main(env: &Env) {
    scope s {
        let a = spawn work(10000) in s;
        let b = spawn work(10000) in s;
        @assert(a.join() == b.join());
    }
    par for i in 0..100000 { _ = step(i); }
}
"#,
    );
    let exe = build(&dir, "workers", &["--profile"]);
    let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
    assert!(ir.contains("par_for_pool") && ir.contains("task_spawn_pool"));
    let output = Command::new(&exe)
        .env_remove("INGOT_PROFILE")
        .env("INGOT_TASK_WORKERS", "2")
        .env("INGOT_KERNEL_WORKERS", "4")
        .output()
        .unwrap();
    assert!(output.status.success(), "{}", stderr(&output));
    assert!(output.stdout.is_empty() && output.stderr.is_empty());
    let file = exe.with_extension("igprof");
    fs::remove_file(dir.join("main.ingot")).unwrap();
    let rows = rows(&file, "opt");
    assert_eq!(counts(&rows, "app.step", "function"), [120_000]);
    assert_eq!(counts(&rows, "app.step", "overflow_check"), [120_000]);
    assert_eq!(counts(&rows, "app.work", "loop_entry"), [2]);
    assert_eq!(counts(&rows, "app.work", "loop_iteration"), [20_000]);
    assert_eq!(counts(&rows, "app.main", "loop_entry"), [1]);
    assert_eq!(counts(&rows, "app.main", "loop_iteration"), [100_000]);
    let mut loops = rows
        .iter()
        .filter(|row| text(row, "fn") == "app.main" && text(row, "kind").starts_with("loop_"));
    let body = loops.next().unwrap();
    let entry = loops.next().unwrap();
    assert_eq!(body.get("span"), entry.get("span"));
    assert_eq!(body.get("symbol"), entry.get("symbol"));
}

#[test]
fn profile_reports_invalid_requests_without_partial_rows() {
    let dir = scratch("bad-profile");
    let file = dir.join("broken.igprof");
    fs::write(&file, b"IGPROF\xff\xff").unwrap();
    for args in [
        &["profile", "--json"][..],
        &["build", "--emit=obj", "--profile", "--json"],
        &["build", "--profile", "--profile", "--json"],
        &["run", "--profile", "--json"],
    ] {
        let out = ingot(args, &file);
        assert_eq!(out.status.code(), Some(2), "{}", stdout(&out));
        let text = stdout(&out);
        assert_eq!(text.lines().count(), 2, "{text}");
        assert!(
            text.contains("\"type\":\"error\"") && text.contains("\"ok\":false"),
            "{text}"
        );
    }
}

fn text<'a>(row: &'a Json, field: &str) -> &'a str {
    row.get(field).unwrap().as_str().unwrap()
}

fn counts(rows: &[Json], name: &str, kind: &str) -> Vec<i64> {
    rows.iter()
        .filter(|row| text(row, "fn") == name && text(row, "kind") == kind)
        .map(|row| row.get("count").unwrap().as_i64().unwrap())
        .collect()
}

#[test]
fn profile_loops_checks_and_validated_heap_requests_match_cost_sites() {
    let dir = package(
        "profile-sites",
        "name = \"app\"\n",
        r#"import std.Env;
import std.mem.AllocErr;
import std.mem.Heap;
import std.str.Str;
fn trial(i: i64, s: []u8) -> i64 {
    let k = i * 3;
    let q = 22 / i;
    let t = 1 << i;
    return k +% q +% t +% (s[i] as i64);
}
fn grab(heap: Heap, n: i64, align: i64) -> void ! AllocErr {
    let p = try heap.alloc(n, align);
    unsafe("free same heap as above") { heap.free(p, n, align); }
}
pub fn main(env: &Env) -> void ! AllocErr {
    for i in 0..0 { _ = trial(i, "zero"); }
    for i in 1..4 { _ = trial(i, "test"); }
    var j: i64 = 0;
    while j < 3 { j += 1; if j < 2 { continue; } break; }
    loop { break; }
    for x in "hi" { @assert(x != 0); }
    for chunk in "abcde".chunks(2) { @assert(chunk.len > 0); }
    for i in 1..4 { for h in 0..i { @assert(i > h); } }
    let pair = (j, j);
    @format(env.stderr, "{:>333}", pair) catch _ => {};
    try grab(env.heap, 0, 1);
    try grab(env.heap, 17, 8);
    try grab(env.heap, 33, 64);
    grab(env.heap, 42, 3) catch _ => {};
    let a = Str[Heap].init(env.heap);
    @assert(a.cmp(&a) == .equal);
    a.deinit();
}
"#,
    );
    let cost = ingot(&["cost", "--fast", "--json"], &dir);
    assert!(cost.status.success(), "{}", stdout(&cost));
    let cost = stdout(&cost)
        .lines()
        .map(|l| json::parse(l).unwrap())
        .collect::<Vec<_>>();
    let checked = |rows: &[Json]| {
        let mut sites = rows
            .iter()
            .filter(|row| {
                row.get("fn")
                    .is_some_and(|name| name.as_str().unwrap().starts_with("app."))
            })
            .filter(|row| text(row, "kind").ends_with("_check") || text(row, "kind") == "alloc")
            .map(|row| {
                (
                    text(row, "fn").to_string(),
                    text(row, "kind").to_string(),
                    row.get("span").unwrap().to_text(),
                )
            })
            .collect::<Vec<_>>();
        sites.sort();
        sites
    };
    for (mode, flags) in [
        ("fast", &["--profile", "--fast"][..]),
        ("opt", &["--profile"][..]),
    ] {
        let exe = build(&dir, mode, flags);
        let out = Command::new(&exe)
            .env_remove("INGOT_PROFILE")
            .output()
            .unwrap();
        assert!(out.status.success(), "{}", stderr(&out));
        assert_eq!(out.stderr.len(), 333);
        let rows = rows(&exe.with_extension("igprof"), mode);
        assert_eq!(checked(&rows), checked(&cost));
        for kind in ["overflow_check", "bounds_check", "div_check", "shift_check"] {
            assert_eq!(counts(&rows, "app.trial", kind), [3]);
        }
        assert_eq!(
            counts(&rows, "app.main", "loop_entry"),
            [3, 1, 1, 1, 1, 1, 1, 1]
        );
        assert_eq!(
            counts(&rows, "app.main", "loop_iteration"),
            [6, 3, 3, 3, 2, 2, 1, 0]
        );
        assert_eq!(counts(&rows, "app.grab", "alloc"), [4]);
        assert_eq!(counts(&rows, "app.main", "alloc"), [1, 1, 1, 1, 1]);
        assert_eq!(counts(&rows, "std.mem.impl.alloc", "heap_request"), [1, 1]);
        assert_eq!(counts(&rows, "std.mem.impl.alloc", "heap_bytes"), [33, 17]);
        assert_eq!(counts(&rows, "std.str.impl.cmp", "function"), [1]);
        assert!(
            rows.iter()
                .all(|row| !text(row, "fn").starts_with("std.sys."))
        );
        // Only rt.start initializes the clock.
        assert_eq!(counts(&rows, "std.time.impl.init", "function"), [0]);
    }
}
