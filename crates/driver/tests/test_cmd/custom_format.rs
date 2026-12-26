//! A user printer is reachable through a field or an error line even
//! when there is no explicit method call anywhere in the application.

use super::{BOTH, by_name, command, ingot_test, scratch, scripted_io, text, write};
use std::fs;
use std::path::Path;
use std::process::Command;

fn build(dir: &Path, opt: bool, std: Option<&Path>) -> Command {
    let mut build = command(&["build"], dir);
    if !opt {
        build.arg("--fast");
    }
    if let Some(std) = std {
        build.env("INGOT_STD", std);
    }
    let result = build.output().unwrap();
    assert!(result.status.success(), "{result:?}");
    Command::new(dir.join("target/ingot/prog"))
}

#[test]
fn nested_fields_and_error_lines_find_the_dependency_printer() {
    let dir = scratch("custom");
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
import std.fmt.Formatter;

pub struct Hidden[T] { value: T, pub secret: i64 }
impl[T] Format for Hidden[T] {
    fn format(self: &Hidden[T], out: &mut Formatter) {
        @format(out, "id({:>3})", self.value);
    }
}
struct Trap {}
impl Format for Trap {
    fn format(self: &Trap, out: &mut Formatter) { @panic("private field"); }
}
pub struct Row { pub visible: ?Hidden[i64], hidden: Trap }
pub fn row() -> Row {
    let x = Hidden[i64].{ value: 7, secret: 12345 };
    return Row.{ visible: .some(x), hidden: Trap.{} };
}

pub enum Failure { bad: i64 }
fn code(n: i64) -> i64 { return n + 1; }
impl Format for Failure {
    fn format(self: &Failure, out: &mut Formatter) {
        // The only use of the scheduler is behind an implicit error printer.
        match self {
            .bad(n) => {
                scope s {
                    let work = spawn code(n.*) in s;
                    @format(out, "E{:03}", work.join());
                }
            }
        }
    }
}
pub fn miss() -> void ! Failure { fail .bad(8); }
"#,
    );
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import lib;

