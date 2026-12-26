//! Verify the execution route on a real scheduler, including the paths
//! where identical results alone cannot distinguish fallback from a post.
use super::{BOTH, command, isolated_std, run_workers, scripted_io, write};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn build(dir: &Path, std: &Path, opt: bool) -> PathBuf {
    let exe = dir.join("client");
    let mut build = command(&["build"], dir);
    if !opt {
        build.arg("--fast");
    }
    let output = build
        .arg("-o")
        .arg(&exe)
        .env("INGOT_STD", std)
        .output()
        .unwrap();
    assert!(output.status.success(), "{output:?}");
    exe
}

#[test]
fn task_workers_overlap_fall_back_at_capacity_and_drain_after_cancel() {
    let (std, dir) = isolated_std("overlap");
    // Stop helpers after taking a job, outside the lock. Two arrivals
    // prove concurrent claims. No timers are used to infer overlap.
    let pool = std.join("sys/jobs.ingot");
    let source = fs::read_to_string(&pool).unwrap();
    let site = "(job.start)(job.args);";
    assert_eq!(source.matches(site).count(), 1);
    let patched = source.replace(site, &format!("gate(); {site}"));
    fs::write(
        &pool,
        format!(
            r#"import std.sync.Atomic;
{patched}
static claims: Atomic[i64] = Atomic[i64].init(0);
static opened: Atomic[bool] = Atomic[bool].init(false);
fn gate() {{
    _ = claims.add(1, .acq_rel);
    while !opened.load(.acquire) {{ macos.os_sleep_ns(100000); }}
}}
pub(pkg) fn arrived() -> i64 {{ return claims.load(.acquire); }}
pub(pkg) fn resume() {{ opened.store(true, .release); }}
"#
        ),
    )
    .unwrap();
    let task = std.join("task.ingot");
    let source = fs::read_to_string(&task).unwrap();
    fs::write(
        &task,
        format!(
            r#"import std.sys.jobs;
{source}
pub fn arrived() -> i64 {{ return jobs.arrived(); }}
pub fn resume() {{ jobs.resume(); }}
"#
        ),
    )
    .unwrap();

    // Distinct places keep all sixteen loans live through the scope.
    let mut vars = String::new();
    let mut spawns = String::new();
    let mut checks = String::new();
    for i in 0..14 {
        vars += &format!("var d{i}: [1]i64 = @zero;\n");
        spawns += &format!("spawn queued(&mut d{i}[..], {}) in s;\n", i + 1);
        checks += &format!("@assert(d{i}[0] == {});\n", i + 1);
    }
    let program = r#"
import std.Env;
import std.task;

fn add(buf: []mut i64, n: i64) { buf[0] += n; }
fn queued(buf: []mut i64, n: i64) {
    // Both workers are held by the first two claims until after cancel.
    if task.canceled() { add(buf, n); }
}
fn update(buf: []mut i64, n: i64) -> i64 {
    add(buf, n);
    return buf[0] + 1;
}

pub fn main(env: &Env) {
    @assert(!task.set_workers(0) && !task.set_workers(17));
    @assert(task.set_workers(2));
    var a: [1]i64 = @zero;
    var b: [1]i64 = @zero;
    var c: [1]i64 = @zero;
    VARIABLES
    scope s {
        let x = spawn update(&mut a[..], 41) in s;
        let y = spawn update(&mut b[..], 42) in s;
        DETACHED
        @assert(!task.set_workers(4));
        while task.arrived() < 2 { task.yield(); }
        let z = spawn update(&mut c[..], 43) in s;
        @assert(z.join() == 44);
        @assert(task.arrived() == 2);
        select {
            _ = x.wait() => { @panic("early result"); }
            timer = env.clock.after_ms(1) => {
                _ = timer catch _ => { @panic("timer"); };
            }
        }
        s.cancel();
        task.yield();
        select {
            _ = x.wait() => { @panic("premature completion"); }
            _ = y.wait() => { @panic("premature completion"); }
            else => {}
        }
        task.resume();
        x.wait();
        x.wait();
        @assert(x.join() == 42);
        @assert(y.join() == 43);
    }
    @assert(task.arrived() == 16);
    @assert(a[0] == 41 && b[0] == 42 && c[0] == 43);
    CHECKS
    // Reuse the record cache and exercise wraparound of both queues.
    for i in 0..48 {
        scope s {
            let child = spawn update(&mut a[..], 1) in s;
            select { _ = child.wait() => {} }
            @assert(child.join() == i + 43);
        }
    }
    @assert(task.arrived() == 64);
}
"#
    .replace("VARIABLES", &vars)
    .replace("DETACHED", &spawns)
    .replace("CHECKS", &checks);
    write(&dir, "main.ingot", &program);
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let out = run_workers(&mut Command::new(exe), "1");
        assert!(out.status.success(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn task_workers_roll_back_partial_startup_and_preserve_replay_and_small_stacks() {
    let (std, dir) = scripted_io(
        &[
            ("let result = ", "pthread_create"),
            ("must_succeed(", "pthread_join"),
        ],
        r#"
static attempts: Atomic[i64] = Atomic[i64].init(0);
pub(pkg) fn attempted() -> i64 { return attempts.load(.acquire); }

unsafe fn scripted_pthread_create(
    out: *mut *mut u8, attr: *u8,
    start: extern fn(*mut u8) -> *mut u8, data: *mut u8,
) -> i32 {
    if attempts.add(1, .acq_rel) >= 2 {
        unsafe("report the failed start") { _ = write(2, "f".ptr, 1); }
        return 11;
    }
    return unsafe("forward the thread start") { pthread_create(out, attr, start, data) };
}

unsafe fn scripted_pthread_join(handle: *mut u8, result: *mut *mut u8) -> i32 {
    unsafe("mark each successful join") {
        let rc = pthread_join(handle, result);
        if rc == 0 { _ = write(2, "j".ptr, 1); }
        return rc;
    }
}
"#,
    );
    let task = std.join("task.ingot");
    let source = fs::read_to_string(&task).unwrap();
    fs::write(
        &task,
        format!(
            r#"import std.sys.macos;
{source}
pub fn attempted() -> i64 {{ return macos.attempted(); }}
"#
        ),
    )
    .unwrap();
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;
import std.task;

fn inc(dst: []mut i64) -> i64 {
    dst[0] += 1;
    return if task.canceled() { -dst[0] } else { dst[0] };
}
fn check() {
    var data: [1]i64 = @zero;
    for i in 0..16 {
        scope s {
            if i % 2 == 0 { s.cancel(); }
            let t = spawn inc(&mut data[..]) in s;
            let signed = if i % 2 == 0 { -(i + 1) } else { i + 1 };
            @assert(t.join() == signed);
        }
    }
    @assert(data[0] == 16);
}

pub fn main(env: &Env) { check(); }

test "seeded routing" {
    _ = task.set_workers(2);
    check();
    @assert(task.attempted() == 0);
}
"#,
    );
    for opt in BOTH {
        write(&dir, "ingot.toml", "name = \"prog\"\n");
        let exe = build(&dir, &std, opt);
        for (workers, expected) in [
            (None, ""),
            (Some("1"), ""),
            (Some("0"), ""),
            (Some("17"), ""),
            (Some("x"), ""),
            (Some("2"), "jj"),
            (Some("3"), "fjj"),
        ] {
            let mut cmd = Command::new(&exe);
            cmd.env_remove("INGOT_TASK_WORKERS");
            if let Some(n) = workers {
                cmd.env("INGOT_TASK_WORKERS", n);
            }
            let out = run_workers(&mut cmd, "1");
            assert!(out.status.success(), "{workers:?} {out:?}");
            assert_eq!(out.stderr, expected.as_bytes(), "{workers:?}");
        }
        let mut tests = command(&["test", "--seed", "713"], &dir);
        if opt {
            tests.arg("--opt");
        }
        let out = tests
            .env("INGOT_STD", &std)
            .env("INGOT_TASK_WORKERS", "2")
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
        write(
            &dir,
            "ingot.toml",
            "name = \"prog\"\n[runtime]\ntask_stack = \"240KiB\"\n",
        );
        let exe = build(&dir, &std, opt);
        let out = run_workers(Command::new(exe).env("INGOT_TASK_WORKERS", "2"), "1");
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn task_workers_use_cooperative_polling_if_no_helper_tls_key_is_available() {
    let (std, dir) = scripted_io(
        &[
            ("status = ", "pthread_key_create"),
            ("let result = ", "pthread_create"),
        ],
        r#"
static keys: Atomic[i64] = Atomic[i64].init(0);
unsafe fn scripted_pthread_key_create(key: *mut u64, destructor: *mut u8) -> i32 {
    if keys.add(1, .acq_rel) == 0 {
        return unsafe("provide the dispatcher's TLS slot") {
            pthread_key_create(key, destructor)
        };
    }
    unsafe("report that no more keys are available") { _ = write(2, "k".ptr, 1); }
    return 11;
}
unsafe fn scripted_pthread_create(
    out: *mut *mut u8, attr: *u8,
    start: extern fn(*mut u8) -> *mut u8, data: *mut u8,
) -> i32 {
    unsafe("unexpected worker startup") { _ = write(2, "w".ptr, 1); }
    return 11;
}
"#,
    );
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;
import std.task;
pub fn main(env: &Env) {
    @assert(task.set_workers(2));
    scope yes {
        yes.cancel();
        let a = spawn task.canceled() in yes;
        @assert(a.join());
    }
    scope no {
        let b = spawn task.canceled() in no;
        @assert(!b.join());
    }
}
"#,
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let out = run_workers(&mut Command::new(exe), "1");
        assert!(out.status.success(), "{out:?}");
        assert_eq!(out.stderr, b"k");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn task_workers_report_a_single_bounds_trap_at_the_faulting_expression() {
    let dir = super::scratch("task-trap");
    write(&dir, "ingot.toml", "name = \"trap\"\n");
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;

fn fail_at(src: []u8) -> u8 {
    return src[1];
}

pub fn main(env: &Env) {
    scope s {
        let a = spawn fail_at("A") in s;
        let b = spawn fail_at("B") in s;
        if env.args.len == 2 {
            _ = env.args[2];
        }
        _ = a.join();
        _ = b.join();
    }
}
"#,
    );
    let std = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std");
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let child = b"main.ingot:4:12: trap T01: index 1 out of bounds for length 1\n";
        let parent = b"main.ingot:12:17: trap T01: index 2 out of bounds for length 2\n";
        for workers in ["1", "2", "12"] {
            let out = run_workers(Command::new(&exe).env("INGOT_TASK_WORKERS", workers), "1");
            assert_eq!(out.status.code(), Some(101), "{out:?}");
            assert_eq!(out.stderr, child);
            // A failing dispatcher can race either helper.
            let out = run_workers(
                Command::new(&exe)
                    .env("INGOT_TASK_WORKERS", workers)
                    .arg("race"),
                "1",
            );
            assert_eq!(out.status.code(), Some(101), "{out:?}");
            assert!(out.stderr == child || out.stderr == parent, "{out:?}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn task_workers_cancel_in_flight_and_reuse_polling_slots() {
    let (std, dir) = isolated_std("poll-slots");
    // Count polls inside std in this build only. Hold helpers just after
    // observing cancellation to check that a request cannot retire a task.
    let path = std.join("task.ingot");
    let src = fs::read_to_string(&path).unwrap();
    let site = "pub fn canceled() -> bool {\n    return rt.task_canceled();\n}";
    assert!(src.contains(site));
    let shim = r#"
static started: Atomic[i64] = Atomic[i64].init(0);
static stopped: Atomic[i64] = Atomic[i64].init(0);
static blocked: Atomic[bool] = Atomic[bool].init(true);

pub fn canceled() -> bool {
    let result = rt.task_canceled();
    if result {
        _ = stopped.add(1, .release);
        while blocked.load(.acquire) { macos.os_sleep_ns(100000); }
    } else {
        _ = started.add(1, .release);
    }
    return result;
}
pub fn active_polls() -> i64 { return started.load(.acquire); }
pub fn observed() -> i64 { return stopped.load(.acquire); }
pub fn resume() { blocked.store(false, .release); }
"#;
    fs::write(
        &path,
        format!("import std.sys.macos;\n{}", src.replace(site, shim)),
    )
    .unwrap();
    write(
        &dir,
        "main.ingot",
        r#"import std.Env;
import std.task;

fn check() -> bool { return task.canceled(); }
fn spin(data: []mut i64) -> i64 {
    var count: i64 = 0;
    while !check() { count += 1; }
    data[0] += 1;
    return count;
}
fn result() -> i64 { return if check() { 7 } else { 11 }; }

pub fn main(env: &Env) {
    @assert(task.set_workers(2));
    var data: [1]i64 = @zero;
    var more: [1]i64 = @zero;
    scope separate {
        scope outer {
            scope inner {
                let live = spawn spin(&mut data[..]) in inner;
                while task.active_polls() < 2 { task.yield(); }
                // Occupy both helpers. The pending job in the enclosing,
                // uncanceled scope must survive the scan unmodified.
                let second = spawn spin(&mut more[..]) in inner;
                let other = spawn result() in separate;
                outer.cancel();
                while task.observed() < 2 { task.yield(); }
                select {
                    _ = live.wait() => { @panic("request retired the task"); }
                    else => {}
                }
                // New work in a canceled scope inherits the signal.
                let late = spawn result() in inner;
                task.resume();
                live.wait();
                @assert(live.join() >= 2);
                _ = second.join();
                @assert(late.join() == 7);
                @assert(other.join() == 11);
            }
        }
    }
    @assert(data[0] == 1 && more[0] == 1);
    // Repeatedly reuse both the task and cancellation storage.
    for i in 0..64 {
        scope s {
            if i % 2 == 0 { s.cancel(); }
            let child = spawn result() in s;
            let expect: i64 = if i % 2 == 0 { 7 } else { 11 };
            @assert(child.join() == expect);
        }
    }
}
"#,
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let out = run_workers(&mut Command::new(&exe), "1");
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}
