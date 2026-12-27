//! Observe actual pool callbacks without granting user code extra worker effects.
use super::{
    BOTH, Run, check_concurrent_traps, command, covered, isolated_std, run_workers, scratch, text,
    write,
};
use std::fs;
use std::path::Path;
use std::process::Command;

pub(super) fn build_and_run(dir: &Path, file: &str, opt: bool) -> (String, Run) {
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
fn for_each_specializes_checked_callbacks_per_call_site() {
    let dir = scratch("for-each-callbacks");
    let src = include_str!("../ir/for_each.ingot");
    write(&dir, "each.ingot", src);
    let cases: &[(&str, &[&str])] = &[
        ("custom", &["unsupported_split"]),
        ("generic", &["indirect"]),
        ("indirect", &["indirect", "indirect"]),
        ("opaque", &["compute", "unsafe_or_foreign", "compute"]),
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
fn for_each_routes_and_traps_follow_each_concrete_callback_instance() {
    let dir = scratch("for-each-generic");
    let src = include_str!("../ir/for_each_generic.ingot");
    write(&dir, "gen.ingot", src);
    let rejected = [
        "unsupported_data", // shared reference to a mutable view
        "unsupported_data", // function pointer field
        "yield_or_park",
        "polling",
        "unsafe_or_foreign",
    ];
    for opt in BOTH {
        let (ir, run) = build_and_run(&dir, "gen.ingot", opt);
        let body = |suffix: &str| {
            ir.split("\ndefine ")
                .find(|b| b.lines().next().unwrap().contains(&format!("{suffix}\"(")))
                .unwrap_or_else(|| panic!("missing {suffix}"))
        };
        // Both a direct generic callback and a closure calling it
        // transitively need the same specialization's guarded traps.
        assert!(body("gen.offset6:ci6431").contains(".pool_trap\"("));
        assert!(body("gen.offset6:ci6432").contains(".trap\"("));
        assert!(!body("gen.offset6:ci6432").contains(".pool_trap\"("));
        let mut rows = run.lines.iter().filter(|r| r.get("route").is_some());
        for (name, suffix, reason) in [
            ("apply", "6:ci6430", "compute"),
            ("apply", "6:ci6431", "unsupported_data"),
            ("apply", "6:ci6430", "compute"),
            ("apply", "6:ci6431", "unsupported_data"),
            ("forward", "c[gen.main]", "compute"),
            ("paint", "12:a[i6432][u8]", "unsupported_data"),
            ("paint", "3:i64", "compute"),
        ] {
            let row = rows.next().unwrap();
            assert_eq!(text(row, "kind"), "park_point");
            assert_eq!(text(row, "fn"), format!("gen.{name}"));
            assert_eq!(text(row, "reason"), reason);
            let symbol = text(row, "symbol");
            assert!(symbol.contains(suffix), "{symbol}");
            let caller = body(&symbol);
            let n = if name == "apply" { 2 } else { 1 };
            let pool = reason == "compute";
            let route = if pool { "pool-eligible" } else { "inline" };
            assert_eq!(text(row, "route"), route);
            let marker = format!("; for_each: {route} reason={reason}");
            assert_eq!(caller.matches(&marker).count(), n, "{caller}");
            assert_eq!(
                caller.matches(".par_for_pool\"(").count(),
                if pool { n } else { 0 }
            );
            assert_eq!(
                caller.matches("std.par.for_each").count(),
                if pool { 0 } else { n }
            );
        }
        let caller = body("gen.reject");
        assert_eq!(caller.matches("std.par.for_each").count(), rejected.len());
        assert!(!caller.contains("par_for_pool"));
        for expected in rejected {
            let row = rows.next().unwrap();
            assert_eq!(text(row, "fn"), "gen.reject");
            assert!(row.get("symbol").is_none());
            assert_eq!(text(row, "route"), "inline");
            assert_eq!(text(row, "reason"), expected);
            assert!(caller.contains(&format!("; for_each: inline reason={expected}")));
        }
        assert!(rows.next().is_none(), "{}", run.stdout);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn zip_workers_preserve_pairing_and_agree_with_cost_per_instance() {
    let dir = scratch("zip-workers");
    let src = include_str!("../ir/zip_workers.ingot");
    write(&dir, "pairs.ingot", src);
    for opt in BOTH {
        let (ir, run) = build_and_run(&dir, "pairs.ingot", opt);
        let body = |suffix: &str| {
            ir.split("\ndefine ")
                .find(|b| b.lines().next().unwrap().contains(&format!("{suffix}\"(")))
                .unwrap_or_else(|| panic!("missing {suffix}"))
        };
        assert!(body("pairs.set").contains(".pool_trap\"("));
        assert!(body("pairs.stamp").contains(".pool_trap\"("));
        let mut rows = run.lines.iter().filter(|r| r.get("route").is_some());
        for (name, reason) in [
            ("check", "compute"),
            ("copy", "compute"),
            ("dual", "compute"),
            ("fallback", "unsupported_split"),
            ("fallback", "unsupported_split"),
            ("fallback", "unsupported_split"),
            ("fallback", "unsupported_data"),
            ("fallback", "unsupported_data"),
            ("fallback", "yield_or_park"),
            ("fallback", "polling"),
            ("fallback", "unsafe_or_foreign"),
            ("forward", "compute"),
            ("forward", "yield_or_park"),
            ("nested", "compute"),
            ("number", "compute"),
            ("suffix", "compute"),
        ] {
            let row = rows.next().unwrap_or_else(|| panic!("{}", run.stdout));
            let pool = reason == "compute";
            let route = if pool { "pool-eligible" } else { "inline" };
            let function = format!("pairs.{name}");
            assert_eq!(text(row, "kind"), "park_point");
            assert_eq!(text(row, "fn"), function);
            assert_eq!(text(row, "route"), route);
            assert_eq!(text(row, "reason"), reason);
            let caller = if matches!(name, "forward" | "suffix") {
                body(&text(row, "symbol"))
            } else {
                body(&function)
            };
            let span = covered(row.get("span").unwrap(), src);
            let marker = if span.starts_with("for_each") {
                "for_each"
            } else {
                "par_for"
            };
            assert!(caller.contains(&format!("; {marker}: {route} reason={reason}")));
            assert_eq!(caller.contains(".par_for_pool\"("), pool, "{caller}");
        }
        assert!(rows.next().is_none(), "{}", run.stdout);
        assert_eq!(body("pairs.fallback").matches(".par_for_split").count(), 7);
        assert_eq!(
            body("pairs.fallback").matches("std.par.for_each").count(),
            1
        );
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
import std.par.enumerate;
import std.par.for_each;
import std.par.probe_count;
import std.par.set_kernel_workers;
import std.par.zip;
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

fn recolor(xs: []mut i64, palette: []i64, bias: i64) {
    let before = probe_count();
    for_each(xs.chunks_mut(3), fn [palette](part: []mut i64) {
        task.yield();
        part[0] = palette[0];
    });
    @assert(probe_count() == before);
    for_each(xs.chunks_mut(3), fn [palette, bias](part: []mut i64) {
        for j in 0..part.len {
            part[j] += palette[j % palette.len] + bias;
        }
    });
    @assert(probe_count() == before + 2);
}

fn pair_chunks(src: []i64, dst: []mut i64) {
    for_each(zip(src.chunks(1), dst.chunks_mut(2)), fn [src](item: ([]i64, []mut i64)) {
        let (x, y) = item;
        y[1] = x[0] + src[0];
    });
}

fn numbered(src: []i64, dst: []mut i64) {
    // Two independent bases survive dispatch, including below a nested zip.
    let (_, out) = enumerate(dst.chunks_mut(1)).split_at(2);
    let matrix = zip(zip(src.chunks(1), src.chunks(1)), out);
    let (_, rows) = enumerate(matrix).split_at(1);
    for_each(rows, fn [](row: (i64, (([]i64, []i64), (i64, []mut i64)))) {
        let (i, ((a, b), (j, d))) = row;
        d[0] = a[0] + b[0] + i + 10 * j;
    });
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
    pair_chunks(&src[..0], &mut data[..]);
    pair_chunks(&src[..], &mut data[..0]);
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

    // Shared input and exclusive output can occupy one allocation.
    // Reuse the same call site with fresh captures after each barrier.
    var storage: [7]i64 = @zero;
    let (colors, work) = (&mut storage[..]).split_at_mut(2);
    colors[1] = 11;
    for k in 1..5 {
        colors[0] = k;
        recolor(work, colors.shared(), 3 * k);
        for j in 0..work.len {
            let color = if j % 3 == 1 { 11 } else { k };
            let initial = if j % 3 == 0 { k } else { 0 };
            @assert(work[j] == initial + color + 3 * k);
            work[j] = 0;
        }
    }
    // Two arrivals require concurrent workers. The unpaired final
    // destination chunk has only one element and must never be visited.
    let before = probe_count();
    pair_chunks(colors.shared(), work);
    @assert(probe_count() == before + 2);
    @assert(work[1] == 8 && work[3] == 15 && work[4] == 0);
    let (a, b) = work.split_at_mut(2);
    par (grain: 1) for i, pair in zip(a.chunks_mut(1), b.chunks_mut(1)) {
        let (x, y) = pair;
        x[0] += i + 1;
        y[0] -= i + 1;
    }
    @assert(probe_count() == before + 4);
    @assert(storage[0] == 4 && storage[1] == 11);
    @assert(storage[2] == 1 && storage[3] == 10);
    @assert(storage[4] == -1 && storage[5] == 13 && storage[6] == 0);

    let numbers = [3]i64.{ 11, 13, 19 };
    numbered(&numbers[..], &mut storage[..]);
    @assert(probe_count() == before + 6);
    @assert(storage[2] == 1 && storage[3] == 57 && storage[4] == 80);
    @assert(storage[5] == 13);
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

#[test]
fn for_each_worker_traps_report_the_captured_read_once() {
    check_concurrent_traps(
        "for_each",
        "main.ingot:6:19",
        r#"import std.Env;
import std.par.for_each;

fn fill(xs: []mut i64, colors: []i64) {
    for_each(xs.chunks_mut(1), fn [colors](part: []mut i64) {
        part[0] = colors[1];
    });
}

pub fn main(env: &Env) {
    var data: [8192]i64 = @zero;
    let one = [1]i64.{ 1 };
    fill(&mut data[..], &one[..]);
}
"#,
    );
}

#[test]
fn try_each_routes_match_cost_and_return_typed_errors_after_the_barrier() {
    let dir = scratch("try-each-callbacks");
    let src = include_str!("../ir/try_each.ingot");
    write(&dir, "cases.ingot", src);
    let cases: &[(&str, &[&str])] = &[
        ("forward", &["compute"]),
        ("indirect", &["indirect"]),
        ("named", &["yield_or_park", "compute"]),
        ("sized", &["compute"]),
        ("sized", &["unsupported_data"]),
        ("small", &["polling", "compute"]),
        ("unsafe_helper", &["unsafe_or_foreign"]),
        ("zero", &["compute"]),
    ];
    for opt in BOTH {
        let (ir, run) = build_and_run(&dir, "cases.ingot", opt);
        let body = |suffix: &str| {
            ir.split("\ndefine ")
                .find(|b| b.lines().next().unwrap().contains(&format!("{suffix}\"(")))
                .unwrap_or_else(|| panic!("missing function {suffix}"))
        };
        assert!(body("cases.check").contains(".pool_trap\"("));
        assert!(body("cases.reject6:ci6431").contains(".pool_trap\"("));
        assert!(!body("cases.reject6:ci6432").contains(".pool_trap\"("));
        let mut rows = run.lines.iter().filter(|r| r.get("route").is_some());
        for &(name, reasons) in cases {
            let mut caller = String::new();
            let mut expected = Vec::new();
            for &reason in reasons {
                let row = rows.next().unwrap_or_else(|| panic!("{}", run.stdout));
                assert_eq!(text(row, "kind"), "park_point");
                assert_eq!(text(row, "fn"), format!("cases.{name}"));
                assert!(covered(row.get("span").unwrap(), src).starts_with("try visit("));
                let pool = reason == "compute";
                let route = if pool { "pool-eligible" } else { "inline" };
                assert_eq!(text(row, "route"), route);
                assert_eq!(text(row, "reason"), reason);
                expected.push(format!("{route} reason={reason}"));
                caller = if matches!(name, "forward" | "sized") {
                    text(row, "symbol")
                } else {
                    format!("cases.{name}")
                };
            }
            let caller = body(&caller);
            let markers: Vec<_> = caller
                .lines()
                .filter_map(|l| l.split_once("; try_each: ").map(|(_, rest)| rest))
                .collect();
            assert_eq!(markers, expected);
            let pooled = reasons.iter().filter(|&&r| r == "compute").count();
            assert_eq!(caller.matches("std.sys.rt.par_for_pool").count(), pooled);
            assert_eq!(
                caller.matches("std.par.try_each").count(),
                reasons.len() - pooled
            );
        }
        assert!(rows.next().is_none(), "{}", run.stdout);
        let chunks: Vec<_> = ir
            .split("\ndefine ")
            .filter(|b| b.lines().next().unwrap().contains(".{try_each "))
            .collect();
        assert_eq!(chunks.len(), 5);
        for chunk in chunks {
            // All callback storage, including the indirect payload slot,
            // is reusable and allocated in the wrapper entry block.
            let (_, loop_body) = chunk.split_once("\nbb1:").unwrap();
            assert!(!loop_body.contains(" alloca "));
            let (poll, callback) = loop_body.split_once("\nadmitted:").unwrap();
            assert!(poll.contains("load atomic i8") && poll.contains("seq_cst"));
            assert!(
                callback.contains("cmpxchg ptr") && callback.contains("i8 0, i8 1 seq_cst seq_cst")
            );
        }
    }
    fs::remove_dir_all(dir).unwrap();
}
