//! The pinned upstream LLVM 22: found by path, checked by major version, and used
//! as the driver for one IR text file.

use ingot_diag::timings::{Phase, Timings};
use ingot_sema::target::{Abi, CpuFlag, DebugFormat, HOST, LAYOUT, Linker, Object, Target};
use std::path::{Path, PathBuf};
use std::process::Command;

mod darwin;
mod linux;

/// The candidate paths of the pinned `clang`, in order. Apple's `/usr/bin/clang`
/// reads a different textual IR and is never one of them.
pub fn candidates() -> Vec<PathBuf> {
    if cfg!(target_os = "linux") {
        return vec![
            PathBuf::from("/usr/lib/llvm-22/bin/clang"),
            PathBuf::from("/usr/bin/clang-22"),
        ];
    }
    vec![
        PathBuf::from("/opt/homebrew/opt/llvm@22/bin/clang"),
        PathBuf::from("/usr/local/opt/llvm@22/bin/clang"),
    ]
}

/// Find the pinned clang. The message names what was found, so a user can install
/// the right toolchain.
pub fn find() -> Result<PathBuf, String> {
    let install = if cfg!(target_os = "linux") {
        "install clang-22"
    } else {
        "install Homebrew's `llvm@22`"
    };
    let paths = candidates();
    for path in &paths {
        if path.is_file() {
            let version = version_of(path)?;
            if version.0 == 22 {
                return Ok(path.clone());
            }
            return Err(format!(
                "the LLVM 22 toolchain is required, but {} is LLVM {}.{}.{}; {install}",
                path.display(),
                version.0,
                version.1,
                version.2
            ));
        }
    }
    Err(format!(
        "the LLVM 22 toolchain is required, but {} and {} were not found; {install}",
        paths[0].display(),
        paths[1].display()
    ))
}

fn version_of(path: &Path) -> Result<(u32, u32, u32), String> {
    let output = Command::new(path)
        .arg("--version")
        .output()
        .map_err(|e| format!("could not run {}: {e}", path.display()))?;
    let text = String::from_utf8_lossy(&output.stdout);
    for word in text.split_whitespace() {
        let clean = word.trim_matches(|c: char| !c.is_ascii_digit() && c != '.');
        let mut parts = clean.split('.');
        if let (Some(a), Some(b), Some(c)) = (parts.next(), parts.next(), parts.next())
            && let (Ok(a), Ok(b), Ok(c)) = (a.parse(), b.parse(), c.parse())
        {
            return Ok((a, b, c));
        }
    }
    Err(format!(
        "could not read the LLVM version of {}: {}",
        path.display(),
        text.lines().next().unwrap_or("")
    ))
}

/// Why linking failed: the toolchain is missing, or `clang` rejected the IR or
/// could not link it.
#[derive(Clone, Debug)]
pub enum LinkError {
    Toolchain(String),
    Link(String),
}

impl From<std::io::Error> for LinkError {
    fn from(e: std::io::Error) -> Self {
        Self::Link(e.to_string())
    }
}

/// An implemented native backend, including its supported ABI and object
/// pipeline. An additional backend needs its own match
/// arms for toolchain requirements and link/debug publication.
#[derive(Clone, Copy)]
pub(super) enum NativeTarget {
    DarwinArm64(Target),
    LinuxAmd64(Target),
}

impl NativeTarget {
    fn implemented(name: &str) -> Option<Self> {
        let t = Target::by_name(name)?;
        let p = t.platform;
        if p.layout != LAYOUT {
            return None;
        }
        match (p.abi, p.object, p.linker, p.debug, t.cpu_flag) {
            (
                Abi::AppleArm64,
                Object::MachO,
                Linker::Darwin,
                DebugFormat::Dsym,
                CpuFlag::Mcpu(_),
            ) => Some(Self::DarwinArm64(t)),
            (
                Abi::SystemVAMD64,
                Object::Elf,
                Linker::Gnu,
                DebugFormat::Dwarf,
                CpuFlag::March(_),
            ) => Some(Self::LinuxAmd64(t)),
            _ => None,
        }
    }

    /// Only executable builds can use the process entry, runtime and linker.
    pub(super) fn resolve(name: &str) -> Option<Self> {
        match Self::implemented(name)? {
            backend @ Self::DarwinArm64(t) if t.platform == HOST?.platform => Some(backend),
            backend @ Self::LinuxAmd64(_) => Some(backend),
            _ => None,
        }
    }

    /// PIC object builds need LLVM but no target sysroot or runtime.
    pub(super) fn object(name: &str) -> Option<Self> {
        match Self::implemented(name)? {
            backend @ Self::LinuxAmd64(_) => Some(backend),
            Self::DarwinArm64(_) => None,
        }
    }

    pub(super) fn profile(self) -> Target {
        match self {
            Self::DarwinArm64(t) | Self::LinuxAmd64(t) => t,
        }
    }

