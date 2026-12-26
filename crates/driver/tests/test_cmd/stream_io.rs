//! Script the raw transfers, leaving task lifetimes, pool threads,
//! notification and cancellation on their real native paths.
use super::{BOTH, command, run_workers, scripted_io, write};
use std::fs;
use std::process::Command;

#[test]
fn streams_lend_live_buffers_and_never_replay_canceled_progress() {
    let (std, app) = scripted_io(
        &[("let n = ", "read"), ("let n = ", "write")],
        r#"
static started: Atomic[i64] = Atomic[i64].init(0);
static proceed: Atomic[i64] = Atomic[i64].init(0);
static finished_io: Atomic[i64] = Atomic[i64].init(0);
static reads: Atomic[i64] = Atomic[i64].init(0);
static writes: Atomic[i64] = Atomic[i64].init(0);

pub(pkg) fn stage() -> i64 { return started.load(.acquire); }
pub(pkg) fn release(step: i64) { proceed.store(step, .release); }
pub(pkg) fn finished() -> i64 { return finished_io.load(.acquire); }
pub(pkg) fn counts() -> (i64, i64) { return (reads.load(.relaxed), writes.load(.relaxed)); }

fn await_peer(step: i64) {
    @assert(!os_main_thread());
    started.store(step, .release);
    while proceed.load(.acquire) < step { os_sleep_ns(100000); }
}

unsafe fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    @assert(fd == 0 && len == 2);
    let n = reads.add(1, .relaxed);
    unsafe("inject EINTR, then write a single byte only after a peer runs") {
        if n == 0 { let errno = errno_ptr() as *mut i32; errno.* = 4; return -1; }
        await_peer(n);
        buf.* = @narrow(u8, n + 100);
        finished_io.store(n, .release);
        return 1;
    }
}

unsafe fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("check the submitted suffix after any cancellation") {
        if fd != 1 { return write(fd, buf, len); }
        let n = writes.add(1, .relaxed);
        if n == 0 { let errno = errno_ptr() as *mut i32; errno.* = 4; return -1; }
        if n == 2 {
            @assert(len == 2 && buf.* == 'c' && @offset(buf, 1).* == 'd');
            return 2;
        }
        @assert(n == 1 || n == 3);
        let step = if n == 1 { 3 } else { 4 };
        await_peer(step);
        @assert(len == 4 && buf.* == 'a' && @offset(buf, 3).* == 'd');
        finished_io.store(step, .release);
        return 2;
    }
}
"#,
    );
    let io = std.join("io.ingot");
    let src = fs::read_to_string(&io).unwrap();
    fs::write(
        io,
        format!(
            r#"import std.sys.posix;
{src}
pub fn stage() -> i64 {{ return posix.stage(); }}
pub fn release(step: i64) {{ posix.release(step); }}
pub fn finished() -> i64 {{ return posix.finished(); }}
pub fn counts() -> (i64, i64) {{ return posix.counts(); }}
"#
        ),
    )
    .unwrap();

    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
import std.io;
import std.io.BufferedWriter;
import std.task;
import std.task.Scope;

fn peer(s: &Scope, n: i64, shared: []u8) {
    while io.stage() != n { task.yield(); }
    if n == 2 || n == 4 {
        s.cancel();
        task.yield();
    }
    @assert(shared[0] == 'a' && shared[3] == 'd');
    io.release(n);
}

