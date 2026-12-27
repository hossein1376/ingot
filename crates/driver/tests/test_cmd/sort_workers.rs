//! Direct sort routes, actual disjoint callbacks and worker trap arbitration.
use super::{
    BOTH, check_concurrent_traps, chunk_workers::build_and_run, command, isolated_std, run_workers,
    scratch, text, write,
};
use std::{fs, process::Command};

#[test]
fn concrete_order_and_comparator_routes_match_cost() {
    let dir = scratch("sort-routes");
    write(&dir, "par_sort.ingot", include_str!("../ir/par_sort.ingot"));
    for opt in BOTH {
        let (ir, report) = build_and_run(&dir, "par_sort.ingot", opt);
        let body = |suffix: &str| {
            ir.split("\ndefine ")
                .find(|b| b.lines().next().unwrap().contains(&format!("{suffix}\"(")))
                .unwrap_or_else(|| panic!("missing {suffix}"))
        };
        let rows = report.lines.iter().filter(|r| r.get("route").is_some());
        let mut mixed = Vec::new();
        let mut forwarded = Vec::new();
        let mut natural = 0;
        for row in rows {
            assert_eq!(text(row, "kind"), "park_point");
            let reason = text(row, "reason");
            let pool = reason == "compute";
            let route = if pool { "pool-eligible" } else { "inline" };
            assert_eq!(text(row, "route"), route);
            if text(row, "fn") == "par_sort.mixed" {
                mixed.push(format!("{route} reason={reason}"));
                continue;
            }
            let symbol = text(row, "symbol");
            let caller = body(&symbol);
            let entry = match text(row, "fn").as_str() {
                "par_sort.generic" => {
                    natural += 1;
                    assert_eq!(
                        reason,
                        if symbol.contains("Slow") {
                            "yield_or_park"
                        } else {
                            "compute"
                        }
                    );
                    "sort"
                }
                "par_sort.by" => {
                    forwarded.push(reason.clone());
                    "sort_by"
                }
                other => panic!("unexpected call in {other}"),
            };
            assert!(
                caller.contains(&format!("; {entry}: {route} reason={reason}")),
                "{caller}"
            );
            assert_eq!(
                caller.contains(&format!(":std.par.pool_{entry}")),
                pool,
                "{caller}"
            );
            assert_eq!(
                caller.contains(&format!(":std.par.{entry}")),
                !pool,
                "{caller}"
            );
        }
        assert_eq!(natural, 4);
        forwarded.sort();
        assert_eq!(forwarded, ["compute", "yield_or_park"]);
        let expected = [
            "pool-eligible reason=compute",
            "inline reason=yield_or_park",
            "inline reason=polling",
            "inline reason=unsafe_or_foreign",
            "inline reason=indirect",
            "inline reason=recursion",
            "inline reason=budget",
            "inline reason=unsupported_data",
        ];
        assert_eq!(mixed, expected);
        let same = body("par_sort.mixed");
        let markers: Vec<_> = same
            .lines()
            .filter_map(|s| s.trim().strip_prefix("; sort_by: "))
            .collect();
        assert_eq!(markers, expected);
        assert_eq!(same.matches(":std.par.pool_sort_by").count(), 1);
        assert_eq!(same.matches(":std.par.sort_by").count(), 7);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn sorting_ranges_overlap_only_after_the_root_partition() {
    let (std, app) = isolated_std("sort-overlap");
    let file = std.join("par.ingot");
    let mut par = fs::read_to_string(&file).unwrap();
    let site = "let batch = &((ctx as *SortBatch[T, C]).*);";
    assert_eq!(par.matches(site).count(), 1);
    // Hold the first job in each call until another worker enters the
    // same batch. A nested serial traversal would time out in run_workers.
    par = par.replace(
        site,
        &format!(
            r#"{site}
        if arrivals.add(1, .acq_rel) == 0 {{
            while arrivals.load(.acquire) < 2 {{ posix.os_sleep_ns(100000); }}
        }}"#
        ),
    );
    par.push_str(
        r#"
static arrivals: Atomic[i64] = Atomic[i64].init(0);
pub fn take_arrivals() -> i64 { return arrivals.swap(0, .acq_rel); }
"#,
    );
    fs::write(file, par).unwrap();
    write(
        &app,
        "main.ingot",
        r#"import std.Env;
import std.par;

pub fn main(env: &Env) {
    var data: [16385]i64 = @zero;
    par.sort(&mut data[..17]);
    @assert(par.take_arrivals() == 0);
    @assert(par.set_kernel_workers(2));
    for i in 0..data.len { data[i] = (i * 5) % 16384; }
    par.sort(&mut data[..16384]);
    @assert(par.take_arrivals() >= 2);
    for i in 0..16384 { @assert(data[i] == i); }

    // The capture and sorted slice have disjoint loans in one allocation.
    let (xs, tail) = (&mut data[..]).split_at_mut(16384);
    for i in 0..xs.len { xs[i] = (i * 5) % 16384; }
    let rule = tail.shared();
    par.sort_by(xs, fn [rule](a: &i64, b: &i64) -> Ordering {
        if rule[0] == 0 { return b.cmp(a); }
        return a.cmp(b);
    });
    @assert(par.take_arrivals() >= 2);
    for i in 0..xs.len { @assert(xs[i] == 16383 - i); }
    // A large equal band leaves just two tiny children. Both finish
    // on the caller without another submission.
    for i in 0..xs.len { xs[i] = 0; }
    xs[1] = 2;
    xs[2] = -1;
    xs[3] = 1;
    xs[4] = -2;
    par.sort(xs);
    @assert(par.take_arrivals() == 0);
    @assert(xs[0] == -2 && xs[1] == -1 && xs[16382] == 1 && xs[16383] == 2);
    @assert(!par.set_kernel_workers(1));
}
"#,
    );
    for opt in BOTH {
        let mut build = command(&["build", "-o", "client"], &app);
        if !opt {
            build.arg("--fast");
        }
        let built = build.env("INGOT_STD", &std).output().unwrap();
        assert!(built.status.success(), "{built:?}");
        let out = run_workers(&mut Command::new(app.join("client")), "1");
        assert!(out.status.success(), "opt={opt}: {out:?}");
    }
    fs::remove_dir_all(app.parent().unwrap()).unwrap();
}

#[test]
fn comparator_helpers_report_one_bounds_trap_across_workers() {
    // The order scan sees 0, 10, 5. Root partitioning then always compares
    // against 8192. Both child partitions can hit the guard concurrently.
    check_concurrent_traps(
        "sort_by",
        "main.ingot:5:12",
        r#"import std.Env;
import std.par.sort_by;

fn bad(keys: []i64) -> i64 {
    return keys[1];
}

pub fn main(env: &Env) {
    var data: [16384]i64 = @zero;
    for i in 0..data.len { data[i] = (5 * i) % 16384; }
    data[1] = 10;
    data[2] = 5;
    let one = [1]i64.{ 1 };
    let keys = &one[..];
    sort_by(&mut data[..], fn [keys](a: &i64, b: &i64) -> Ordering {
        if a.* > 10 && b.* > 10 && a.* != 8192 && b.* != 8192 { _ = bad(keys); }
        return a.cmp(b);
    });
}
"#,
    );
}
