//! Native IPK1 compatibility vectors independent of the Ingot encoder.
use super::{BOTH, check_package_tests, scratch};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

fn build(dir: &Path, source: &str, opt: bool) -> PathBuf {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let exe = dir.join("ipack");
    let mut build = Command::new(env!("CARGO_BIN_EXE_ingot"));
    build.arg("build").env("INGOT_STD", root.join("std"));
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
    check_package_tests(&[("packages/ipack", 5)]);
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
