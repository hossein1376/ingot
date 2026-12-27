//! Force the second ticket to fail before the first admits an item.
use super::{BOTH, check_concurrent_traps, command, isolated_std, run_workers, write};
use std::fs;
use std::process::Command;

#[test]
fn admission_stops_inside_a_range_and_the_next_batch_starts_clean() {
    let (std, app) = isolated_std("try-each-stop");
    // Restrict the gate to an isolated runtime. Waiting inside user code
    // would prevent the compiler from selecting the worker route.
    let file = std.join("sys/rt.ingot");
    let rt = fs::read_to_string(&file).unwrap();
    let site = "fn run_range(ctx: *mut u8, id: i64) {";
    assert_eq!(rt.matches(site).count(), 1);
    let gate = r#"
static second_done: Atomic[bool] = Atomic[bool].init(false);

fn run_range(ctx: *mut u8, id: i64) {
    if id == 0 {
        while !second_done.load(.acquire) { posix.os_sleep_ns(100000); }
    }
    run_original(ctx, id);
    if id == 1 { second_done.store(true, .release); }
}

fn run_original(ctx: *mut u8, id: i64) {
"#;
    fs::write(&file, rt.replace(site, gate)).unwrap();
    write(
        &app,
        "main.ingot",
        r#"import std.Env;
import std.par.enumerate;
import std.par.try_each;
import std.task;

struct Issue {
    index: i64,
    round: i64,
    check: i64,
}

fn visit(xs: []mut u8, round: i64) -> void ! Issue {
    let work = enumerate(xs.chunks_mut(1));
    try try_each(work, fn [round](item: (i64, []mut u8)) -> void ! Issue {
        let (i, part) = item;
        defer { part[0] += 1; }
        if round == 0 && (i == 0 || i == 9) || round > 0 && round % 2 == 0 {
            fail Issue.{ index: i, round: round, check: i * 53 + round };
        }
    });
}

pub fn main(env: &Env) {
    // Ticket 0 waits for ticket 1 to return. The second ticket starts
    // at 8, fails on 9, and must skip the rest of its own range too.
    var xs: [4096]u8 = @zero;
    match visit(&mut xs[..], 0) {
        .err(e) => { @assert(e.index == 9 && e.round == 0 && e.check == 477); }
        else => { @panic("missing error"); }
    }
    for i in 0..xs.len {
        @assert(xs[i] == if i == 8 || i == 9 { 1 } else { 0 });
    }
    for round in 1..66 {
        for i in 0..xs.len { xs[i] = 0; }
        var winner: i64 = -1;
        visit(&mut xs[..], round) catch e => {
            winner = e.index;
            @assert(e.round == round && e.check == winner * 53 + round);
        };
        var done: i64 = 0;
        for x in xs {
            @assert(x <= 1);
            done += x as i64;
        }
        if round % 2 == 1 {
            @assert(winner == -1 && done == xs.len);
        } else {
            @assert(winner >= 0 && xs[winner] == 1);
            @assert(done >= 1 && done <= 2);
        }
        @assert(!task.canceled());
    }
}
"#,
    );
    for opt in BOTH {
        let mut build = command(&["build", "-o", "client"], &app);
        if !opt {
            build.arg("--fast");
        }
        let output = build.env("INGOT_STD", &std).output().unwrap();
        assert!(output.status.success(), "{output:?}");
        let ir = fs::read_to_string(app.join("client.ll")).unwrap();
        assert!(ir.contains("; try_each: pool-eligible reason=compute"));
        let output = run_workers(&mut Command::new(app.join("client")), "2");
        assert!(output.status.success(), "opt={opt}: {output:?}");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn a_bounds_trap_in_a_fallible_callback_still_reports_once() {
    check_concurrent_traps(
        "try_each",
        "main.ingot:5:5",
        r#"import std.Env;
import std.par.try_each;

fn fail_chunk(part: []mut i64) -> void ! i64 {
    part[1] = 9;
    fail 10;
}

pub fn main(env: &Env) {
    var data: [8192]i64 = @zero;
    try_each((&mut data[..]).chunks_mut(1), fail_chunk) catch _ => {};
}
"#,
    );
}
