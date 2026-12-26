//! Native IPK1 compatibility vectors independent of the Ingot encoder.
use super::{BOTH, check_package_tests, scratch};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::time::{Duration, Instant};

fn build(dir: &Path, source: &str, opt: bool) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    build_with_std(dir, source, opt, &root.join("std"))
}

fn build_with_std(dir: &Path, source: &str, opt: bool, std: &Path) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let exe = dir.join(source.rsplit('/').next().unwrap());
    let mut build = Command::new(env!("CARGO_BIN_EXE_ingot"));
    build.arg("build").env("INGOT_STD", std);
    if !opt {
        build.arg("--fast");
    }
    let out = build
        .arg(root.join(source))
        .arg("-o")
        .arg(&exe)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    exe
}

fn run(exe: &Path, args: &[&str], input: &[u8]) -> Output {
    let file = exe.parent().unwrap().join("input");
    fs::write(&file, input).unwrap();
    Command::new(exe).args(args).arg(file).output().unwrap()
}

fn frame(length: u32, payload: &[u8]) -> Vec<u8> {
    let stored = u32::try_from(payload.len()).unwrap();
    [
        b"IPK1".as_slice(),
        &length.to_le_bytes(),
        &stored.to_le_bytes(),
        payload,
        &[0; 8],
    ]
    .concat()
}

fn vectors(exe: &Path, encode: &[&str], decode: &[&str]) {
    for data in [&[][..], b"ABC", b"\0\xff\x01\x02"] {
        let expected = if data.is_empty() {
            [b"IPK1".as_slice(), &[0; 8]].concat()
        } else {
            frame(data.len() as u32, data)
        };
        let output = run(exe, encode, data);
        assert!(output.status.success(), "{output:?}");
        assert_eq!(output.stdout, expected);
        let output = run(exe, decode, &expected);
        assert!(output.status.success(), "{output:?}");
        assert_eq!(output.stdout, data);
    }

    // A 131-byte overlapping copy at distance 2 after a two-byte literal.
    let wire = frame(133, b"\x01ab\xff\x02\0");
    let output = run(exe, decode, &wire);
    assert!(output.status.success(), "{output:?}");
    assert_eq!(output.stdout, b"ab".repeat(67)[..133]);
    // Fill 65,535 bytes with a literal and overlapping repeats. The last
    // token reaches the first four bytes using the maximum distance.
    let mut payload = vec![34];
    payload.extend(0..35);
    payload.extend([255, 1, 0].repeat(500));
    payload.extend([128, 255, 255]);
    let output = run(exe, decode, &frame(65539, &payload));
    assert!(output.status.success(), "{output:?}");
    assert_eq!(output.stdout.len(), 65539);
    assert_eq!(output.stdout[65535..], [0, 1, 2, 3]);

    // Even adjacent short records have independent histories.
    let mut cross_block = wire[..wire.len() - 8].to_vec();
    cross_block.extend_from_slice(&frame(4, &[128, 1, 0])[4..]);
    let mut trailing = wire.clone();
    trailing.push(0);
    for invalid in [
        b"IPK0\0\0\0\0\0\0\0\0".to_vec(),
        wire[..11].to_vec(),
        wire[..wire.len() - 1].to_vec(),
        trailing,
        cross_block,
        frame(262145, b"a"),
        frame(3, b""),
        frame(0, b"a"),
        frame(1, b"ab"),
        frame(12, b"\x7fx"),
        frame(8, b"\x80\x01"),
        frame(8, b"\x00x\x83\0\0"),
        frame(8, b"\x00x\x83\x02\0"),
        frame(132, b"\x01ab\xff\x02\0"),
        frame(134, b"\x01ab\xff\x02\0"),
    ] {
        let output = run(exe, decode, &invalid);
        assert_eq!(output.status.code(), Some(2), "{invalid:?}: {output:?}");
    }
}

#[test]
fn package_tests_in_both_pipelines() {
    check_package_tests(&[("packages/ipack", 8)]);
}

#[test]
fn scalar_matches_ipk1_vectors_and_rejects_bad_lengths() {
    let dir = scratch("ipack");
    for opt in BOTH {
        let exe = build(&dir, "crates/driver/tests/data/ipack_scalar", opt);
        vectors(&exe, &["c"], &["d"]);
    }
    fs::remove_dir_all(dir).unwrap();
}

fn pipeline(exe: &Path, mode: &str, jobs: usize, bytes: &[u8], blocks: usize) -> Vec<u8> {
    let dir = exe.parent().unwrap();
    let input = dir.join("input");
    let output = dir.join("output");
    fs::write(&input, bytes).unwrap();
    let mut command = Command::new(exe);
    command
        .arg(mode)
        .arg(jobs.to_string())
        .arg(&input)
        .arg("stats")
        .stdout(fs::File::create(&output).unwrap());
    let result = bounded(&mut command);
    assert!(result.status.success(), "{result:?}");
    let stats = String::from_utf8(result.stderr).unwrap();
    let mut fields = stats.split_whitespace();
    let mut field = |key| {
        fields
            .next()
            .unwrap()
            .strip_prefix(key)
            .unwrap()
            .parse::<usize>()
            .unwrap()
    };
    assert_eq!(field("blocks="), blocks);
    let live = field("peak_live=");
    let withheld = field("peak_reorder=");
    assert!(
        live > 0 && live <= jobs && live <= blocks && withheld < live,
        "{stats}"
    );
    fs::read(output).unwrap()
}

