//! Native `bench` and `asm` commands (tools.md §§3, 4).
use super::*;

fn invoke(dir: &Path, args: &[&str]) -> Run {
    let output = command(args, dir).output().unwrap();
    Run::of(&output, args.contains(&"--json"))
}

#[test]
fn bench_measures_in_process_with_private_results_and_isolated_cases() {
    let dir = scratch("measure");
    write(&dir, "ingot.toml", "name = \"measurement\"\n");
    write(
        &dir,
        "main.ingot",
        r#"import std.time.Duration;

test "timed" { @assert(false); }
bench "timed" {
    let t = @test_env();
    @assert(t.env.args.len == 1);
    let file = try t.env.fs.append("measurement");
    @format(file.writer(), "x") catch _ => {
        try file.close();
        @panic("write");
    };
    try file.close();
    let check = try t.env.fs.open_read_at("measurement");
    let n = check.size() catch _ => {
        try check.close();
        @panic("size");
    };
    try check.close();
    @assert(n <= 3);
    try @format(t.env.stdout, "spoofed data\n");
    @debug("321 99999 123456\n");
    t.clock.step(Duration.from_nanos(999999999999));
}

bench "trapping" { @assert(false); }
bench "fallible" {
    let file = try @test_env().env.fs.open("missing");
    try file.close();
}
bench "last" { _ = @test_env(); }
"#,
    );
    write(
        &dir,
        "other.ingot",
        "bench \"timed elsewhere\" { @assert(false); }\n",
    );
    let selected = invoke(
        &dir,
        &[
            "bench",
            "main.ingot",
            "--filter",
            "ime",
            "--json",
            "--iterations",
            "3",
        ],
    );
    assert_eq!(selected.code, 0, "{} {}", selected.stdout, selected.stderr);
    assert_eq!(selected.lines.len(), 2);
    let row = &selected.lines[0];
    assert_eq!(ty(row), "bench");
    assert_eq!(text(row, "name"), "timed");
    assert_eq!(text(row, "module"), "measurement");
    assert_eq!(text(row, "status"), "ok");
    assert_eq!(int(row, "iterations"), 3);
    let ns = row.get("ns_per_iter").unwrap().as_f64().unwrap();
    assert!(ns > 0.0 && ns < 999999999999.0);
    for counter in ["cycles_per_iter", "instructions_per_iter"] {
        if let Some(measured) = row.get(counter) {
            assert!(measured.as_f64().unwrap() > 0.0);
        }
    }
    assert!(!selected.stdout.contains("spoofed"));
    assert_eq!(text(selected.summary(), "command"), "bench");
    assert_eq!(int(selected.summary(), "passed"), 1);
    assert!(selected.summary().get("seed").is_none());

    // Four iterations force the fourth write to trip the assertion. Failures
    // never supply a measurement, and later blocks still execute.
    let all = invoke(
        &dir,
        &["bench", "main.ingot", "--iterations", "4", "--json"],
    );
    assert_eq!(all.code, 1, "{} {}", all.stdout, all.stderr);
    assert_eq!(all.lines.len(), 5);
    for (row, status) in all.lines.iter().zip(["trapped", "trapped", "failed", "ok"]) {
        assert_eq!(text(row, "status"), status);
        assert_eq!(row.get("ns_per_iter").is_some(), status == "ok");
    }
    assert_eq!(int(all.summary(), "failed"), 3);
    let human = invoke(&dir, &["bench", "--filter", "last"]);
    assert_eq!(human.code, 0, "{} {}", human.stdout, human.stderr);
    assert!(human.stdout.contains("measurement last: "));
    assert!(human.stdout.contains("ns/iter"));
    assert!(human.stdout.contains("1000 iterations"));

    let none = invoke(&dir, &["bench", "--json", "--filter", "unmatched"]);
    assert_eq!(none.lines.len(), 1);
    assert_eq!(int(none.summary(), "passed"), 0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn bench_includes_only_matching_roots_and_can_call_dependencies() {
    let dir = scratch("bench-dep");
    write(
        &dir,
        "ingot.toml",
        "name = \"app\"\n\n[deps]\nlib = { path = \"lib\" }\n",
    );
    write(&dir, "lib/ingot.toml", "name = \"lib\"\n");
    write(
        &dir,
        "lib/main.ingot",
        r#"pub fn twice(x: i64) -> i64 { return x * 2; }
bench "time the dependency" { @panic("dependency benchmark ran"); }
"#,
    );
    write(
        &dir,
        "main.ingot",
        r#"import lib;
bench "time the caller" { @assert(lib.twice(3) == 6); }
test "time the caller" { @panic("test ran"); }
"#,
    );
    write(
        &dir,
        "sub.ingot",
        r#"bench "time the other module" { @assert(true); }
bench "unselected" { @panic("filter ignored"); }
"#,
    );
    let run = invoke(
        &dir,
        &["bench", "--filter", "time", "--iterations", "1", "--json"],
    );
    assert_eq!(run.code, 0, "{} {}", run.stdout, run.stderr);
    assert_eq!(run.lines.len(), 3);
    assert_eq!(text(&run.lines[0], "module"), "app");
    assert_eq!(text(&run.lines[1], "module"), "app.sub");
    assert_eq!(int(run.summary(), "passed"), 2);
    assert!(!dir.join("target").exists());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn asm_shows_real_selected_specializations_and_no_code() {
    use ingot_sema::target::{Abi, HOST};

    let dir = scratch("assembly");
    write(
        &dir,
        "library.ingot",
        r#"noinline fn first[T: Copy](data: []T) -> T { return data[0]; }
pub fn word(xs: []i32) -> i32 { return first(xs); }
pub fn longer(xs: []i64) -> i64 { return first(xs); }
"#,
    );
    let all = invoke(&dir, &["asm", "library.ingot", "--fn", "first"]);
    assert_eq!(all.code, 0, "{}", all.stderr);
    assert_eq!(
        all.stdout.matches("-- Begin function").count(),
        2,
        "{}",
        all.stdout
    );
    let loads = match HOST.unwrap().platform.abi {
        Abi::AppleArm64 => ["ldr\tw0, [x0]", "ldr\tx0, [x0]"],
        Abi::SystemVAMD64 => ["movl\t(%rdi), %eax", "movq\t(%rdi), %rax"],
        Abi::MicrosoftX64 => panic!("no Windows backend"),
    };
    for (ty, load) in ["i32", "i64"].into_iter().zip(loads) {
        let body = all
            .stdout
            .split("-- Begin function ")
            .skip(1)
            .find(|body| body.lines().next().unwrap().ends_with(ty))
            .unwrap();
        assert!(body.lines().any(|line| line.trim() == load), "{body}");
    }
    let symbol = all
        .stdout
        .lines()
        .find_map(|line| line.split_once("-- Begin function "))
        .unwrap()
        .1;
    let one = invoke(&dir, &["asm", "--fn", symbol, "library.ingot"]);
    assert_eq!(one.code, 0, "{}", one.stderr);
    assert_eq!(one.stdout.matches("-- Begin function").count(), 1);
    assert!(one.stdout.contains(symbol));

    write(
        &dir,
        "methods.ingot",
        r#"pub struct Left { pub n: i64 }
impl Left { pub fn get(self: &Left) -> i64 { return self.n; } }
pub struct Right { pub n: i64 }
impl Right { pub fn get(self: &Right) -> i64 { return self.n; } }
"#,
    );
    let ambiguous = invoke(&dir, &["asm", "methods.ingot", "--fn", "get"]);
    assert_eq!(ambiguous.code, 2, "{}", ambiguous.stdout);
    assert!(ambiguous.stderr.contains("ambiguous"));
    let left = invoke(&dir, &["asm", "methods.ingot", "--fn", "Left.get"]);
    assert_eq!(left.code, 0, "{}", left.stderr);
    assert!(left.stdout.contains("methods.Left.get"));
    assert!(!left.stdout.contains("Right.get"));

    write(
        &dir,
        "app.ingot",
        r#"import std.Env;
fn small(i: i32) -> i32 { return i +% 1; }
fn unused[T: Copy](x: T) -> T { return x; }
pub fn main(env: &Env) { @assert(small(4) == 5); }
"#,
    );
    let inline = invoke(&dir, &["asm", "app.ingot", "--fn", "app.small"]);
    assert_eq!(inline.code, 0, "{}", inline.stderr);
    assert!(
        inline.stdout.contains("inlined or optimized away"),
        "{}",
        inline.stdout
    );
    let none = invoke(&dir, &["asm", "app.ingot", "--fn", "unused"]);
    assert_eq!(none.code, 0);
    assert!(none.stdout.contains("not instantiated"));
    let missing = invoke(&dir, &["asm", "app.ingot", "--fn", "missing"]);
    assert_eq!(missing.code, 2);
    assert!(missing.stderr.contains("no function"));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn bench_and_asm_reject_invalid_arguments() {
    let dir = scratch("invalid-tools");
    for args in [
        &["asm", "--fn", "x", "--json"][..],
        &["bench", "--iterations", "0", "--json"],
        &["bench", "--iterations", "9223372036854775808", "--json"],
        &["bench", "--filter", "--json"],
        &["bench", "--json", "--filter", "a", "--filter", "b"],
        &["bench", "--json", "--opt"],
        &["bench", "--json", "file", "extra"],
    ] {
        let invalid = invoke(&dir, args);
        assert_eq!(invalid.code, 2);
        assert_eq!(ty(&invalid.lines[0]), "error");
        assert_eq!(text(invalid.summary(), "command"), args[0]);
    }
    for args in [
        &["asm", "--fn"][..],
        &["asm", "file", "--fn", "a", "--fn", "b"],
        &["asm", "--fast"],
    ] {
        assert_eq!(invoke(&dir, args).code, 2);
    }
    fs::remove_dir_all(dir).unwrap();
}
