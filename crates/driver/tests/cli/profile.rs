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
        let (reader, writer) = std::io::pipe().unwrap();
        drop(reader);
        let closed = Command::new(env!("CARGO_BIN_EXE_ingot"))
            .arg("profile")
            .arg(&file)
            .stdout(writer)
            .output()
            .unwrap();
        assert!(closed.status.success() && closed.stderr.is_empty());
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
import std.task;
fn cooperative() { task.yield(); }
inline fn step(x: i64) -> i64 { return x + 1; }
fn work(n: i64) -> i64 {
    var s: i64 = 0;
    for i in 0..n { s += step(i); }
    return s;
}
pub fn main(env: &Env) {
    scope s {
        spawn cooperative() in s;
        let a = spawn work(10000) in s;
        let b = spawn work(10000) in s;
        @assert(a.join() == b.join());
    }
    par for i in 0..100000 { _ = step(i); }
}
"#,
    );
    let fast = build(&dir, "fast", &["--fast", "--profile"]);
    let opt = build(&dir, "opt", &["--profile"]);
    fs::remove_file(dir.join("main.ingot")).unwrap();
    for (mode, exe) in [("fast", fast), ("opt", opt)] {
        let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
        assert!(ir.contains("par_for_pool") && ir.contains("task_spawn_pool"));
        assert!(
            ir.contains("thread_local global i32")
                && ir.contains("call void @ingot_rt_kernel_shutdown()")
        );
        for pooled in [false, true] {
            let output = Command::new(&exe)
                .env_remove("INGOT_PROFILE")
                .env("INGOT_SCHED_WORKERS", if pooled { "3" } else { "1" })
                .env("INGOT_TASK_WORKERS", if pooled { "2" } else { "1" })
                .env("INGOT_KERNEL_WORKERS", if pooled { "4" } else { "1" })
                .output()
                .unwrap();
            assert!(output.status.success(), "{}", stderr(&output));
            assert!(output.stdout.is_empty() && output.stderr.is_empty());
            let rows = rows(&exe.with_extension("igprof"), mode);
            assert_eq!(
                counts(&rows, "std.sys.rt.task_spawn", "spawn_cooperative"),
                [1]
            );
            assert_eq!(
                counts(&rows, "std.sys.rt.offer_cpu", "spawn_cpu"),
                [if pooled { 2 } else { 0 }]
            );
            assert_eq!(total(&rows, "spawn_fallback"), if pooled { 0 } else { 2 });
            assert_eq!(
                counts(&rows, "std.sys.rt.par_for_pool", "kernel_submission"),
                [1]
            );
            assert_eq!(total(&rows, "kernel_shared"), i64::from(pooled));
            assert_eq!(total(&rows, "kernel_caller"), i64::from(!pooled));
            assert_eq!(counts(&rows, "app.step", "function"), [120_000]);
            assert_eq!(counts(&rows, "app.step", "overflow_check"), [120_000]);
            assert_eq!(counts(&rows, "app.work", "loop_entry"), [2]);
            assert_eq!(counts(&rows, "app.work", "loop_iteration"), [20_000]);
            assert_eq!(counts(&rows, "app.main", "loop_entry"), [1]);
            assert_eq!(counts(&rows, "app.main", "loop_iteration"), [100_000]);
            let mut loops = rows.iter().filter(|row| {
                text(row, "fn") == "app.main" && text(row, "kind").starts_with("loop_")
            });
            let body = loops.next().unwrap();
            let entry = loops.next().unwrap();
            assert_eq!(body.get("span"), entry.get("span"));
            assert_eq!(body.get("symbol"), entry.get("symbol"));
        }
    }
}

fn total(rows: &[Json], kind: &str) -> i64 {
    rows.iter()
        .filter(|row| text(row, "kind") == kind)
        .map(|row| row.get("count").unwrap().as_i64().unwrap())
        .sum()
}