pub fn main(env: &Env) -> void ! lib.Failure {
    let row = lib.row();
    @format(env.stdout, "{}|{:>40}\n", row, row) catch _ => { @panic("stdout"); };
    try lib.miss();
}
test "custom failure" { try lib.miss(); }
"#,
    );
    let check = command(&["check", "--all-targets"], &dir).output().unwrap();
    assert!(check.status.success(), "{check:?}");
    for opt in BOTH {
        let run = build(&dir, opt, None).output().unwrap();
        assert_eq!(run.status.code(), Some(1), "{run:?}");
        let row = "Row.{ visible: .some(id(  7)), .. }";
        assert_eq!(run.stdout, format!("{row}|{row:>40}\n").as_bytes());
        assert_eq!(run.stderr, b"error: E009\n");
        let test = ingot_test(&dir, &[], opt);
        assert_eq!(test.code, 1, "{}{}", test.stdout, test.stderr);
        assert_eq!(text(by_name(&test, "custom failure"), "error"), "E009");
    }
    let cost = command(&["cost", "--json"], &dir).output().unwrap();
    assert!(cost.status.success(), "{cost:?}");
    let rows = String::from_utf8(cost.stdout).unwrap();
    assert!(
        rows.contains(r#""kind":"park_point","fn":"prog.main""#),
        "{rows}"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn explicit_borrow_printers_and_forwarding_share_the_destination() {
    let dir = scratch("forward");
    write(&dir, "ingot.toml", "name = \"prog\"\n");
    write(
        &dir,
        "main.ingot",
        r#"
import std.Env;
import std.fmt.Formatter;
import std.io.BufferedWriter;
import std.io.WriteErr;

struct Entry { id: i64 }
impl Format for &Entry {
    fn format(self: & &Entry, out: &mut Formatter) {
        @format(out, "n{:02}", self.id);
    }
}

struct Pair[T] { first: T, second: &dyn Format }
impl[T: Format] Format for Pair[T] {
    fn format(self: &Pair[T], out: &mut Formatter) {
        self.first.format(out);
        out.write("\x00\xff");
        self.second.format(out);
    }
}

pub fn main(env: &Env) -> void ! WriteErr {
    let v = Entry.{ id: 7 };
    let r = &v;
    let maybe: ?&Entry = .some(r);
    let n: i64 = 42;
    let a = Pair[&Entry].{ first: r, second: &n };
    let b = Pair[i64].{ first: n, second: &r };
    let both = [2]&dyn Format.{ &n, &r };
    var storage: [5]u8 = @zero;
    let buf = BufferedWriter.init(env.stdout, &mut storage[..]);
    {
        errdefer { buf.discard(); }
        try @format(buf.writer(), "{}|{}|{}|{}|{}", v, r, maybe, a, b);
        try @format(buf.writer(), "|{}|{:>9}|{:<9}|{:>7}", both, a, b, both[1]);
    }
    try buf.finish();
}
"#,
    );
    for opt in BOTH {
        let run = build(&dir, opt, None).output().unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(
            run.stdout,
            b"Entry.{ id: 7 }|n07|.some(n07)|n07\0\xff42|42\0\xffn07|[42, n07]|  n07\0\xff42|42\0\xffn07  |    n07"
        );
        assert!(run.stderr.is_empty());
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_short_write_then_failure_stops_the_whole_format_operation() {
    // A subsequent syscall succeeds, exposing both retries after failure
    // and an accidentally poisoned destination on a fresh operation.
    let (std, app) = scripted_io(
        &[("let n = ", "write")],
        r#"
static calls: Atomic[i64] = Atomic[i64].init(0);
fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    unsafe("write no more than the readable count supplied by the runtime") {
        let step = calls.add(1, .relaxed);
        if step == 0 && len > 1 { return write(fd, buf, 1); }
        if step == 1 { return 0; }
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
import std.fmt.Formatter;
import std.sync.Atomic;

static visits: Atomic[i64] = Atomic[i64].init(0);
struct Never {}
impl Format for Never {
    fn format(self: &Never, out: &mut Formatter) { @panic("called after failure"); }
}
struct Child { raw: bool }
impl Format for Child {
    fn format(self: &Child, out: &mut Formatter) {
        _ = visits.add(1, .relaxed);
        if self.raw {
            out.write("abcd");
        } else {
            @format(out, "{:04}{}", 7, Never.{});
        }
        out.write("bad");
        @format(out, "{}", Never.{});
    }
}
struct Parent { child: Child }
impl Format for Parent {
    fn format(self: &Parent, out: &mut Formatter) {
        @format(out, "{}{}", self.child, Never.{});
        out.write("bad");
        @format(out, "{}", Never.{});
    }
}
pub fn main(env: &Env) -> u8 ! Never {
    let item = Parent.{ child: Child.{ raw: env.args.len == 1 } };
    if env.args.len == 2 {
        @debug("{}{}END", item, Never.{});
        @assert(visits.load(.relaxed) == 1);
        @debug("+");
        return 0;
    }
    if env.args.len == 3 {
        fail Never.{};
    }
    let result = if env.args.len == 1 {
        @format(env.stdout, "{}{}END", item, Never.{})
    } else {
        @format(env.stdout, "prefix{}", Never.{})
    };
    match result {
        .ok(_) => { @panic("lost the first error"); }
        .err(.failed) => {}
    }
    @assert(visits.load(.relaxed) == if env.args.len == 1 { 1 } else { 0 });
    @format(env.stdout, "+") catch _ => { @panic("new call failed"); };
    return 0;
}
"#,
    );
    for opt in BOTH {
        let mut exe = build(&app, opt, Some(&std));
        // Each new process starts with the same syscall script.
        for (status, stdout, stderr) in [(0, "a+", ""), (0, "", "0+"), (1, "", "e"), (0, "p+", "")]
        {
            let run = exe.output().unwrap();
            assert_eq!(run.status.code(), Some(status), "{run:?}");
            assert_eq!(run.stdout, stdout.as_bytes());
            assert_eq!(run.stderr, stderr.as_bytes());
            exe.arg("next");
        }
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn right_alignment_releases_its_prefix_on_growth_and_write_failures() {
    // The first large field fails while replacing live scratch. The next
    // reaches its width mid-printer, writes three bytes, then fails. Fresh
    // operations must still work with no mappings or error left over.
    let (std, app) = scripted_io(
        &[
            ("return ", "mmap"),
            ("_ = ", "munmap"),
            ("let n = ", "write"),
        ],
        r#"
static live: Atomic[i64] = Atomic[i64].init(0);
static denied: Atomic[bool] = Atomic[bool].init(false);
static calls: Atomic[i64] = Atomic[i64].init(0);

unsafe fn scripted_mmap(
    addr: *mut u8, len: i64, prot: i32, flags: i32, fd: i32, offset: i64,
) -> *mut u8 {
    // Ignore startup's small argument table.
    if len >= 16384 {
        if live.load(.relaxed) > 0 && !denied.swap(true, .relaxed) {
            return @wrap(u64, -1) as *mut u8;
        }
        _ = live.add(len, .relaxed);
    }
    return unsafe("forward the original mapping request") {
        mmap(addr, len, prot, flags, fd, offset)
    };
}
unsafe fn scripted_munmap(addr: *mut u8, len: i64) -> i32 {
    _ = live.add(-len, .relaxed);
    return unsafe("release the same range") { munmap(addr, len) };
}
unsafe fn scripted_write(fd: i32, buf: *u8, len: i64) -> i64 {
    var count = len;
    if fd == 1 {
        let step = calls.add(1, .relaxed);
        if step == 0 { count = 3; @assert(len >= 3); }
        if step == 1 { return 0; }
    }
    return unsafe("write at most the readable count") { write(fd, buf, count) };
}
pub fn pending() -> i64 { return live.load(.relaxed); }
"#,
    );
    write(
        &app,
        "main.ingot",
        r#"
import std.Env;
import std.fmt.Formatter;
import std.io.WriteErr;
import std.sync.Atomic;
import std.sys.macos.pending;

static visits: Atomic[i64] = Atomic[i64].init(0);
struct Chunks {}
impl Format for Chunks {
    fn format(self: &Chunks, out: &mut Formatter) {
        _ = visits.add(1, .relaxed);
        for _ in 0..1200 { out.write("abcdefghijklmnop"); }
    }
}

pub fn main(env: &Env) -> void ! WriteErr {
    let x = Chunks.{};
    match @format(env.stdout, "{:>20000}{}", x, x) {
        .ok(_) => { @panic("expected mapping failure"); }
        .err(.failed) => {}
    }
    @assert(pending() == 0 && visits.load(.relaxed) == 1);
    match @format(env.stdout, "{:>4097}{}", x, x) {
        .ok(_) => { @panic("expected write failure"); }
        .err(.failed) => {}
    }
    @assert(pending() == 0 && visits.load(.relaxed) == 2);
    try @format(env.stdout, "|{:>20000}|{:>4097}|", x, x);
    @assert(pending() == 0 && visits.load(.relaxed) == 4);
}
"#,
    );
    let chunked = "abcdefghijklmnop".repeat(1200);
    let expected = format!("abc|{chunked:>20000}|{chunked}|");
    for opt in BOTH {
        let run = build(&app, opt, Some(&std)).output().unwrap();
        assert!(run.status.success(), "{run:?}");
        assert_eq!(run.stdout, expected.as_bytes());
        assert!(run.stderr.is_empty());
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}
