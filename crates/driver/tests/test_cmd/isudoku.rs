//! End-to-end Sudoku reports, including the boundaries of the stream reader.
use super::{BOTH, check_package_tests, scratch};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

fn build(dir: &Path, opt: bool) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let exe = dir.join("isudoku");
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_ingot"));
    cmd.arg("build").env("INGOT_STD", root.join("std"));
    if !opt {
        cmd.arg("--fast");
    }
    let built = cmd
        .arg(root.join("crates/driver/tests/data/isudoku_scalar"))
        .arg("-o")
        .arg(&exe)
        .output()
        .unwrap();
    assert!(built.status.success(), "{built:?}");
    exe
}

#[test]
fn isudoku_package_runs_in_both_native_modes() {
    check_package_tests(&[("packages/isudoku", 9)]);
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
    let mut baseline = None;
    for opt in BOTH {
        let exe = build(&dir, opt);
        let out = Command::new(&exe)
            .stdin(fs::File::open(&input).unwrap())
            .output()
            .unwrap();
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        let stdout = String::from_utf8(out.stdout).unwrap();
        let mut lines = stdout.lines();
        for expected in [
            "invalid 0".to_string(),
            format!("unique {SOLVED} 1"),
            "invalid 0".to_string(),
            format!("unique {SOLVED} 2"),
            format!("unique {SOLVED} 2"),
            "unsolvable 1".to_string(),
        ] {
            assert_eq!(lines.next(), Some(expected.as_str()), "{stdout}");
        }
        for _ in 0..5 {
            assert_eq!(lines.next(), Some("invalid 0"));
        }
        let count = lines.next().unwrap().strip_prefix("multiple ").unwrap();
        assert!(count.parse::<u64>().unwrap() > 81);
        assert_eq!(lines.next().unwrap(), format!("unique {SOLVED} 1"));
        assert!(lines.next().is_none() && stdout.ends_with('\n'));
        assert_eq!(baseline.get_or_insert_with(|| stdout.clone()), &stdout);

        let empty = Command::new(&exe).stdin(Stdio::null()).output().unwrap();
        assert!(empty.status.success() && empty.stdout.is_empty() && empty.stderr.is_empty());
        fs::write(dir.join("cr"), format!("{SOLVED}\r")).unwrap();
        let cr = Command::new(&exe)
            .stdin(fs::File::open(dir.join("cr")).unwrap())
            .output()
            .unwrap();
        assert!(cr.status.success());
        assert_eq!(cr.stdout, b"invalid 0\n");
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
            let out = Command::new(&exe)
                .arg("parallel")
                .env("INGOT_TASK_WORKERS", n)
                .stdin(fs::File::open(&input).unwrap())
                .output()
                .unwrap();
            assert!(
                out.status.success() && out.stderr.is_empty(),
                "{n}: {out:?}"
            );
            let text = String::from_utf8(out.stdout).unwrap();
            let results: Vec<_> = text
                .lines()
                .map(|row| {
                    let (label, count) = row.rsplit_once(' ').unwrap();
                    assert!(count.parse::<u64>().unwrap() > 0);
                    label
                })
                .collect();
            assert_eq!(results, expected.repeat(3), "workers={n} opt={opt}");
        }
    }
    fs::remove_dir_all(dir).unwrap();
}