#[test]
fn profile_distinguishes_nonempty_submissions_from_direct_paths() {
    let dir = package(
        "profile-batches",
        "name = \"app\"\n",
        r#"import std.Env;
import std.exec;
import std.par;

kernel fn fill(i: Idx, dst: []mut i32) { dst[i] = 42; }
fn size(part: []u8) -> i64 { return part.len; }
fn combine(a: i64, b: i64) -> i64 { return a + b; }
pub fn main(env: &Env) {
    var dst: [513]i32 = @zero;
    dispatch fill(&mut dst[..]) over 0..0 on exec.par;
    dispatch fill(&mut dst[..]) over 0..1 on exec.par;
    dispatch fill(&mut dst[..]) over 0..513 on exec.par;
    @assert(dst[512] == 42);
    @assert(par.map_reduce("".chunks(1), -1, size, combine) == -1);
    @assert(par.map_reduce("abcd".chunks(1), -1, size, combine) == 4);
    var data: [16384]u8 = @zero;
    for i in 0..data.len { data[i] = @wrap(u8, i); }
    par.sort(&mut data[..]);
    par.sort(&mut data[..]);
    @assert(data[0] == 0 && data[16383] == 255);
}
"#,
    );
    for (mode, flags) in [
        ("fast", &["--profile", "--fast"][..]),
        ("opt", &["--profile"][..]),
    ] {
        let exe = build(&dir, mode, flags);
        for workers in ["1", "4"] {
            let output = Command::new(&exe)
                .env_remove("INGOT_PROFILE")
                .env("INGOT_KERNEL_WORKERS", workers)
                .output()
                .unwrap();
            assert!(output.status.success(), "{}", stderr(&output));
            let rows = rows(&exe.with_extension("igprof"), mode);
            assert_eq!(counts(&rows, "app.main", "kernel_submission"), [1, 1, 0]);
            assert_eq!(
                counts(&rows, "std.sys.rt.pool_map_reduce", "kernel_submission"),
                [1]
            );
            assert_eq!(total(&rows, "reduce_direct"), 0);
            assert_eq!(total(&rows, "kernel_busy"), 0);
            assert_eq!(
                total(&rows, "kernel_submission"),
                total(&rows, "kernel_shared") + total(&rows, "kernel_caller")
            );
            let batches = counts(&rows, "std.par.schedule_sort", "kernel_submission");
            if workers == "1" {
                assert_eq!(batches, [0]);
                assert_eq!(total(&rows, "sort_direct"), 1);
                assert_eq!(total(&rows, "kernel_caller"), 3);
            } else {
                // Only the first sort has work to do. The second finds
                // ordered input and takes neither sorting path.
                assert!(batches[0] > 0);
                assert_eq!(counts(&rows, "std.par.schedule_sort", "function"), [1]);
                assert_eq!(total(&rows, "sort_direct"), 0);
                assert_eq!(total(&rows, "kernel_shared"), 2 + batches[0]);
                assert_eq!(total(&rows, "kernel_caller"), 1);
            }
        }
    }
}