pub fn main(env: &Env) {
    let data = [4]u8.{ 'a', 'b', 'c', 'd' };
    var buf = [4]u8.{ 1, 2, 3, 4 };
    scope s {
        spawn peer(s, 1, &data[..]) in s;
        @assert((env.stdin.read(&mut buf[1..3]) catch _ => -1) == 1);
        @assert(buf[1] == 101);
    }
    scope s {
        spawn peer(s, 2, &data[..]) in s;
        match env.stdin.read(&mut buf[1..3]) {
            .err(.canceled) => {}
            else => { @panic("lost cancellation"); }
        }
        @assert(io.finished() == 2 && buf[1] == 102);
    }
    @assert(buf[0] == 1 && buf[2] == 3 && buf[3] == 4);
    scope s {
        spawn peer(s, 3, &data[..]) in s;
        env.stdout.write_all(&data[..]) catch _ => @panic("short write");
    }
    var scratch: [8]u8 = @zero;
    let stream = BufferedWriter.init(env.stdout, &mut scratch[..]);
    stream.writer().write_all(&data[..]) catch _ => @panic("buffer");
    scope s {
        spawn peer(s, 4, &data[..]) in s;
        match stream.flush() {
            .err(.canceled) => {}
            else => { @panic("flush cancellation"); }
        }
        @assert(io.finished() == 4);
    }
    match stream.finish() {
        .err(.canceled) => {}
        else => { @panic("cancellation must remain terminal"); }
    }
    let (r, w) = io.counts();
    @assert(r == 3 && w == 4);
}
"#,
    );
    for opt in BOTH {
        let exe = app.join("streams");
        let mut build = command(&["build"], &app);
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
        for count in ["1", "4"] {
            let out = run_workers(
                Command::new(&exe)
                    .env("INGOT_IO_WORKERS", "1")
                    .env("INGOT_SCHED_WORKERS", count),
                "1",
            );
            assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        }
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn seeded_files_use_the_pool_only_with_peers_and_fail_before_submission() {
    // Run inside the normal seeded harness. Both calls from a child
    // overlap a parked root. With an invalid worker count no transfer
    // should even be attempted there, and normal root I/O must still work.
    let (std, app) = scripted_io(
        &[("let n = ", "read"), ("let n = ", "write")],
        r#"
static file_reads: Atomic[i64] = Atomic[i64].init(0);
static file_writes: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    if !os_main_thread() { _ = file_reads.add(1, .relaxed); }
    return unsafe("forward the submitted descriptor and destination") { read(fd, buf, len) };
}

unsafe fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    if !os_main_thread() { _ = file_writes.add(1, .relaxed); }
    return unsafe("forward the submitted descriptor and source") { write(fd, buf, len) };
}

fn use_files(fs: &Fs) {
    let file = fs.open("src") catch _ => @panic("open");
    var b: [4]u8 = @zero;
    let ok = os_io_workers() == 1;
    match file.read(&mut b[..]) {
        .ok(n) => { @assert(ok && n == 3 && b[1] == 0); }
        .err(.failed) => { @assert(!ok); }
        else => { @panic("unexpected cancellation"); }
    }
    file.close() catch _ => @panic("close");
    let out = fs.create("dst") catch _ => @panic("create");
    match out.writer().write_all(&b[..3]) {
        .ok(_) => { @assert(ok); }
        .err(.failed) => { @assert(!ok); }
        else => { @panic("unexpected cancellation"); }
    }
    out.close() catch _ => @panic("close");
}

test "seeded file pool" {
    let fs = @test_env().env.fs;
    let original = try fs.create("src");
    original.writer().write_all("a\0c") catch _ => @panic("root write");
    try original.close();
    scope s {
        spawn use_files(fs) in s;
    }
    let dst = try fs.open("dst");
    var bytes: [8]u8 = @zero;
    let n = dst.read(&mut bytes[..]) catch _ => @panic("root read");
    try dst.close();
    let expected = if os_io_workers() == 1 { 1 } else { 0 };
    @assert(n == 3 * expected);
    if n > 0 { @assert(bytes[0] == 97 && bytes[1] == 0 && bytes[2] == 99); }
    @assert(file_reads.load(.relaxed) == expected && file_writes.load(.relaxed) == expected);
}
"#,
    );
    let os = std.join("sys/posix.ingot");
    let src = fs::read_to_string(&os).unwrap();
    fs::write(&os, format!("import std.fs.Fs;\n{src}")).unwrap();
    for opt in BOTH {
        for workers in ["0", "1"] {
            let mut test = command(
                &["test", "--seed", "1", "--filter", "seeded file pool"],
                &app,
            );
            if opt {
                test.arg("--opt");
            }
            let run = test
                .arg(&os)
                .env("INGOT_STD", &std)
                .env("INGOT_IO_WORKERS", workers)
                .output()
                .unwrap();
            assert!(
                run.status.success() && String::from_utf8_lossy(&run.stdout).contains("1 passed"),
                "{run:?}"
            );
        }
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn potential_stream_parks_propagate_but_sequential_io_needs_no_scheduler() {
    let app = super::scratch("stream-cost");
    write(&app, "ingot.toml", "name = \"streams\"\n");
    let source = r#"import std.Env;
import std.io;
import std.mem.Heap;

fn show(w: &io.Writer) {
    _ = @format(w, "ok") catch _ => {}; // park
    @debug("done");
}
pub fn main(env: &Env) {
    var lines = io.LineReader[Heap].init(env.stdin, env.heap);
    _ = lines.next() catch _ => .none; // park
    lines.deinit();
    var b: [4]u8 = @zero;
    _ = env.stdin.read(&mut b[..]) catch _ => 0; // park
    let buf = io.BufferedWriter.init(env.stdout, &mut b[..]);
    _ = buf.writer().write_all("x") catch _ => {}; // park
    _ = buf.flush() catch _ => {}; // park
    _ = buf.finish() catch _ => {}; // park
    _ = io.copy(env.stdin, env.stdout, &mut b[..]) catch _ => 0; // park
    show(env.stdout); // park
}
"#;
    write(&app, "main.ingot", source);
    let cost = command(&["cost", "--fast"], &app).output().unwrap();
    assert!(cost.status.success(), "{cost:?}");
    let report = String::from_utf8(cost.stdout).unwrap();
    for (i, line) in source.lines().enumerate() {
        assert_eq!(
            report.contains(&format!("park_point main.ingot:{}:", i + 1)),
            line.ends_with("// park"),
            "{line}\n{report}"
        );
    }
    let exe = app.join("seq");
    let built = command(&["build", "--fast"], &app)
        .arg("-o")
        .arg(&exe)
        .output()
        .unwrap();
    assert!(built.status.success(), "{built:?}");
    let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
    for symbol in [
        "@pthread_create(",
        "@pthread_getspecific(",
        "@ingot_switch(",
        ".task_stream\"(",
    ] {
        assert!(!ir.contains(symbol), "{symbol}");
    }
    fs::remove_dir_all(app).unwrap();
}

#[test]
fn format_only_streams_use_the_hook_but_diagnostics_do_not() {
    let app = super::scratch("stream-format");
    write(&app, "ingot.toml", "name = \"printing\"\n");
    for (case, operation) in [
        ("diagnostic", r#"@debug("ok");"#),
        ("writer", r#"try @format(env.stdout, "ok");"#),
        ("custom", r#"@debug("{}", Report.{ out: env.stdout });"#),
    ] {
        let source = r#"import std.Env;
import std.io.Writer;
import std.io.WriteErr;
import std.fmt.Formatter;
import std.task;

struct Report { out: &Writer }
impl Format for Report {
    fn format(self: &Report, f: &mut Formatter) {
        self.out.write_all("ok") catch _ => @panic("no write");
    }
}
fn peer() { task.yield(); }
pub fn main(env: &Env) -> void ! WriteErr {
    scope s {
        spawn peer() in s;
        OPERATION
    }
}
"#;
        write(&app, "main.ingot", &source.replace("OPERATION", operation));
        let exe = app.join(case);
        let built = command(&["build", "--fast"], &app)
            .arg("-o")
            .arg(&exe)
            .output()
            .unwrap();
        assert!(built.status.success(), "{built:?}");
        let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
        assert_eq!(
            ir.contains(".task_stream\"("),
            case != "diagnostic",
            "{case}"
        );
        let out = Command::new(&exe)
            .env("INGOT_IO_WORKERS", "1")
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
        if case == "diagnostic" {
            assert_eq!(out.stderr, b"ok");
        } else {
            assert_eq!(out.stdout, b"ok");
        }
        if case == "writer" {
            let failed = Command::new(&exe)
                .env("INGOT_IO_WORKERS", "0")
                .output()
                .unwrap();
            assert!(
                !failed.status.success() && failed.stdout.is_empty(),
                "{failed:?}"
            );
        }
    }
    fs::remove_dir_all(app).unwrap();
}