    fn configure(self, command: &mut Command) {
        let t = self.profile();
        command
            .arg(format!("--target={}", t.platform.triple))
            .arg(t.cpu_flag.clang_arg());
    }
}

/// Whether --emit=obj is available and what executable builds still lack.
/// The caller probes LLVM once for the entire target listing.
pub fn availability(name: &str, has_llvm: bool) -> (bool, Vec<String>) {
    match NativeTarget::implemented(name) {
        None => (false, vec!["code generation for this target".into()]),
        Some(NativeTarget::DarwinArm64(t)) => (false, darwin::missing_requirements(t, has_llvm)),
        Some(NativeTarget::LinuxAmd64(_)) => (has_llvm, linux::missing_requirements(has_llvm)),
    }
}

/// Per-compilation staging under the output directory. Fixed relative names
/// within it are reproducible, even when two builds run at the same time.
pub(super) struct Work(pub PathBuf);

impl Work {
    pub fn new(parent: &Path) -> Result<Self, LinkError> {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let parent = parent.canonicalize()?;
        loop {
            let n = NEXT.fetch_add(1, Ordering::Relaxed);
            let path = parent.join(format!(".ingot-llvm-{}-{n}", std::process::id()));
            let mut options = std::fs::DirBuilder::new();
            #[cfg(unix)]
            std::os::unix::fs::DirBuilderExt::mode(&mut options, 0o700);
            match options.create(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e.into()),
            }
        }
    }

    fn clang(
        &self,
        clang: &Path,
        ir: &[u8],
        fast: bool,
        target: NativeTarget,
    ) -> Result<Command, LinkError> {
        std::fs::write(self.0.join("module.ll"), ir)?;
        let mut cmd = Command::new(clang);
        cmd.current_dir(&self.0)
            .arg(if fast { "-O0" } else { "-O2" })
            .arg("-fPIC");
        target.configure(&mut cmd);
        Ok(cmd)
    }

    pub fn assembly(
        &self,
        clang: &Path,
        ir: &[u8],
        target: NativeTarget,
    ) -> Result<String, LinkError> {
        let mut cmd = self.clang(clang, ir, false, target)?;
        run(cmd.args(["-S", "module.ll", "-o", "module.s"]), "clang")?;
        Ok(std::fs::read_to_string(self.0.join("module.s"))?)
    }

    /// Both builds and optimization reports use this identical object pipeline.
    pub fn compile(
        &self,
        clang: &Path,
        ir: &[u8],
        fast: bool,
        target: NativeTarget,
        report: bool,
    ) -> Result<String, LinkError> {
        let mut cmd = self.clang(clang, ir, fast, target)?;
        if report {
            cmd.args([
                "-fstack-usage",
                "-fsave-optimization-record",
                "-foptimization-record-passes=^(inline|loop-vectorize)$",
            ]);
            // VectorizationFactor counts lanes. The vectorizer's post-pass
            // IR gives their element widths before backend legalization.
            for flag in [
                "-print-changed=quiet",
                "-filter-passes=loop-vectorize",
                "-print-inst-debug-locs",
            ] {
                cmd.args(["-mllvm", flag]);
            }
        }
        run(cmd.args(["-c", "module.ll", "-o", "module.o"]), "clang")
    }
}

impl Drop for Work {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn run(cmd: &mut Command, tool: &str) -> Result<String, LinkError> {
    let result = cmd
        .output()
        .map_err(|e| LinkError::Link(format!("could not run {tool}: {e}")))?;
    let stderr = String::from_utf8_lossy(&result.stderr);
    if result.status.success() && !stderr.contains("warning: ignoring invalid debug info") {
        return Ok(stderr.into_owned());
    }
    Err(LinkError::Link(format!(
        "{tool} failed with status {}: {}",
        result.status,
        stderr.lines().take(12).collect::<Vec<_>>().join("\n")
    )))
}

#[derive(Default)]
pub(super) struct LinkInputs<'a> {
    pub objects: &'a [PathBuf],
    pub libs: &'a [String],
    pub frameworks: &'a [String],
}

/// Link an existing IR file, e.g. against a separately compiled C object.
pub fn link(
    ir: &Path,
    output: &Path,
    fast: bool,
    target: &str,
    objects: &[PathBuf],
) -> Result<(), LinkError> {
    let target = NativeTarget::resolve(target).ok_or_else(|| {
        LinkError::Toolchain(format!("not implemented: building for {target} (T-steps)"))
    })?;
    let inputs = LinkInputs {
        objects,
        ..LinkInputs::default()
    };
    link_module(
        &std::fs::read(ir)?,
        output,
        fast,
        target,
        inputs,
        false,
        &mut Timings::default(),
    )
}

