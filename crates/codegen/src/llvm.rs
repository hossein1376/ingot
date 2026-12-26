//! The pinned upstream LLVM 22: found by path, checked by major version, and used
//! as the driver for one IR text file.

use std::path::{Path, PathBuf};
use std::process::Command;

/// The candidate paths of the pinned `clang`, in order. Apple's `/usr/bin/clang`
/// reads a different textual IR and is never one of them.
pub fn candidates() -> Vec<PathBuf> {
    vec![
        PathBuf::from("/opt/homebrew/opt/llvm@22/bin/clang"),
        PathBuf::from("/usr/local/opt/llvm@22/bin/clang"),
    ]
}

/// Find the pinned clang. The message names what was found, so a user can install
/// the right toolchain.
pub fn find() -> Result<PathBuf, String> {
    for path in candidates() {
        if path.is_file() {
            let version = version_of(&path)?;
            if version.0 == 22 {
                return Ok(path);
            }
            return Err(format!(
                "the LLVM 22 toolchain is required, but {} is LLVM {}.{}.{}; install Homebrew's `llvm@22`",
                path.display(),
                version.0,
                version.1,
                version.2
            ));
        }
    }
    Err(
        "the LLVM 22 toolchain is required, but /opt/homebrew/opt/llvm@22/bin/clang and /usr/local/opt/llvm@22/bin/clang were not found; install Homebrew's `llvm@22`"
            .to_string(),
    )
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
        target: &str,
    ) -> Result<Command, LinkError> {
        std::fs::write(self.0.join("module.ll"), ir)?;
        let (triple, cpu) = target_flags(target)?;
        let mut cmd = Command::new(clang);
        cmd.current_dir(&self.0)
            .arg(if fast { "-O0" } else { "-O2" })
            .arg("-fPIC")
            .arg(format!("--target={triple}"))
            .arg(format!("-mcpu={cpu}"));
        Ok(cmd)
    }

    pub fn assembly(&self, clang: &Path, ir: &[u8], target: &str) -> Result<String, LinkError> {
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
        target: &str,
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
    let inputs = LinkInputs {
        objects,
        ..LinkInputs::default()
    };
    link_module(&std::fs::read(ir)?, output, fast, target, inputs, false)
}

pub(super) fn link_module(
    ir: &[u8],
    output: &Path,
    fast: bool,
    target: &str,
    inputs: LinkInputs<'_>,
    save_ir: bool,
) -> Result<(), LinkError> {
    use std::fs;
    let parent = output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let name = output
        .file_name()
        .ok_or_else(|| LinkError::Link("missing executable name".into()))?;
    let clang = find().map_err(LinkError::Toolchain)?;
    let work = Work::new(parent)?;
    work.compile(&clang, ir, fast, target, false)?;
    let (triple, cpu) = target_flags(target)?;
    fs::create_dir(work.0.join("bin"))?;
    let result = Path::new("bin").join(name);
    // A one-step clang link would record a random temporary object name
    // and its modification time in the Mach-O OSO debug map. Keep just
    // "module.o", timestamp zero, and run dsymutil where it can find it.
    let mut link = Command::new(&clang);
    link.current_dir(&work.0)
        .env("ZERO_AR_DATE", "1")
        .arg(format!("--target={triple}"))
        .arg(format!("-mcpu={cpu}"))
        .args(["-Xlinker", "-oso_prefix", "-Xlinker"])
        .arg(work.0.join(""))
        .arg("-o")
        .arg(&result)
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
    run(
        Command::new(clang.with_file_name("dsymutil"))
            .current_dir(&work.0)
            .args(["--num-threads", "1"])
            .arg(&result),
        "dsymutil",
    )?;

    // Serialize only publication. Never link from another writer's .ll or
    // delete a pre-existing directory to replace the debug bundle.
    let lock = fs::File::open(parent)?;
    lock.lock()?;
    let mut bundle = name.to_owned();
    bundle.push(".dSYM");
    publish(&work.0.join("bin").join(&bundle), &parent.join(&bundle))?;
    if save_ir && output.with_extension("ll") != output {
        fs::rename(work.0.join("module.ll"), output.with_extension("ll"))?;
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

/// The target's clang triple and CPU. B1 builds only the host target.
fn target_flags(target: &str) -> Result<(&'static str, &'static str), LinkError> {
    match target {
        "aarch64-macos-m4" => Ok(("arm64-apple-macosx14.0.0", "apple-m4")),
        other => Err(LinkError::Toolchain(format!(
            "not implemented: building for {other} (T-steps)"
        ))),
    }
}
