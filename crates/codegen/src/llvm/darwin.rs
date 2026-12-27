//! Apple arm64 link driver, SDK discovery and Mach-O debug bundle.

use super::{HOST, LinkError, LinkInputs, NativeTarget, Target, Work, run};
use ingot_diag::timings::{Phase, Timings};
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};

pub(super) fn missing_requirements(target: Target, has_llvm: bool) -> Vec<String> {
    if !HOST.is_some_and(|h| h.platform == target.platform) {
        return vec!["the macOS arm64 host toolchain".into()];
    }
    let mut missing = Vec::new();
    if !has_llvm {
        missing.push("the pinned LLVM 22 clang".into());
    }
    if macos_sdk().is_none() {
        missing.push("the macOS SDK".into());
    }
    missing
}

/// The macOS SDK the pinned clang's link step reads. `xcrun` is the same lookup the
/// system's clang uses, so a present path means the link inputs exist.
fn macos_sdk() -> Option<PathBuf> {
    let output = Command::new("/usr/bin/xcrun")
        .args(["--show-sdk-path"])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let path = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let path = PathBuf::from(path);
    path.is_dir().then_some(path)
}

/// Use the same driver and target settings as the source link, including
/// Darwin's normal preprocessing. If a second process can't be started,
/// leave the source in the ordinary link command.
pub(super) fn start_switch(
    clang: &Path,
    work: &Work,
    target: NativeTarget,
    source: &Path,
    standalone: bool,
) -> Result<Option<Child>, LinkError> {
    let mut assemble = Command::new(clang);
    target.configure(&mut assemble);
    if standalone {
        assemble.args(["--no-default-config", "-x", "assembler"]);
    }
    Ok(assemble
        .current_dir(&work.0)
        .env("ZERO_AR_DATE", "1")
        .arg("-c")
        .arg(std::path::absolute(source)?)
        .args(["-o", "switch.o"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .ok())
}

pub(super) fn link(
    clang: &Path,
    work: &Work,
    target: NativeTarget,
    result: &Path,
    inputs: LinkInputs<'_>,
    timings: &mut Timings,
) -> Result<Option<OsString>, LinkError> {
    // A one-step clang link would record a random temporary object name
    // and its modification time in the Mach-O OSO debug map. Keep just
    // "module.o", timestamp zero, and run dsymutil where it can find it.
    let mut link = Command::new(clang);
    target.configure(&mut link);
    link.current_dir(&work.0)
        .env("ZERO_AR_DATE", "1")
        .args(["-Xlinker", "-oso_prefix", "-Xlinker"])
        .arg(work.0.join(""))
        .arg("-o")
        .arg(result)
        .arg("module.o");
    for path in inputs.objects {
        link.arg(std::path::absolute(path)?);
    }
    for lib in inputs.libs {
        link.arg(format!("-l{lib}"));
    }
    for framework in inputs.frameworks {
        link.arg("-framework").arg(framework);
    }
    run(&mut link, "clang")?;
    timings.enter(Phase::Debug);
    run(
        Command::new(clang.with_file_name("dsymutil"))
            .current_dir(&work.0)
            .args(["--num-threads", "1"])
            .arg(result),
        "dsymutil",
    )?;

    let mut bundle = result.file_name().expect("link output name").to_owned();
    bundle.push(".dSYM");
    Ok(Some(bundle))
}