fn bounded(cmd: &mut Command) -> Output {
    let mut child = cmd.stderr(Stdio::piped()).spawn().unwrap();
    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        if start.elapsed() >= Duration::from_secs(20) {
            let _ = child.kill();
            panic!("pipeline stalled: {:?}", child.wait_with_output());
        }
        std::thread::sleep(Duration::from_millis(2));
    }
    child.wait_with_output().unwrap()
}

#[test]
fn positional_pipeline_orders_mixed_blocks_and_drains_errors() {
    const SIZE: usize = 1 << 18;
    let dir = scratch("ipack-pipeline");
    // Uneven blocks, with a short tail and more blocks than the I/O permit count.
    let mut data = vec![0; 19 * SIZE + 73];
    let mut state = 7u32;
    for (i, b) in data.chunks_mut(SIZE).enumerate() {
        if i % 3 == 0 {
            for byte in b {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                *byte = (state >> 24) as u8;
            }
        } else {
            b.fill(i as u8);
        }
    }
    for opt in BOTH {
        let scalar = build(&dir, "crates/driver/tests/data/ipack_scalar", opt);
        let reference = run(&scalar, &["c"], &data);
        assert!(reference.status.success());
        let exe = build(&dir, "crates/driver/tests/data/ipack_pipeline", opt);
        vectors(&exe, &["c", "3"], &["d", "3"]);
        for jobs in [1, 4, 17] {
            let packed = pipeline(&exe, "c", jobs, &data, 20);
            assert!(
                packed == reference.stdout,
                "noncanonical output for {jobs} jobs"
            );
            assert!(
                pipeline(&exe, "d", jobs, &packed, 20) == data,
                "incorrect block ordering"
            );
        }

        let file = dir.join("input");
        // Preserve content even if the output descriptor aliases the input.
        fs::write(&file, &data).unwrap();
        for (mode, out) in [
            (
                "c",
                fs::OpenOptions::new().append(true).open(&file).unwrap(),
            ),
            // Decompression writes only after submitting the first window.
            ("d", fs::File::open("/dev/null").unwrap()),
        ] {
            let bytes = if mode == "c" {
                &data
            } else {
                &reference.stdout
            };
            if mode == "d" {
                fs::write(&file, bytes).unwrap();
            }
            let result = bounded(Command::new(&exe).args([mode, "4"]).arg(&file).stdout(out));
            assert_eq!(result.status.code(), Some(5), "{result:?}");
            assert!(&fs::read(&file).unwrap() == bytes);
        }
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn delayed_first_read_fills_the_reorder_window_before_emission() {
    // In this isolated runtime, block zero cannot finish until all three
    // later completions have been posted. Use a watchdog instead of sleeps
    // to establish the order, even on a machine with only one available CPU.
    let (std, dir) = super::scripted_io(
        &[("let n = ", "pread")],
        r#"
static posts: Atomic[i64] = Atomic[i64].init(0);

pub(pkg) fn posted() { _ = posts.add(1, .release); }

unsafe fn scripted_pread(fd: i32, buf: *mut u8, len: i64, offset: i64) -> i64 {
    if offset == 0 {
        while posts.load(.acquire) < 3 {
            os_sleep_ns(100000);
        }
    }
    return unsafe("forward the original request") { pread(fd, buf, len, offset) };
}
"#,
    );
    let sync = std.join("sync.ingot");
    let source = fs::read_to_string(&sync).unwrap();
    let wake = "rt.wake_channel(self as *Chan[T, A] as *u8, false);";
    assert!(source.contains(wake));
    let patched = source.replace(wake, &format!("{wake} macos.posted();"));
    fs::write(sync, format!("import std.sys.macos;\n{patched}")).unwrap();
    let source = "crates/driver/tests/data/ipack_pipeline";
    let data: Vec<_> = (1..=7).flat_map(|b| vec![b; 1 << 18]).collect();
    let file = dir.join("raw");
    let packed = dir.join("packed");
    fs::write(&file, &data).unwrap();
    let scalar = build(&dir, "crates/driver/tests/data/ipack_scalar", true);
    for opt in BOTH {
        let exe = build_with_std(&dir, source, opt, &std);
        let result = bounded(
            Command::new(&exe)
                .env("INGOT_IO_WORKERS", "4")
                .args(["c", "4"])
                .arg(&file)
                .arg("stats")
                .stdout(fs::File::create(&packed).unwrap()),
        );
        assert!(result.status.success(), "{result:?}");
        assert_eq!(result.stderr, b"blocks=7 peak_live=4 peak_reorder=3\n");
        let out = run(&scalar, &["d"], &fs::read(&packed).unwrap());
        assert!(out.status.success() && out.stdout == data);
    }
    fs::remove_dir_all(std.parent().unwrap()).unwrap();
}
