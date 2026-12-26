//! Observe actual pool callbacks without granting user code extra worker effects.
use super::{
    BOTH, Run, check_concurrent_traps, command, covered, isolated_std, run_workers, scratch, text,
    write,
};
use std::fs;
use std::process::Command;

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
        let mut build = command(&["build", "loops.ingot", "-o", "run"], &dir);
        let mut cost = command(&["cost", "--json", "loops.ingot"], &dir);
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
        let run = Run::of(&cost.output().unwrap(), true);
        assert_eq!(run.code, 0, "{} {}", run.stdout, run.stderr);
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
fn shared_and_mutable_chunk_workers_overlap() {
    let (std, app) = isolated_std("chunk-overlap");
    // Each nonempty loop has exactly two jobs. Hold the first range callback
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

pub fn main(env: &Env) {
    var data: [5]i64 = @zero;
    let src = [2]i64.{ 7, 11 };
    observe(&data[..0]);
    par (grain: 1) for _ in (&mut data[..]).chunks_mut(3) {
        task.yield();
    }
    @assert(probe_count() == 0 && set_kernel_workers(2));
    observe(&data[..]);
    @assert(probe_count() == 2);
    update(&mut data[..], &src[..]);
    @assert(probe_count() == 4 && data[0] == 7 && data[3] == 11);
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
