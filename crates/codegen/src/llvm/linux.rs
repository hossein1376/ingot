//! Linux/glibc executable publication. The LLVM driver supplies startup
//! objects, library search paths and the interpreter for the selected triple.
//! The object-only path never consults these settings.

use super::{HOST, LinkError, LinkInputs, NativeTarget, Work, run};
use std::path::{Path, PathBuf};
use std::process::Command;

pub(super) struct Toolchain {
    sysroot: Option<PathBuf>,
    ld: Option<PathBuf>,
}

// Probe glibc's development files, not just the presence of a directory.
// Debian multiarch and ordinary lib64/lib layouts are supported.
fn has_startup(root: &Path) -> bool {
    root.is_absolute()
        && ["usr/lib/x86_64-linux-gnu", "usr/lib64", "usr/lib"]
            .iter()
            .any(|dir| {
                let lib = root.join(dir);
                ["Scrt1.o", "crti.o", "crtn.o", "libc.so", "libm.so"]
                    .iter()
                    .all(|file| lib.join(file).is_file())
            })
}

fn elf_linker(path: &Path) -> bool {
    path.is_absolute()
        && path.is_file()
        && Command::new(path)
            .arg("--version")
            .output()
            .is_ok_and(|out| {
                let banner = String::from_utf8_lossy(&out.stdout);
                out.status.success()
                    && (banner.starts_with("GNU ld")
                        || banner.split_whitespace().any(|word| word == "LLD"))
            })
}

fn toolchain() -> Result<Toolchain, Vec<String>> {
    let native = HOST.is_some_and(|t| t.platform.os == "linux");
    let sysroot = std::env::var_os("INGOT_LINUX_SYSROOT").map(PathBuf::from);
    let ld = std::env::var_os("INGOT_LINUX_LD").map(PathBuf::from);
    let mut missing = Vec::new();
    match sysroot.as_deref() {
        Some(path) if !has_startup(path) => {
            missing.push(
                "an absolute glibc x86-64 sysroot with PIE startup files in INGOT_LINUX_SYSROOT"
                    .into(),
            );
        }
        None if !native => missing.push("a Linux x86-64 sysroot (INGOT_LINUX_SYSROOT)".into()),
        None if !has_startup(Path::new("/")) => {
            missing.push("glibc x86-64 development files".into())
        }
        _ => {}
    }
    match ld.as_deref() {
        Some(path) if !elf_linker(path) => {
            missing.push("the absolute path to GNU ld or ld.lld in INGOT_LINUX_LD".into());
        }
        None if !native => missing.push("an ELF linker (INGOT_LINUX_LD)".into()),
        None if !elf_linker(Path::new("/usr/bin/ld")) => missing.push("GNU ld".into()),
        _ => {}
    }
    if missing.is_empty() {
        Ok(Toolchain { sysroot, ld })
    } else {
        Err(missing)
    }
}

pub(super) fn missing_requirements(has_llvm: bool) -> Vec<String> {
    let mut missing = toolchain().err().unwrap_or_default();
    if !has_llvm {
        missing.push("the pinned LLVM 22 clang".into());
    }
    missing
}

pub(super) fn prepare(inputs: &LinkInputs<'_>) -> Result<Toolchain, LinkError> {
    if !inputs.frameworks.is_empty() {
        return Err(LinkError::Link("Linux does not support frameworks".into()));
    }
    toolchain().map_err(|missing| {
        LinkError::Toolchain(format!(
            "Linux executable linking needs {}",
            missing.join(" and ")
        ))
    })
}

pub(super) fn link(
    tools: Toolchain,
    clang: &Path,
    work: &Work,
    target: NativeTarget,
    result: &Path,
    inputs: LinkInputs<'_>,
) -> Result<(), LinkError> {
    let mut link = Command::new(clang);
    target.configure(&mut link);
    if let Some(path) = tools.sysroot {
        link.arg("--sysroot").arg(path);
    }
    if let Some(path) = tools.ld {
        let mut flag = std::ffi::OsString::from("--ld-path=");
        flag.push(path);
        link.arg(flag);
    }
    link.current_dir(&work.0)
        .args(["-pie", "-Wl,--build-id=sha1", "-o"])
        .arg(result)
        .arg("module.o");
    for obj in inputs.objects {
        link.arg(std::path::absolute(obj)?);
    }
    for lib in inputs.libs {
        link.arg(format!("-l{lib}"));
    }
    run(link.args(["-lm", "-pthread"]), "clang")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requires_a_real_sysroot_and_linker() {
        let dir = Work::new(&std::env::temp_dir()).unwrap();
        assert!(!has_startup(&dir.0));
        assert!(!has_startup(Path::new(".")));
        assert!(!elf_linker(&dir.0));
        assert!(!elf_linker(Path::new("ld")));
        assert!(!elf_linker(Path::new("/bin/echo")));
    }
}