pub(super) fn emit_object(
    ir: &[u8],
    output: &Path,
    fast: bool,
    target: NativeTarget,
    timings: &mut Timings,
) -> Result<(), LinkError> {
    let parent = artifact_parent(output);
    timings.enter(Phase::Toolchain);
    let clang = find().map_err(LinkError::Toolchain)?;
    timings.enter(Phase::Other);
    std::fs::create_dir_all(parent)?;
    let work = Work::new(parent)?;
    timings.enter(Phase::Llvm);
    work.compile(&clang, ir, fast, target, false)?;
    timings.enter(Phase::Other);
    let lock = std::fs::File::open(parent)?;
    lock.lock()?;
    publish_ir(&work, output)?;
    std::fs::rename(work.0.join("module.o"), output)?;
    Ok(())
}

fn artifact_parent(output: &Path) -> &Path {
    output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."))
}

fn publish_ir(work: &Work, output: &Path) -> Result<(), LinkError> {
    if output.with_extension("ll") != output {
        std::fs::rename(work.0.join("module.ll"), output.with_extension("ll"))?;
    }
    Ok(())
}

pub(super) fn link_module(
    ir: &[u8],
    output: &Path,
    fast: bool,
    target: NativeTarget,
    inputs: LinkInputs<'_>,
    save_ir: bool,
    timings: &mut Timings,
) -> Result<(), LinkError> {
    use std::fs;
    let parent = artifact_parent(output);
    let name = output
        .file_name()
        .ok_or_else(|| LinkError::Link("missing executable name".into()))?;
    timings.enter(Phase::Toolchain);
    let clang = find().map_err(LinkError::Toolchain)?;
    // Check the cross toolchain before creating the output directory.
    enum LinkPlan {
        Darwin,
        Linux(linux::Toolchain),
    }
    let plan = match target {
        NativeTarget::DarwinArm64(_) => LinkPlan::Darwin,
        NativeTarget::LinuxAmd64(_) => LinkPlan::Linux(linux::prepare(&inputs)?),
    };
    timings.enter(Phase::Other);
    fs::create_dir_all(parent)?;
    let work = Work::new(parent)?;
    timings.enter(Phase::Llvm);
    work.compile(&clang, ir, fast, target, false)?;
    timings.enter(Phase::Other);
    fs::create_dir(work.0.join("bin"))?;
    let result = Path::new("bin").join(name);
    timings.enter(Phase::Link);
    let debug = match plan {
        LinkPlan::Darwin => darwin::link(&clang, &work, target, &result, inputs, timings)?,
        LinkPlan::Linux(tools) => {
            linux::link(tools, &clang, &work, target, &result, inputs)?;
            None
        }
    };

    timings.enter(Phase::Other);
    // Serialize only publication. Never link from another writer's .ll or
    // delete a pre-existing directory to replace the debug bundle.
    let lock = fs::File::open(parent)?;
    lock.lock()?;
    if let Some(bundle) = debug {
        publish(&work.0.join("bin").join(&bundle), &parent.join(&bundle))?;
    }
    if save_ir {
        publish_ir(&work, output)?;
    }
    fs::rename(work.0.join(result), output)?;
    Ok(())
}

fn publish(from: &Path, to: &Path) -> std::io::Result<()> {
    if from.is_dir() && to.symlink_metadata().is_ok_and(|m| m.is_dir()) {
        for entry in std::fs::read_dir(from)? {
            let entry = entry?;
            publish(&entry.path(), &to.join(entry.file_name()))?;
        }
        Ok(())
    } else {
        std::fs::rename(from, to)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lowering_and_linking_require_a_native_backend() {
        for t in ingot_sema::target::PROFILES {
            let backend = NativeTarget::implemented(t.name);
            assert_eq!(backend.is_some(), t.platform.abi != Abi::MicrosoftX64);
            assert_eq!(
                NativeTarget::object(t.name).is_some(),
                t.platform.abi == Abi::SystemVAMD64
            );
            if let Some(backend) = backend {
                let mut command = Command::new("clang");
                backend.configure(&mut command);
                let march = match t.cpu {
                    "m4" => "-mcpu=apple-m4",
                    "znver4" => "-march=znver4",
                    "baseline" => "-march=x86-64",
                    _ => unreachable!(),
                };
                let triple = format!("--target={}", t.platform.triple);
                assert!(command.get_args().eq([triple.as_str(), march]));
            }
            let executable = t.platform.abi == Abi::SystemVAMD64
                || (t.platform.abi == Abi::AppleArm64 && HOST == Some(t));
            assert_eq!(NativeTarget::resolve(t.name).is_some(), executable);
            if !executable {
                // Even the standalone IR linker must refuse these targets
                // before trying to read the file or launch an executable.
                assert!(matches!(
                    link(Path::new("missing.ll"), Path::new("unused"), false, t.name, &[]),
                    Err(LinkError::Toolchain(msg)) if msg.contains(t.name)
                ));
            }
        }
    }
}
