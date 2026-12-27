//! A build is deterministic (05 section 33, pipeline section 2, COMPILER.md
//! "Reproducible output"): the same source, compiler, target and manifest give the
//! same executable, byte for byte, wherever the package sits.
//!
//! Each program is built under both pipelines three times:
//! twice from a copy in one temporary directory and once from a copy in another, at
//! a different absolute path and depth. The artifact has the same file name every
//! time: `ld` signs an arm64 executable ad hoc with the output file's name as its
//! identifier, so the name is part of the output. A missing toolchain fails the
//! test, as it does the conformance ratchet; nothing here skips.

use ingot_sema::target::{DebugFormat, HOST};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;

const ARTIFACT: &str = "prog";

/// A fresh temporary directory, and a working directory `nested` below it.
fn scratch(label: &str, nested: &[&str]) -> (PathBuf, PathBuf) {
    let base =
        std::env::temp_dir().join(format!("ingot-reproducible-{}-{label}", std::process::id()));
    let _ = std::fs::remove_dir_all(&base);
    let mut work = base.clone();
    for part in nested {
        work.push(part);
    }
    std::fs::create_dir_all(&work).unwrap();
    (base, work)
}

/// A package holding one standalone conformance case as its root module.
fn package(root: &Path, case: &str) -> PathBuf {
    let source = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance")
        .join(format!("{case}.ingot"));
    let dir = root.join("package");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::copy(&source, dir.join("main.ingot"))
        .unwrap_or_else(|e| panic!("could not copy {}: {e}", source.display()));
    std::fs::write(dir.join("ingot.toml"), "name = \"prog\"\n").unwrap();
    dir
}

// Include the IR and all debug data (in the ELF itself or a dSYM bundle).
type Artifacts = BTreeMap<PathBuf, Vec<u8>>;

fn debug_file(out: &Path) -> PathBuf {
    match HOST.unwrap().platform.debug {
        DebugFormat::Dsym => out.join("prog.dSYM"),
        DebugFormat::Dwarf => out.join(ARTIFACT),
        DebugFormat::Pdb => panic!("no PDB backend"),
    }
}

fn collect(dir: &Path, root: &Path, files: &mut Artifacts) {
    for entry in std::fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            collect(&path, root, files);
        } else {
            let relative = path.strip_prefix(root).unwrap();
            files.insert(relative.to_owned(), std::fs::read(&path).unwrap());
        }
    }
}

