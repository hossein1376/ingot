//! Exercise real pinned dispatchers, including the gap before publishing a wait.
use super::{BOTH, command, isolated_std, run_workers, write};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn build(dir: &Path, std: &Path, opt: bool) -> PathBuf {
    let exe = dir.join("client");
    let mut compile = command(&["build"], dir);
    if !opt {
        compile.arg("--fast");
    }
    let out = compile
        .arg("-o")
        .arg(&exe)
        .env("INGOT_STD", std)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    exe
}

#[test]
fn pinned_dispatchers_retry_a_racing_poll_and_join_before_exit() {
    let (std, dir) = isolated_std("pinned");
    // While the child's first empty receive is between poll and park,
    // force a complete send from the root. The sender never yields here.
    let rt = std.join("sys/rt.ingot");
    let source = fs::read_to_string(&rt).unwrap();
    let site = "fn park_observed(event: Event, key: *u8, generation: u64) {";
    assert_eq!(source.matches(site).count(), 1);
    let patched = source.replace(
        site,
        &format!("{site} if event == .select_wait {{ gate(); }}"),
    );
    let joined = "posix.os_join_worker(s.*.dispatchers[i].handle);";
    assert_eq!(patched.matches(joined).count(), 1);
    let patched = patched.replace(joined, &format!("{joined} _ = os_write(2, \"j\".ptr, 1);"));
    fs::write(
        &rt,
        format!(
            r#"{patched}
static phase: Atomic[i64] = Atomic[i64].init(0);
fn gate() {{
    if let .ok(_) = phase.compare_exchange(0, 1, .acq_rel, .relaxed) {{
        while phase.load(.acquire) == 1 {{ os_sleep_ns(10000); }}
    }}
}}
pub(pkg) fn observed() -> bool {{ return phase.load(.acquire) == 1; }}
pub(pkg) fn sent() {{ phase.store(2, .release); }}
pub(pkg) fn dispatcher_count() -> i64 {{
    let s = sched();
    lock(s);
    defer {{ unlock(s); }}
    unsafe("read startup count under scheduler lock") {{ return s.*.count; }}
}}
"#
        ),
    )
    .unwrap();
    let task = std.join("task.ingot");
    let source = fs::read_to_string(&task).unwrap();
    fs::write(
        &task,
        format!(
            r#"{source}
pub fn observed() -> bool {{ return rt.observed(); }}
pub fn sent() {{ rt.sent(); }}
pub fn dispatcher_count() -> i64 {{ return rt.dispatcher_count(); }}
"#
        ),
    )
    .unwrap();
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.mem.Heap;
import std.sync.Chan;
import std.sync.ChanErr;
import std.task;

type Queue = Chan[i64, Heap];
when @target.os == .linux {
    extern "c" { fn pthread_self() -> u64; }
} else {
    extern "c" { fn pthread_self() -> *mut u8; }
}
fn tid() -> u64 {
    return unsafe("pthread_self takes no arguments") { pthread_self() as u64 };
}

fn consume(q: &Queue, parent: u64) -> i64 {
    let worker = tid();
    @assert(worker != parent);
    var total: i64 = 0;
    for _ in 0..128 {
        let value = q.recv() catch _ => { @panic("recv"); };
        task.yield();
        @assert(tid() == worker);
        total += value;
    }
    return total;
}
fn identity(x: i64) -> i64 { task.yield(); return x; }

pub fn main(env: &Env) -> void ! ChanErr {
    if env.args.len > 1 {
        @assert(task.set_dispatchers(16));
        @assert(task.set_dispatchers(3));
        @assert(!task.set_dispatchers(0) && !task.set_dispatchers(17));
    }
    let q = try Queue.init(env.heap, 1);
    defer { q.deinit(); }
    let root = tid();
    scope s {
        let t = spawn consume(&q, root) in s;
        @assert(!task.set_dispatchers(1));
        while !task.observed() {}
        for i in 0..128 {
            q.send(i) catch _ => { @panic("send"); };
            if i == 0 { task.sent(); }
        }
        t.wait();
        t.wait();
        @assert(t.join() == 8128);
        @assert(tid() == root);
        for i in 0..128 {
            let child = spawn identity(i) in s;
            @assert(child.join() == i);
        }
    }
}

test "seeded scheduling stays local" {
    @assert(!task.set_dispatchers(2));
    scope s {
        let child = spawn identity(5) in s;
        @assert(task.dispatcher_count() == 1);
        @assert(child.join() == 5);
    }
}
"#,
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        for workers in [2, 4] {
            let out = run_workers(
                Command::new(&exe).env("INGOT_SCHED_WORKERS", workers.to_string()),
                "1",
            );
            assert!(out.status.success(), "{out:?}");
            assert_eq!(out.stderr, vec![b'j'; workers - 1]);
        }
        let out = run_workers(
            Command::new(&exe)
                .env("INGOT_SCHED_WORKERS", "1")
                .arg("override"),
            "1",
        );
        assert!(out.status.success(), "{out:?}");
        assert_eq!(out.stderr, b"jj");
        let mut replay = command(&["test", "--seed", "37"], &dir);
        if opt {
            replay.arg("--opt");
        }
        let out = replay
            .env("INGOT_STD", &std)
            .env("INGOT_SCHED_WORKERS", "4")
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn secondary_dispatcher_uses_its_own_signal_stack() {
    let (std, dir) = isolated_std("dispatcher-overflow");
    let source = include_str!("../../../../conformance/concurrency/stack_exhausted.ingot").replace(
        "return task.join();",
        "while env.args.len > 0 {} return task.join();",
    );
    // The root cannot dispatch. The only child must run on worker one.
    write(&dir, "main.ingot", &source);
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let out = run_workers(Command::new(exe).env("INGOT_SCHED_WORKERS", "2"), "1");
        assert_eq!(out.status.code(), Some(101), "{out:?}");
        assert_eq!(out.stderr, b"<runtime>:0:0: trap T11: stack exhausted\n");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn concurrent_kernel_submission_preserves_each_callers_chunks() {
    let (std, dir) = isolated_std("kernel-contention");
    // Hold the first submission at the busy flag until the other task
    // has to run inline. Neither needs a timer or an assumed task order.
    let pool = std.join("sys/workers.ingot");
    let src = fs::read_to_string(&pool).unwrap();
    let acquire = "defer { busy.store(false, .release); }";
    let collision = "fail .busy;";
    assert_eq!(src.matches(acquire).count(), 1);
    assert_eq!(src.matches(collision).count(), 1);
    let src = src
        .replace(
            acquire,
            &format!("{acquire} while !collided.load(.acquire) {{ posix.os_sleep_ns(100000); }}"),
        )
        .replace(
            collision,
            "@assert(!configure(1)); collided.store(true, .release); fail .busy;",
        );
    fs::write(
        pool,
        format!("{src}\nstatic collided: Atomic[bool] = Atomic[bool].init(false);\n"),
    )
    .unwrap();
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.par.set_kernel_workers;

fn fill(data: []mut i64, factor: i64) {
    par (grain: 17) for i, x in data {
        x.* += (i + 1) * factor;
    }
}

fn compute(factor: i64) {
    var data: [1031]i64 = @zero;
    fill(&mut data[..], factor);
    for i in 0..data.len {
        @assert(data[i] == (i + 1) * factor);
    }
}

pub fn main(env: &Env) {
    @assert(set_kernel_workers(2));
    scope s {
        spawn compute(3) in s;
        compute(7);
    }
    compute(9);
}
"#,
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        let out = run_workers(
            Command::new(exe)
                .env("INGOT_SCHED_WORKERS", "2")
                .env("INGOT_TASK_WORKERS", "1"),
            "2",
        );
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn nested_scopes_cancel_once_and_return_the_original_linear_values() {
    let dir = super::scratch("scheduler-handoff");
    let std = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        include_str!("../data/scheduler_handoff.ingot"),
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        for count in ["1", "2", "4"] {
            let out = run_workers(
                Command::new(&exe)
                    .env("INGOT_SCHED_WORKERS", count)
                    .env("INGOT_TASK_WORKERS", "2"),
                "1",
            );
            assert!(
                out.status.success(),
                "dispatchers={count}, opt={opt}: {out:?}"
            );
            assert!(out.stderr.is_empty(), "{out:?}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn channel_and_mutex_waits_are_visible_to_cost() {
    let dir = super::scratch("scheduler-cost");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    let source = r#"import std.mem.Heap;
import std.sync.Chan;
import std.sync.Mutex;
fn send(q: &Chan[i64, Heap]) { q.send(1) catch _ => {}; } // park
fn forward(q: &Chan[i64, Heap]) { send(q); } // park
fn take(q: &Chan[i64, Heap]) -> i64 { return q.recv() catch _ => 42; } // park
fn hold(m: &Mutex[i64]) { let g = m.lock(); g.unlock(); } // park
fn offer(q: &Chan[i64, Heap]) { q.try_send(1) catch _ => {}; }
fn probe(q: &Chan[i64, Heap]) { _ = q.try_recv() catch _ => .none; }
"#;
    write(&dir, "main.ingot", source);
    for opt in BOTH {
        let mut cost = command(&["cost"], &dir);
        if !opt {
            cost.arg("--fast");
        }
        let out = cost.output().unwrap();
        assert!(out.status.success(), "{out:?}");
        let text = String::from_utf8(out.stdout).unwrap();
        for (i, line) in source.lines().enumerate() {
            assert_eq!(
                text.contains(&format!("park_point main.ingot:{}:", i + 1)),
                line.ends_with("// park"),
                "{line}: {text}"
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn fresh_children_are_claimed_once_from_the_correct_end() {
    let dir = super::scratch("scheduler-steal");
    let std = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.sync.Atomic;
import std.task;

fn hold(gate: &Atomic[i64]) {
    gate.store(1, .release);
    while gate.load(.acquire) == 1 {}
}

fn check(count: &Atomic[i64], expected: i64) {
    @assert(task.canceled());
    @assert(count.add(1, .acq_rel) == expected);
}

fn order() {
    let gate = Atomic[i64].init(0);
    let local = Atomic[i64].init(0);
    let stolen = Atomic[i64].init(0);
    scope outer {
        spawn hold(&gate) in outer;
        while gate.load(.acquire) == 0 {}
        // Only the owner can run. The 32nd fresh turn takes the oldest
        // task so that an unbounded stream of new siblings can't hide it.
        scope wave {
            for id in 0..40 {
                let rank = if id == 0 { 31 } else if id <= 8 { 40 - id } else { 39 - id };
                spawn check(&local, rank) in wave;
            }
            wave.cancel();
        }
        @assert(local.load(.acquire) == 40);
        // Now only the thief can run. It must drain the other end.
        scope remote {
            for id in 0..40 {
                spawn check(&stolen, id) in remote;
            }
            remote.cancel();
            gate.store(2, .release);
            while stolen.load(.acquire) != 40 {}
        }
    }
}

fn mark(seen: &Atomic[u64], id: i64) {
    let bit: u64 = 1 << id;
    @assert((seen.or(bit, .acq_rel) & bit) == 0);
}

fn thief(seen: &Atomic[u64], gate: &Atomic[i64], id: i64) {
    _ = gate.add(1, .acq_rel);
    while gate.load(.acquire) < 4 {}
    mark(seen, id);
}

fn finish(seen: &Atomic[u64], payload: [16]i64) -> i64 {
    mark(seen, 63);
    task.yield();
    return payload[0] + payload[15];
}

fn race() {
    for _ in 0..32 {
        let gate = Atomic[i64].init(0);
        let seen = Atomic[u64].init(0);
        scope s {
            // Each of the three peers takes one task and cannot take a
            // second before the whole batch is enqueued.
            for id in 0..3 { spawn thief(&seen, &gate, id) in s; }
            while gate.load(.acquire) != 3 {}
            for id in 3..63 { spawn mark(&seen, id) in s; }
            // This copy is too large to hold the scheduler lock while
            // filling it. The record must be complete before publication.
            var payload: [16]i64 = @zero;
            payload[0] = 20;
            payload[15] = 43;
            let last = spawn finish(&seen, payload) in s;
            payload[0] = 0;
            gate.store(4, .release);
            @assert(last.join() == 63);
        }
        @assert(seen.load(.acquire) == 18446744073709551615);
    }
}

pub fn main(env: &Env) {
    if env.args.len == 1 { order(); } else { race(); }
}
"#,
    );
    for opt in BOTH {
        let exe = build(&dir, &std, opt);
        for count in ["2", "4"] {
            let mut cmd = Command::new(&exe);
            if count == "4" {
                cmd.arg("race");
            }
            let out = run_workers(
                cmd.env("INGOT_SCHED_WORKERS", count)
                    .env("INGOT_TASK_WORKERS", "1"),
                "1",
            );
            assert!(out.status.success(), "workers={count}, opt={opt}: {out:?}");
            assert!(out.stderr.is_empty(), "{out:?}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}
