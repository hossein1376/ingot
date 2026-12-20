//! An independent byte-key client. Check exact inputs to the hash, including
//! length prefixes and the custom method reached only inside a composite.

use std::fmt::Write;
use std::path::Path;
use std::process::Command;

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &byte| {
        (h ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3)
    })
}

fn expected() -> String {
    let input: Vec<u8> = (0..=255).collect();
    let mut lines = String::new();
    for n in 0..=input.len() {
        let mut key = (n as u64).to_le_bytes().to_vec();
        key.extend_from_slice(&input[..n]);
        writeln!(lines, "{}", hash(&key)).unwrap();
    }
    // [none, some(Key { field: [1, 2, 3], ignored: 42 })]. The implementation
    // contributes its own marker followed by the byte slice, ignoring 42.
    let mut composite = 2u64.to_le_bytes().to_vec();
    composite.extend([0, 1]);
    composite.extend(0x1234_abcdu32.to_le_bytes());
    composite.extend(3u64.to_le_bytes());
    composite.extend([1, 2, 3]);
    writeln!(lines, "{}", hash(&composite)).unwrap();
    writeln!(lines, "{}", hash(&[1, 0xfe, 0xff])).unwrap(); // (true, -2i16)
    lines
}

#[test]
fn generic_and_dynamic_hashing_match_owned_and_borrowed_keys() {
    let client = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/hash_client");
    let compiler = env!("CARGO_BIN_EXE_ingot");
    let check = Command::new(compiler)
        .args(["check", "--all-targets"])
        .arg(&client)
        .output()
        .unwrap();
    assert!(check.status.success(), "{check:?}");

    let dir = std::env::temp_dir().join(format!("ingot-hash-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let expected = expected();
    for fast in [true, false] {
        let exe = dir.join(if fast { "fast" } else { "opt" });
        let mut build = Command::new(compiler);
        build.arg("build");
        if fast {
            build.arg("--fast");
        }
        let out = build.arg(&client).arg("-o").arg(&exe).output().unwrap();
        assert!(out.status.success(), "{out:?}");
        let run = Command::new(exe).output().unwrap();
        assert!(run.status.success() && run.stderr.is_empty(), "{run:?}");
        assert_eq!(
            String::from_utf8_lossy(&run.stdout),
            expected,
            "fast={fast}"
        );
    }
    std::fs::remove_dir_all(dir).unwrap();
}