#[test]
fn profile_shared_row_handles_more_native_thread_lifetimes_than_private_rows() {
    let dir = package(
        "profile-overflow",
        "name = \"app\"\n",
        r#"import std.Env;
import std.par.map_reduce;
fn size(part: []u8) -> i64 { return part.len; }
fn combine(a: i64, b: i64) -> i64 { return a + b; }
when @target.os == .linux { type Thread = u64; } else { type Thread = *mut u8; }

extern "c" {
    fn pthread_create(out: *mut Thread, attr: *u8, start: extern fn(*mut u8) -> *mut u8, data: *mut u8) -> i32;
    fn pthread_join(handle: Thread, result: *mut *mut u8) -> i32;
}

inline fn tick(i: i64) -> i64 { return i + 1; }

export fn measure_thread(data: *mut u8) -> *mut u8 {
    @assert(map_reduce("abc".chunks(1), -1, size, combine) == 3);
    var x: i64 = 0;
    for _ in 0..1025 { x = tick(x); }
    @assert(x == 1025);
    return data;
}

pub fn main(env: &Env) {
    for _ in 0..40 {
        var threads: [8]Thread = @zero;
        unsafe("join all created threads in this batch, with no shared application data") {
            for i in 0..8 {
                var t: Thread = @zero;
                @assert(pthread_create(&mut t as *mut Thread, @wrap(u64,0) as *u8, measure_thread, @wrap(u64,0) as *mut u8) == 0);
                threads[i] = t;
            }
            for t in threads { @assert(pthread_join(t, @wrap(u64,0) as *mut *mut u8) == 0); }
        }
    }
}
"#,
    );
    let exe = build(&dir, "opt", &["--profile"]);
    let run = Command::new(&exe)
        .env_remove("INGOT_PROFILE")
        .output()
        .unwrap();
    assert!(run.status.success(), "{}", stderr(&run));
    let rows = rows(&exe.with_extension("igprof"), "opt");
    assert_eq!(counts(&rows, "app.tick", "function"), [328_000]);
    assert_eq!(counts(&rows, "app.measure_thread", "function"), [320]);
    assert_eq!(total(&rows, "reduce_direct"), 320);
    assert_eq!(total(&rows, "kernel_submission"), 0);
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

#[test]
fn profile_kernel_sites_count_active_lanes_across_executors_and_helpers() {
    let dir = package(
        "profile-kernels",
        "name = \"app\"\n",
        r#"import std.Env;
import std.exec;
kernel fn advance(n: i32) -> i32 {
    var k: i32 = 0;
    while k < n { k = k +% 1; }
    return k;
}
kernel fn selected(i: Idx, dst: []mut i32) {
    let x = i.pos();
    if (x & 1) != 0 { dst[i] = advance(x & 7); }
}
kernel fn twice(x: i64) -> i64 { return x << 1; }
kernel fn full(i: Idx, src: []mut i64) { src[i] = twice(twice(src[i])); }
pub fn main(env: &Env) {
    var dst: [524]i32 = @zero;
    var src: [524]i64 = @zero;
    dispatch selected(&mut dst[..]) over 2..523 on exec.seq;
    dispatch selected(&mut dst[..]) over 2..523 on exec.simd;
    dispatch selected(&mut dst[..]) over 2..523 on exec.par;
    dispatch selected(&mut dst[..]) over 5..5 on exec.simd;
    dispatch selected(&mut dst[..]) over 5..5 on exec.par;
    dispatch full(&mut src[..]) over 2..523 on exec.simd;
    dispatch full(&mut src[..]) over 2..523 on exec.par;
}
"#,
    );
    for (mode, flags) in [
        ("fast", &["--profile", "--fast"][..]),
        ("opt", &["--profile"][..]),
    ] {
        let exe = build(&dir, mode, flags);
        let run = Command::new(&exe)
            .env_remove("INGOT_PROFILE")
            .env("INGOT_KERNEL_WORKERS", "4")
            .output()
            .unwrap();
        assert!(run.status.success(), "{}", stderr(&run));
        let rows = rows(&exe.with_extension("igprof"), mode);
        // All executors share one set of sites. Odd positions alone call
        // advance, and the retired lanes stop contributing iterations.
        let odd = (2_i64..523).filter(|i| i % 2 == 1);
        let calls = odd.clone().count() as i64 * 3;
        let steps = odd.map(|i| i & 7).sum::<i64>() * 3;
        assert_eq!(counts(&rows, "app.selected", "function"), [521 * 3]);
        assert_eq!(counts(&rows, "app.advance", "function"), [calls]);
        assert_eq!(counts(&rows, "app.advance", "loop_entry"), [calls]);
        assert_eq!(counts(&rows, "app.advance", "loop_iteration"), [steps]);
        // Two lanes per batch and one tail lane. The helper appears twice
        // in both the full-width path and the masked version.
        assert_eq!(counts(&rows, "app.full", "function"), [521 * 2]);
        assert_eq!(counts(&rows, "app.twice", "function"), [521 * 4]);
        assert_eq!(counts(&rows, "app.twice", "shift_check"), [521 * 4]);
        assert_eq!(total(&rows, "kernel_submission"), 2);
    }
}
