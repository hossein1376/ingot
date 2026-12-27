//! Observe actual pool callbacks without granting user code extra worker effects.
use super::{
    BOTH, Run, check_concurrent_traps, command, covered, isolated_std, run_workers, scratch, text,
    write,
};
use std::fs;
use std::path::Path;
use std::process::Command;

fn build_and_run(dir: &Path, file: &str, opt: bool) -> (String, Run) {
    let mut build = command(&["build", file, "-o", "run"], dir);
    let mut cost = command(&["cost", "--json", file], dir);
    if !opt {
        build.arg("--fast");
        cost.arg("--fast");
    }
    let out = build.output().unwrap();
    assert!(out.status.success(), "{out:?}");
    for workers in ["1", "4"] {
        let out = run_workers(&mut Command::new(dir.join("run")), workers);
        assert!(out.status.success(), "{out:?}");
    }

    let ir = fs::read_to_string(dir.join("run.ll")).unwrap();
    let run = Run::of(&cost.output().unwrap(), true);
    assert_eq!(run.code, 0, "{} {}", run.stdout, run.stderr);
    (ir, run)
}

#[test]
fn direct_chunk_loop_workers_match_cost_and_preserve_remainders() {
    let dir = scratch("direct-chunk-loops");
    let src = include_str!("../ir/chunk_loops.ingot");
    write(&dir, "loops.ingot", src);
    let expected = [
        ("calls_task", "polling"),
        ("custom", "unsupported_split"),
        ("fill", "compute"),
        ("generic", "generic"),
        ("indirect", "indirect"),
        ("inspect", "compute"),
        ("omitted", "compute"),
        ("oversized", "unsupported_data"),
        ("suspends", "yield_or_park"),
        ("unchecked", "unsafe_or_foreign"),
    ];
    for opt in BOTH {
        let (ir, run) = build_and_run(&dir, "loops.ingot", opt);
        let body = |needle: &str| {
            ir.split("\ndefine ")
                .find(|b| {
                    let name = b.lines().next().unwrap();
                    name.contains(needle) && !name.contains(" chunk}")
                })
                .unwrap_or_else(|| panic!("no function containing {needle}"))
        };
        assert!(body("loops.bump\"").contains(".pool_trap\"("));
        assert!(body("loops.fill.{par for").contains(".pool_trap\"("));
        let routed: Vec<_> = run
            .lines
            .iter()
            .filter(|r| r.get("route").is_some())
            .collect();
        assert_eq!(routed.len(), expected.len(), "{}", run.stdout);
        for (row, (name, reason)) in routed.iter().zip(expected) {
            let pool = reason == "compute";
            let route = if pool { "pool-eligible" } else { "inline" };
            assert_eq!(text(row, "kind"), "park_point");
            assert_eq!(text(row, "fn"), format!("loops.{name}"));
            assert_eq!(text(row, "route"), route);
            assert_eq!(text(row, "reason"), reason);
            assert!(covered(row.get("span").unwrap(), src).starts_with("par"));
            let caller = body(&format!(
                "loops.{name}{}",
                if name == "generic" { "3:i64" } else { "\"" }
            ));
            assert!(
                caller.contains(&format!("; par_for: {route} reason={reason}")),
                "{caller}"
            );
            assert_eq!(caller.contains(".par_for_pool\"("), pool, "{caller}");
            assert_eq!(caller.contains(".par_for_split"), !pool, "{caller}");
        }
    }
    // Cost also has the checked bodies before there is an executable entry.
    let (library, _) = src.split_once("pub fn main").unwrap();
    write(
        &dir,
        "loops.ingot",
        library.trim_start_matches("import std.Env;"),
    );
    let run = command(
        &["cost", "--fast", "--fn", "loops.fill", "loops.ingot"],
        &dir,
    )
    .output()
    .unwrap();
    assert!(run.status.success(), "{run:?}");
    assert!(
        String::from_utf8(run.stdout)
            .unwrap()
            .contains("route=pool-eligible reason=compute")
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn for_each_specializes_only_checked_named_callbacks_per_call_site() {
    let dir = scratch("for-each-callbacks");
    let src = include_str!("../ir/for_each.ingot");
    write(&dir, "each.ingot", src);
    let cases: &[(&str, &[&str])] = &[
        ("custom", &["unsupported_split"]),
        ("generic", &["generic"]),
        ("indirect", &["indirect", "indirect"]),
        ("opaque", &["generic", "unsafe_or_foreign", "indirect"]),
        (
            "safe_same_instance",
            &["compute", "yield_or_park", "compute", "polling"],
        ),
        ("shared", &["compute"]),
        ("suffix", &["compute"]),
    ];
    for opt in BOTH {
        let (ir, run) = build_and_run(&dir, "each.ingot", opt);
        let body = |name: &str| {
            let prefix = format!(":each.{name}");
            ir.split("\ndefine ")
                .find(|b| {
                    let line = b.lines().next().unwrap();
                    line.contains(&prefix) && !line.contains(".{")
                })
                .unwrap_or_else(|| panic!("missing function {name}"))
        };
        assert!(body("add").contains(".pool_trap\"("));
        assert!(body("bump").contains(".pool_trap\"("));
        assert!(!body("suspends").contains(".pool_trap\"("));
        assert!(!body("main").contains("; for_each:"));

        let mut rows = run.lines.iter().filter(|r| r.get("route").is_some());
        for &(name, reasons) in cases {
            let caller = body(name);
            let mut routes = caller
                .lines()
                .filter_map(|l| l.split_once("; for_each: ").map(|p| p.1));
            // Validation guards put pool calls in continuation blocks,
            // which need not be emitted in source order.
            let expected_pool = reasons.iter().filter(|&&r| r == "compute").count();
            assert_eq!(
                caller.matches("std.sys.rt.par_for_pool").count(),
                expected_pool,
                "{caller}"
            );
            assert_eq!(
                caller.matches("std.par.for_each").count(),
                reasons.len() - expected_pool,
                "{caller}"
            );
            for &reason in reasons {
                let route = if reason == "compute" {
                    "pool-eligible"
                } else {
                    "inline"
                };
                let row = rows
                    .next()
                    .unwrap_or_else(|| panic!("missing {name}: {}", run.stdout));
                assert_eq!(text(row, "kind"), "park_point");
                assert_eq!(text(row, "fn"), format!("each.{name}"));
                assert_eq!(text(row, "route"), route);
                assert_eq!(text(row, "reason"), reason);
                assert!(covered(row.get("span").unwrap(), src).starts_with("visit("));
                assert_eq!(routes.next().unwrap(), format!("{route} reason={reason}"));
            }
            assert!(routes.next().is_none(), "{caller}");
        }
        assert!(rows.next().is_none(), "{}", run.stdout);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn shared_and_mutable_chunk_workers_overlap() {
    let (std, app) = isolated_std("chunk-overlap");
    // Each eligible nonempty submission has two jobs. Hold the first range callback
    // until a second one arrives. A serial dispatcher would time out in
    // run_workers. An inline loop cannot change the count at all.
    let file = std.join("sys/rt.ingot");
    let rt = fs::read_to_string(&file).unwrap();
    let site = "fn run_range(ctx: *mut u8, id: i64) {";
    assert_eq!(rt.matches(site).count(), 1);
    let gate = r#"
static arrivals: Atomic[i64] = Atomic[i64].init(0);
pub(pkg) fn probe_count() -> i64 { return arrivals.load(.acquire); }

fn run_range(ctx: *mut u8, id: i64) {
    let ticket = arrivals.add(1, .acq_rel);
    if ticket % 2 == 0 {
        while probe_count() < ticket + 2 { posix.os_sleep_ns(100000); }
    }
"#;
    fs::write(&file, rt.replace(site, gate)).unwrap();
    let file = std.join("par.ingot");
    let mut par = fs::read_to_string(&file).unwrap();
    par.push_str("\npub fn probe_count() -> i64 { return rt.probe_count(); }\n");
    fs::write(file, par).unwrap();
    write(
        &app,
        "main.ingot",
        r#"import std.Env;
import std.par.for_each;
import std.par.probe_count;
import std.par.set_kernel_workers;
import std.task;

fn observe(xs: []i64) {
    par (grain: 1) for i, part in xs.chunks(3) {
        _ = part[i];
    }
}

fn update(xs: []mut i64, src: []i64) {
    par (grain: 1) for i, part in xs.chunks_mut(3) {
        part[0] += src[i];
    }
}

fn inspect(part: []i64) {
    _ = part[part.len - 1];
}

fn mark(part: []mut i64) {
    part[part.len - 1] += part.len;
}

fn suspend(part: []mut i64) {
    task.yield();
    part[0] += 1;
}

pub fn main(env: &Env) {
    var data: [5]i64 = @zero;
    let src = [2]i64.{ 7, 11 };
    observe(&data[..0]);
    par (grain: 1) for _ in (&mut data[..]).chunks_mut(3) {
        task.yield();
    }
    // Same iterator and function-pointer types as the later worker call.
    // Neither an empty submission nor a scheduler callback starts the pool.
    for_each((&mut data[..0]).chunks_mut(3), mark);
    for_each((&mut data[..]).chunks_mut(3), suspend);
    @assert(probe_count() == 0 && set_kernel_workers(2));
    observe(&data[..]);
    @assert(probe_count() == 2);
    update(&mut data[..], &src[..]);
    @assert(probe_count() == 4 && data[0] == 8 && data[3] == 12);
    for_each((&data[..]).chunks(3), inspect);
    @assert(probe_count() == 6);
    for_each((&mut data[..]).chunks_mut(3), mark);
    @assert(probe_count() == 8 && data[2] == 3 && data[4] == 2);
    for_each((&mut data[..]).chunks_mut(3), suspend);
    @assert(probe_count() == 8 && data[0] == 9 && data[3] == 13);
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
        let output = run_workers(&mut Command::new(app.join("client")), "2");
        assert!(output.status.success(), "opt={opt}: {output:?}");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn chunk_worker_bounds_traps_report_one_complete_diagnostic() {
    check_concurrent_traps(
        "par_for",
        "main.ingot:5:9",
        r#"import std.Env;

fn fail_all(xs: []mut i64) {
    par (grain: 1) for part in xs.chunks_mut(1) {
        part[1] = 9;
    }
}

pub fn main(env: &Env) {
    var data: [8192]i64 = @zero;
    fail_all(&mut data[..]);
}
"#,
    );
}

#[test]
fn for_each_worker_traps_report_the_callback_once() {
    check_concurrent_traps(
        "for_each",
        "main.ingot:5:5",
        r#"import std.Env;
import std.par.for_each;

fn fail_chunk(part: []mut i64) {
    part[1] = 9;
}

pub fn main(env: &Env) {
    var data: [8192]i64 = @zero;
    for_each((&mut data[..]).chunks_mut(1), fail_chunk);
}
"#,
    );
}