fn build(package: &Path, out_dir: &Path, fast: bool) -> Artifacts {
    std::fs::create_dir_all(out_dir).unwrap();
    let artifact = out_dir.join(ARTIFACT);
    let mut command = Command::new(env!("CARGO_BIN_EXE_ingot"));
    command.arg("build");
    if fast {
        command.arg("--fast");
    }
    command.arg("-o").arg(&artifact).arg(".");
    command.current_dir(package).env("TMPDIR", out_dir);
    let output = command.output().expect("could not run `ingot build`");
    assert!(
        output.status.success(),
        "`ingot build{}` failed in {}: {}{}",
        if fast { " --fast" } else { "" },
        package.display(),
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    let mut files = Artifacts::new();
    collect(out_dir, out_dir, &mut files);
    for name in [ARTIFACT, "prog.ll"] {
        assert!(files.contains_key(Path::new(name)), "missing {name}");
    }
    if debug_file(out_dir) == artifact {
        assert!(files[Path::new(ARTIFACT)].starts_with(b"\x7fELF"));
        assert_eq!(files.len(), 2, "unexpected ELF sidecar");
    } else {
        assert!(files.contains_key(Path::new("prog.dSYM/Contents/Resources/DWARF/prog")));
    }
    files
}

fn compare(a: &Artifacts, b: &Artifacts, program: &str, pipeline: &str) {
    assert!(
        a.keys().eq(b.keys()),
        "output files differ: {:?}, {:?}",
        a.keys(),
        b.keys()
    );
    for (name, first) in a {
        let second = &b[name];
        assert_eq!(first.len(), second.len(), "{program} ({pipeline}) {name:?}");
        if let Some(at) = first.iter().zip(second).position(|(x, y)| x != y) {
            panic!("{program} ({pipeline}) {name:?} first differs at byte {at}");
        }
    }
}

fn check(case: &str) {
    let program = case.rsplit('/').next().unwrap();
    let (base_a, a) = scratch(&format!("{program}-a"), &["a"]);
    let (base_b, b) = scratch(
        &format!("{program}-b"),
        &["deeper", "and", "elsewhere", "b"],
    );
    let in_a = package(&a, case);
    let in_b = package(&b, case);
    for fast in [false, true] {
        let pipeline = if fast { "--fast" } else { "optimized" };
        let first = build(&in_a, &a.join("out-1"), fast);
        let second = build(&in_a, &a.join("out-2"), fast);
        let third = build(&in_b, &b.join("out"), fast);
        compare(&first, &second, program, pipeline);
        compare(&first, &third, program, pipeline);
    }
    let _ = std::fs::remove_dir_all(&base_a);
    let _ = std::fs::remove_dir_all(&base_b);
}

#[test]
fn sha256_is_byte_identical() {
    check("programs/sha256");
}

#[test]
fn expr_eval_is_byte_identical() {
    check("programs/expr_eval");
}

#[test]
fn generic_sort_heap_is_byte_identical() {
    check("programs/generic_sort_heap");
}

#[test]
fn task_switch_is_byte_identical() {
    // Exercise the separate assembler input as well as the LLVM module.
    check("concurrency/spawn_join");
}

fn dwarf(path: &Path, flags: &[&str]) -> String {
    llvm_tool("llvm-dwarfdump", path, flags)
}

fn llvm_tool(name: &str, path: &Path, flags: &[&str]) -> String {
    let clang = ingot_codegen::llvm::find().unwrap();
    let suffix = if clang.ends_with("clang-22") {
        "-22"
    } else {
        ""
    };
    let tool = clang.with_file_name(format!("{name}{suffix}"));
    let output = Command::new(&tool)
        .args(flags)
        .arg(path)
        .output()
        .unwrap_or_else(|e| panic!("{}: {e}", tool.display()));
    assert!(output.status.success(), "{flags:?} {output:?}");
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn linked_debug_info_matches_the_binary_and_points_into_the_source() {
    let (base, root) = scratch("locations", &["source tree"]);
    std::fs::write(root.join("ingot.toml"), "name = \"prog\"\n").unwrap();
    std::fs::write(
        root.join("main.ingot"),
        include_str!("ir/optimization.ingot"),
    )
    .unwrap();
    let out = base.join("output");
    for fast in [true, false] {
        let artifacts = build(&root, &out, fast);
        let run = Command::new(out.join(ARTIFACT)).output().unwrap();
        assert!(run.status.success(), "fast={fast}: {run:?}");
        for (path, bytes) in artifacts {
            let contents = String::from_utf8_lossy(&bytes);
            assert!(
                !contents.contains(base.to_str().unwrap()) && !contents.contains(".ingot-llvm-"),
                "build path leaked into {path:?}"
            );
        }
        let debug = debug_file(&out);
        if debug != out.join(ARTIFACT) {
            let uuid = |path: &Path| {
                dwarf(path, &["--uuid"])
                    .split_whitespace()
                    .nth(1)
                    .unwrap()
                    .to_owned()
            };
            assert_eq!(uuid(&out.join(ARTIFACT)), uuid(&debug));
        }
        dwarf(&debug, &["--verify"]);
        let info = dwarf(&debug, &["--debug-info", "--debug-line"]);
        assert!(info.contains("(\"prog.sum\")") && info.contains("(\"prog.fold\")"));
        let main = info
            .split("file_names[")
            .skip(1)
            .find(|chunk| {
                chunk.contains("name: \"main.ingot\"")
                    && chunk.lines().any(|l| l.trim() == "dir_index: 0")
            })
            .unwrap()
            .split_once(']')
            .unwrap()
            .0
            .trim();
        // Check actual instruction rows, not just IR metadata or a file table.
        for (line, col) in [("9", "5"), ("17", "5")] {
            assert!(
                info.lines()
                    .filter(|l| l.starts_with("0x"))
                    .any(|l| { l.split_whitespace().skip(1).take(3).eq([line, col, main]) }),
                "missing main.ingot:{line}:{col} (fast={fast})"
            );
        }
    }
    std::fs::remove_dir_all(base).unwrap();
}

#[test]
fn native_debug_values_have_source_layouts_and_scoped_locations() {
    let (base, root) = scratch("values", &["source"]);
    std::fs::write(root.join("ingot.toml"), "name = \"prog\"\n").unwrap();
    std::fs::write(
        root.join("main.ingot"),
        include_str!("ir/debug_values.ingot"),
    )
    .unwrap();
    let out = base.join("output");
    for fast in [true, false] {
        let files = build(&root, &out, fast);
        let run = Command::new(out.join(ARTIFACT)).output().unwrap();
        assert!(run.status.success(), "fast={fast}: {run:?}");

        let ir = std::str::from_utf8(&files[Path::new("prog.ll")]).unwrap();
        let inspect = ir
            .split("define internal i64 @")
            .find(|body| {
                body.lines()
                    .next()
                    .is_some_and(|line| line.contains("prog.inspect\"("))
            })
            .expect("inspect body")
            .split_once("\n}")
            .unwrap()
            .0;
        // One reconstructed []i64 argument despite the two physical arguments.
        // No compiler temporaries or extra stores for debugging.
        assert_eq!(inspect.matches("#dbg_declare(").count(), 4);
        for (name, slot, arg) in [("record", 0, 1), ("data", 1, 2)] {
            let id = ir
                .lines()
                .find_map(|l| {
                    l.split_once(&format!(
                        " = !DILocalVariable(name: \"{name}\", arg: {arg},"
                    ))
                    .map(|p| p.0)
                })
                .unwrap();
            assert!(inspect.contains(&format!("#dbg_declare(ptr %l{slot}, {id},")));
        }

        let debug = debug_file(&out);
        dwarf(&debug, &["--verify"]);
        let info = dwarf(&debug, &["--debug-info"]);
        let body = info
            .split("DW_TAG_subprogram")
            .find(|entry| entry.contains("(\"prog.inspect\")"))
            .unwrap();
        for (name, ty, tag) in [
            ("record", "&Record[i64]", "DW_TAG_formal_parameter"),
            ("data", "[]i64", "DW_TAG_formal_parameter"),
            ("sum", "i64", "DW_TAG_variable"),
            ("shifted", "i64", "DW_TAG_variable"),
        ] {
            let die = body
                .split("\n\n")
                .find(|d| d.contains(&format!("(\"{name}\")")))
                .unwrap();
            assert!(
                die.contains(tag) && die.contains(&format!(" \"{ty}\")")),
                "{die}"
            );
            assert!(
                die.contains("DW_AT_location") && die.contains("DW_OP_"),
                "{die}"
            );
            if fast {
                assert!(die.contains("DW_OP_fbreg"), "{die}");
            }
        }
        // A narrower lexical scope for shifted, inside the scope of sum.
        let inner = body
            .split_once("(\"sum\")")
            .unwrap()
            .1
            .split_once("(\"shifted\")")
            .unwrap()
            .0;
        assert!(inner.contains("DW_TAG_lexical_block"));
        for (ty, field) in [("Record[i64]", "value"), ("[]i64", "len")] {
            let data = info
                .split("DW_TAG_structure_type")
                .find(|d| d.contains(&format!("(\"{ty}\")")))
                .unwrap();
            let member = data
                .split("\n\n")
                .find(|m| m.contains(&format!("(\"{field}\")")))
                .unwrap();
            // Both fields are at byte 8; the struct starts with a two-byte tag.
            assert!(
                member.contains("DW_AT_data_member_location\t(0x08)"),
                "{member}"
            );
        }
        assert!(info.contains("(\"[2]i64\")"));
        let negative = info
            .split("\n\n")
            .find(|d| d.contains("(\"negative\")"))
            .unwrap();
        assert!(negative.contains("DW_TAG_enumerator") && negative.contains("(-1)"));
        if fast {
            let table = dwarf(&debug, &["--debug-line"]);
            // The name breakpoint follows all parameter unpacking.
            assert!(table.lines().any(|l| l.contains("prologue_end")
                && l.split_whitespace().skip(1).take(2).eq(["14", "5"])));
        }
    }
    std::fs::remove_dir_all(base).unwrap();
}

#[test]
fn incremental_edits_reuse_objects_and_match_a_fresh_session() {
    use ingot_diag::json::{self, Json};
    use std::fs;
    use std::io::{BufRead, BufReader, Write};
    use std::process::Stdio;

    const ROOT: &str = r#"import lib;
import std.Env;
import std.sync.Atomic;

export fn start_tasks(x: u8) -> u8 { return x; }

pub fn main(env: &Env) -> u8 {
    let input = Atomic[u8].init(lib.value("4"));
    return start_tasks(input.load(.acquire));
}
"#;
    const DEP: &str = "fn first[T: Copy](data: []T) -> T { return data[0]; }\npub fn value(data: []u8) -> u8 { return first(data) - '0'; }\n";
    let (base, project) = scratch("incremental", &["app"]);
    let out = base.join("hot");
    let fresh = base.join("cold");
    let main = project.join("main.ingot");
    let leaf = project.join("lib/main.ingot");
    fs::create_dir(project.join("lib")).unwrap();
    fs::write(
        project.join("ingot.toml"),
        "name = \"app\"\n[deps]\nlib = { path = \"lib\" }\n",
    )
    .unwrap();
    fs::write(project.join("lib/ingot.toml"), "name = \"lib\"\n").unwrap();
    let snapshot = |dir: &Path| {
        let mut files = Artifacts::new();
        collect(dir, dir, &mut files);
        files
    };
    let counts = |s: &Json| {
        let obj = s.get("objects").unwrap_or_else(|| panic!("{s:?}"));
        (
            obj.get("compiled").unwrap().as_i64().unwrap(),
            obj.get("reused").unwrap().as_i64().unwrap(),
        )
    };

    for fast in [false, true] {
        fs::write(&main, ROOT).unwrap();
        fs::write(&leaf, DEP).unwrap();
        let start = |dir: &Path| {
            let mut cmd = Command::new(env!("CARGO_BIN_EXE_ingot"));
            if fast {
                cmd.args(["build", "--fast"]);
            } else {
                cmd.arg("build");
            }
            cmd.current_dir(&project)
                .args(["--incremental", "--timings", "--json", "-o"])
                .arg(dir.join(ARTIFACT))
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()
                .unwrap()
        };
        let mut session = start(&out);
        let mut lines = BufReader::new(session.stdout.take().unwrap()).lines();
        let mut request = |cmd: &str, ok: bool| {
            writeln!(session.stdin.as_mut().unwrap(), "{cmd}").unwrap();
            loop {
                let row = json::parse(&lines.next().unwrap().unwrap()).unwrap();
                if row.get("type").and_then(Json::as_str) == Some("summary") {
                    assert_eq!(row.get("ok").and_then(Json::as_bool), Some(ok), "{row:?}");
                    assert!(row.get("timings_ns").is_some());
                    break row;
                }
                assert!(!ok, "{row:?}");
            }
        };

        let phase = |row: &Json, group: &str, key: &str| {
            row.get(group).unwrap().get(key).unwrap().as_i64().unwrap()
        };
        let cold = request("build", true);
        let Json::Object(fields) = cold.get("llvm_ns").unwrap() else {
            panic!("{cold:?}")
        };
        assert_eq!(
            phase(&cold, "timings_ns", "llvm"),
            fields.iter().map(|(_, v)| v.as_i64().unwrap()).sum::<i64>()
        );
        for stage in ["inline", "extract", "compile"] {
            assert!(phase(&cold, "llvm_ns", stage) > 0);
        }
        let (total, reused) = counts(&cold);
        assert!(total > 1 && reused == 0);
        let first = snapshot(&out);
        // A direct call crossing a partition still obeys `inline fn` even
        // under --fast. The method is never taken as a function value.
        let ir = std::str::from_utf8(&first[Path::new("prog.ll")]).unwrap();
        let load = ir
            .lines()
            .find(|l| {
                l.starts_with("define ")
                    && l.contains("std.sync.Atomic")
                    && l.contains(".load")
                    && l.contains("alwaysinline")
            })
            .unwrap();
        let executable = out.join(ARTIFACT);
        let symbols = llvm_tool("llvm-nm", &executable, &["--defined-only"]);
        assert!(!symbols.contains(load.split('"').nth(1).unwrap()));
        assert!(symbols.lines().any(|line| line.ends_with("start_tasks")));
        let status = || Command::new(&executable).status().unwrap().code().unwrap();
        assert_eq!(status(), 4);
        // Existing products must never serve as object inputs.
        fs::write(&executable, "junk").unwrap();
        fs::write(out.join("prog.ll"), "junk").unwrap();
        let same = request("", true);
        assert_eq!(counts(&same), (0, total));
        for phase_name in ["declarations", "ownership", "ir"] {
            assert_eq!(phase(&same, "timings_ns", phase_name), 0);
        }
        assert!(phase(&same, "llvm_ns", "reuse") > 0);
        assert_eq!(phase(&same, "llvm_ns", "inline"), 0);
        assert!(phase(&same, "timings_ns", "link") > 0);
        compare(&first, &snapshot(&out), "repeated", "incremental");

        // A source edit can leave the LLVM input unchanged. It still
        // requires a fresh check, even if all objects are reusable.
        fs::write(&main, format!("{ROOT}// appended\n")).unwrap();
        let comment = request("build", true);
        assert_eq!(counts(&comment), (0, total));
        assert!(phase(&comment, "timings_ns", "declarations") > 0);
        fs::write(&main, ROOT).unwrap();

        // A new object set followed by a failed link must never become
        // associated with the previous successful build's inputs.
        let manifest = project.join("ingot.toml");
        let original = fs::read_to_string(&manifest).unwrap();
        let target = cold.get("target").unwrap().as_str().unwrap();
        fs::write(
            &manifest,
            format!("{original}\n[link.{target}]\nlibs = [\"ingot_test_missing_link_input\"]\n"),
        )
        .unwrap();
        fs::write(&main, ROOT.replace("\"4\"", "\"8\"")).unwrap();
        let rejected = request("build", false);
        assert!(phase(&rejected, "timings_ns", "link") > 0);
        compare(&first, &snapshot(&out), "link error", "incremental");
        fs::write(&manifest, original).unwrap();
        fs::write(&main, ROOT).unwrap();
        request("build", true);
        assert_eq!(status(), 4);

        request("invalid", false);
        fs::write(&leaf, DEP.replace("data[0]", "false")).unwrap();
        assert!(request("build", false).get("objects").is_none());
        compare(&first, &snapshot(&out), "failed", "incremental");

        // Same-sized library edit and a line shift in the caller both
        // rebuild application code. Compare the debug info too.
        fs::write(&leaf, DEP.replace("'0'", "'1'")).unwrap();
        assert_eq!(counts(&request("build", true)), (1, total - 1));
        assert_eq!(status(), 3);
        fs::write(&main, format!("\n\n{ROOT}")).unwrap();
        assert_eq!(counts(&request("build", true)), (1, total - 1));
        session.stdin.take();
        assert!(session.wait().unwrap().success());
        let mut cold = start(&fresh);
        writeln!(cold.stdin.take().unwrap(), "build").unwrap();
        let output = cold.wait_with_output().unwrap();
        assert!(output.status.success(), "{output:?}");
        let summary = json::parse(String::from_utf8_lossy(&output.stdout).trim()).unwrap();
        assert_eq!(counts(&summary), (total, 0));
        compare(&snapshot(&fresh), &snapshot(&out), "edited", "incremental");
        dwarf(&debug_file(&out), &["--verify"]);
    }
    fs::remove_dir_all(base).unwrap();
}
