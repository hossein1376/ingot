//! End-to-end Sudoku reports, including the boundaries of the stream reader.
use super::{BOTH, check_package_tests, run_workers, scratch, scripted_io};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

fn build(dir: &Path, opt: bool) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    build_with_std(dir, opt, &root.join("std"))
}

fn build_with_std(dir: &Path, opt: bool, std: &Path) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let exe = dir.join("isudoku");
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_ingot"));
    cmd.arg("build").env("INGOT_STD", std);
    if !opt {
        cmd.arg("--fast");
    }
    let built = cmd
        .arg(root.join("examples/isudoku"))
        .arg("-o")
        .arg(&exe)
        .output()
        .unwrap();
    assert!(built.status.success(), "{built:?}");
    exe
}

#[test]
fn isudoku_package_runs_in_both_native_modes() {
    check_package_tests(&[("packages/isudoku", 9), ("examples/isudoku", 4)]);
}

const SOLVED: &str = concat!(
    "123456789",
    "456789123",
    "789123456",
    "234567891",
    "567891234",
    "891234567",
    "345678912",
    "678912345",
    "912345678",
);

#[test]
fn isudoku_classifies_and_recovers_at_record_boundaries() {
    let dir = scratch("isudoku");
    let mut raw = vec![b'x'; 8109];
    raw.push(b'\n');
    raw.extend(SOLVED.bytes());
    // CR is the last byte in an 8 KiB read. The LF starts the next one.
    assert_eq!(raw.len(), 8191);
    raw.extend(b"\r\n\n");
    raw.extend(format!("0{}\n", &SOLVED[1..]).bytes());
    raw.extend(format!("{}.\n", &SOLVED[..80]).bytes());
    // A row is forced to end in 9. Its last column already contains 9.
    raw.extend(format!("12345678.{}9{}\n", ".".repeat(26), ".".repeat(45)).bytes());
    // Conflicts in just a box, just a row, and just a column.
    for i in [10, 5, 45] {
        let mut line = vec![b'.'; 81];
        line[0] = b'1';
        line[i] = b'1';
        raw.extend(line);
        raw.push(b'\n');
    }
    raw.extend([0xff; 81]);
    raw.push(b'\n');
    raw.extend(SOLVED.bytes());
    raw.extend([b'.'; 100_000]);
    raw.push(b'\n');
    raw.extend([b'.'; 81]);
    raw.push(b'\n');
    raw.extend(SOLVED.bytes()); // final unterminated line
    let input = dir.join("puzzles");
    fs::write(&input, raw).unwrap();
    let expected = format!(
        "invalid\nunique {SOLVED}\ninvalid\nunique {SOLVED}\nunique {SOLVED}\nunsolvable\n\
         invalid\ninvalid\ninvalid\ninvalid\ninvalid\nmultiple\nunique {SOLVED}\n"
    );
    for opt in BOTH {
        let exe = build(&dir, opt);
        let out = Command::new(&exe)
            .stdin(fs::File::open(&input).unwrap())
            .output()
            .unwrap();
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        assert_eq!(out.stdout, expected.as_bytes());

        let empty = Command::new(&exe).stdin(Stdio::null()).output().unwrap();
        assert!(empty.status.success() && empty.stdout.is_empty() && empty.stderr.is_empty());
        fs::write(dir.join("cr"), format!("{SOLVED}\r")).unwrap();
        let cr = Command::new(&exe)
            .stdin(fs::File::open(dir.join("cr")).unwrap())
            .output()
            .unwrap();
        assert!(cr.status.success());
        assert_eq!(cr.stdout, b"invalid\n");
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn isudoku_parallel_search_keeps_classifications_across_worker_counts() {
    let dir = scratch("isudoku-parallel");
    // The first and third boards require exploring every surviving branch.
    // Alternate with ambiguous boards to catch stale cancellation flags.
    let puzzles = concat!(
        ".7.........5.6.3.9.6.3..1.5.26.........9....7...81.9...8...24.........927..4.3...\n",
        "......5365.32.97....4.........9...17.89.3..........4..1..7.............3.....218.\n",
        "0.2006109.00.20..8860940.203076840905400020.3009.000060.0.69...4..0...3.00000..6.\n",
        ".................................................................................\n",
    );
    let expected = [
        "unique 379145268145268379268379145926537814814926537537814926681792453453681792792453681",
        "multiple",
        "unsolvable",
        "multiple",
    ];
    let input = dir.join("puzzles");
    fs::write(&input, puzzles.repeat(3)).unwrap();
    for opt in BOTH {
        let exe = build(&dir, opt);
        let ir = fs::read_to_string(exe.with_extension("ll")).unwrap();
        assert!(ir.contains("; spawn: pool-eligible reason=polling polls_cancellation=true"));
        for n in ["1", "2", "8", "16"] {
            let out = run_workers(
                Command::new(&exe)
                    .args(["--mode", "parallel", "--workers", n, "--stats"])
                    .arg(&input)
                    .stdout(Stdio::piped()),
                "1",
            );
            assert!(out.status.success(), "{n}: {out:?}");
            let text = String::from_utf8(out.stdout).unwrap();
            assert_eq!(
                text,
                (expected.join("\n") + "\n").repeat(3),
                "workers={n} opt={opt}"
            );
            let msg = String::from_utf8(out.stderr).unwrap();
            let stats: std::collections::BTreeMap<_, _> = msg
                .split_ascii_whitespace()
                .map(|field| {
                    let (name, count) = field.split_once('=').unwrap();
                    (name, count.parse::<u64>().unwrap())
                })
                .collect();
            assert_eq!(stats["records"], 12);
            assert_eq!(stats["unique"], 3);
            assert_eq!(stats["unsolvable"], 3);
            assert_eq!(stats["multiple"], 6);
            assert_eq!(stats["invalid"], 0);
            assert!((3..=6).contains(&stats["stops"]));
            assert!((24..=192).contains(&stats["started"]));
            assert!(stats["interrupted"] <= stats["started"]);
            assert!(stats["interrupted_nodes"] <= stats["nodes"]);
            assert_eq!(stats["interrupted_nodes"] % 32, 0);
            assert!(stats.contains_key("drain_ns"));
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn isudoku_closes_the_input_once_and_preserves_the_first_error() {
    let (std, dir) = scripted_io(
        &[("let n = ", "read"), ("return ", "close")],
        r##"
static input_fd: Atomic[i32] = Atomic[i32].init(-1);
unsafe fn scripted_read(fd: i32, buf: *mut u8, len: i64) -> i64 {
    input_fd.store(fd, .relaxed);
    return unsafe("read into the caller's buffer") { read(fd, buf, len) };
}
unsafe fn scripted_close(fd: i32) -> i32 {
    let result = unsafe("consume the real descriptor") { close(fd) };
    if fd == input_fd.load(.relaxed) {
        unsafe("mark the close attempt and report failure") { _ = write(2, "#".ptr, 1); }
        return -1;
    }
    return result;
}
"##,
    );
    let src = dir.join("input");
    fs::write(&src, b"?\n").unwrap();
    for opt in BOTH {
        let exe = build_with_std(&dir, opt, &std);
        let out = Command::new(&exe)
            .arg("--stats")
            .arg(&src)
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(6), "{out:?}");
        assert_eq!(out.stdout, b"invalid\n");
        assert_eq!(out.stderr, b"#isudoku: failed to close input\n");
        let out = Command::new(&exe)
            .arg(&src)
            .stdout(fs::File::open("/dev/null").unwrap())
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(5), "{out:?}");
        assert_eq!(out.stderr, b"#isudoku: failed to write stdout\n");
    }
    fs::remove_dir_all(dir.parent().unwrap()).unwrap();
}

#[test]
fn isudoku_cli_handles_paths_option_errors_aliases_and_failed_writes() {
    use std::io::Write;
    let dir = scratch("isudoku-options");
    let puzzles = format!("{SOLVED}\n?\n");
    let src = dir.join("--stats");
    fs::write(&src, &puzzles).unwrap();
    for opt in BOTH {
        let exe = build(&dir, opt);
        for args in [
            &["--unknown"][..],
            &["--mode"],
            &["--mode", "other"],
            &["--stats", "--stats"],
            &["--mode", "parallel", "--workers", "0"],
            &["--mode", "parallel", "--workers", "17"],
            &["--mode", "parallel", "--workers", "+1"],
            &["--workers", "2"],
            &["a", "b"],
        ] {
            let out = Command::new(&exe).args(args).output().unwrap();
            assert_eq!(out.status.code(), Some(4), "{args:?}: {out:?}");
            assert!(out.stdout.is_empty() && out.stderr.starts_with(b"usage: isudoku "));
        }
        let out = Command::new(&exe)
            .current_dir(&dir)
            .args(["--stats", "--", "--stats"])
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
        let expected = format!("unique {SOLVED}\ninvalid\n");
        assert_eq!(out.stdout, expected.as_bytes());
        let stats = String::from_utf8(out.stderr).unwrap();
        for field in [
            "records=2",
            "unique=1",
            "invalid=1",
            "unsolvable=0",
            "multiple=0",
            "nodes=1",
            "started=0",
            "interrupted=0",
            "interrupted_nodes=0",
            "stops=0",
            "drain_ns=0",
        ] {
            assert!(
                stats.split_ascii_whitespace().any(|s| s == field),
                "{stats}"
            );
        }
        let mut pipe = Command::new(&exe)
            .args(["--mode", "parallel", "--workers", "2", "-"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        pipe.stdin
            .take()
            .unwrap()
            .write_all(puzzles.as_bytes())
            .unwrap();
        let out = pipe.wait_with_output().unwrap();
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        assert_eq!(out.stdout, expected.as_bytes());
        for bad in [dir.join("missing"), dir.clone()] {
            let out = Command::new(&exe).arg(bad).output().unwrap();
            assert_eq!(out.status.code(), Some(6), "{out:?}");
            assert!(out.stdout.is_empty() && !out.stderr.is_empty());
        }
        for file in [false, true] {
            let mut cmd = Command::new(&exe);
            if file {
                cmd.arg(&src);
            } else {
                cmd.stdin(fs::File::open(&src).unwrap());
            }
            let out = run_workers(
                cmd.stdout(fs::OpenOptions::new().append(true).open(&src).unwrap()),
                "1",
            );
            assert_eq!(out.status.code(), Some(5), "{out:?}");
            assert_eq!(out.stderr, b"isudoku: input and output are the same file\n");
            assert_eq!(fs::read(&src).unwrap(), puzzles.as_bytes());
        }
        // A read-only descriptor deterministically rejects writes.
        for stats in [false, true] {
            let mut cmd = Command::new(&exe);
            let fd = fs::File::open("/dev/null").unwrap();
            if stats {
                cmd.arg("--stats").stderr(fd);
            } else {
                cmd.stdout(fd);
            }
            let out = cmd.arg(&src).output().unwrap();
            assert_eq!(out.status.code(), Some(5), "{out:?}");
            if stats {
                assert_eq!(out.stdout, expected.as_bytes());
            }
        }
    }
    fs::remove_dir_all(dir).unwrap();
}
