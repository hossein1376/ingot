//! One executable build session. Split the *current* IR with LLVM, keeping
//! application code and its dependencies together for inlining. The input to
//! each clang invocation is its cache key, including all DWARF and declarations.
//! No object or record is ever read from an earlier output directory.

use super::{LinkError, NativeTarget, Work, compile_command, run};
use crate::Codegen;
use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

const RETAIN_BYTES: usize = 64 << 20;

/// At most two disjoint sets of definitions. Select by the actual module
/// segments in mangle_key, never by a substring of a generic type or item
/// name. Keep modules without selected bodies in the complement. The colon
/// in the prefix cannot occur in the name of a foreign function.
pub(crate) fn partitions(cg: &Codegen<'_>) -> Vec<String> {
    let mut groups = [BTreeSet::new(), BTreeSet::new()];
    let sema = cg.program.sema;
    // The prepass can eliminate an inline definition with no remaining
    // uses. Require a non-inline body as a witness for each selected module.
    for body in cg.bodies.values().filter(|b| !b.sig.mods.inline) {
        let path = &sema.module(sema.def(body.cfg.key.owner).module).path;
        if let Some(suffix) = body.symbol.strip_prefix("_I3:std")
            && path
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._".contains(&b))
        {
            let segment = format!("{}:{path}", path.len());
            if suffix.starts_with(&segment) {
                groups[usize::from(!path.starts_with("std.sys."))].insert(segment);
            }
        }
    }
    groups
        .into_iter()
        .filter(|g| !g.is_empty())
        .map(|g| {
            let modules = g
                .into_iter()
                .collect::<Vec<_>>()
                .join("|")
                .replace('.', "[.]");
            format!("--rfunc=^_I3:std({modules})")
        })
        .collect()
}

#[derive(Default)]
pub struct Incremental {
    previous: Option<Snapshot>,
    pub compiled: usize,
    pub reused: usize,
}

struct Snapshot {
    config: Config,
    ir: Vec<u8>,
    groups: Vec<String>,
    units: Vec<Object>,
}

struct Object {
    bitcode: Vec<u8>,
    bytes: Vec<u8>,
}

#[derive(PartialEq, Eq)]
struct Config {
    target: &'static str,
    fast: bool,
    clang: Tool,
    extract: Tool,
}

#[derive(PartialEq, Eq)]
struct Tool {
    path: PathBuf,
    modified: std::time::SystemTime,
    #[cfg(unix)]
    identity: (u64, u64, i64, i64),
}

impl Tool {
    fn read(path: &Path) -> Result<Self, LinkError> {
        let path = path.canonicalize().map_err(|e| {
            LinkError::Toolchain(format!("--incremental requires {}: {e}", path.display()))
        })?;
        let meta = path.metadata()?;
        Ok(Self {
            path,
            modified: meta.modified()?,
            #[cfg(unix)]
            identity: {
                use std::os::unix::fs::MetadataExt;
                (meta.dev(), meta.ino(), meta.ctime(), meta.ctime_nsec())
            },
        })
    }
}

fn filename(i: usize) -> String {
    if i == 0 {
        "module.o".into()
    } else {
        format!("unit{i}.o")
    }
}

impl Incremental {
    pub(super) fn compile(
        &mut self,
        work: &Work,
        clang: &Path,
        ir: &[u8],
        fast: bool,
        target: NativeTarget,
        groups: &[String],
    ) -> Result<Vec<PathBuf>, LinkError> {
        self.compiled = 0;
        self.reused = 0;
        let extract = clang.with_file_name(if clang.ends_with("clang-22") {
            "llvm-extract-22"
        } else {
            "llvm-extract"
        });
        let config = || -> Result<Config, LinkError> {
            Ok(Config {
                target: target.profile().name,
                fast,
                clang: Tool::read(clang)?,
                extract: Tool::read(&extract)?,
            })
        };
        let current = config()?;
        let previous = self.previous.take().filter(|p| p.config == current);
        if previous.is_none() {
            let version = Command::new(&extract).arg("--version").output()?;
            let banner = String::from_utf8_lossy(&version.stdout);
            if !version.status.success()
                || !banner
                    .lines()
                    .next()
                    .is_some_and(|s| s.contains("LLVM version 22."))
            {
                return Err(LinkError::Toolchain(format!(
                    "--incremental requires LLVM 22 llvm-extract at {}",
                    extract.display()
                )));
            }
        }

        fs::write(work.0.join("module.ll"), ir)?;
        let extras = (1..=groups.len())
            .map(|i| work.0.join(filename(i)))
            .collect();
        if let Some(old) = &previous
            && old.groups == groups
            && old.ir == ir
        {
            for (i, object) in old.units.iter().enumerate() {
                fs::write(work.0.join(filename(i)), &object.bytes)?;
            }
            self.reused = old.units.len();
            self.previous = previous;
            return Ok(extras);
        }
        let compiler = || {
            let mut cmd = Command::new(clang);
            target.configure(&mut cmd);
            cmd.current_dir(&work.0)
                .args(["--no-default-config", "-fPIC", "-v", "-c"]);
            cmd
        };
        // Run the mandatory always-inliner before separating
        // functions, including calls from user code into std. Clang's -O0
        // IR pipeline keeps noinline and adds no optnone to an IR input.
        compile_command(
            clang,
            compiler().args(["-O0", "-emit-llvm", "module.ll", "-o", "module.bc"]),
        )?;
        let mut old = previous.map(|p| p.units).unwrap_or_default().into_iter();
        // Slot 0 is the complement, including all global definitions, entry
        // points and C exports. llvm-extract promotes shared internal symbols
        // to hidden linkage, retaining one definition and its address.
        let unit = |i: usize, previous: Option<Object>| -> Result<(Object, bool), LinkError> {
            let mut split = Command::new(&extract);
            split.current_dir(&work.0);
            if i == 0 {
                split.arg("--delete").args(groups);
            } else {
                split.arg(&groups[i - 1]);
            }
            let input = format!("unit{i}.bc");
            let output = filename(i);
            run(split.args(["module.bc", "-o", &input]), "llvm-extract")?;
            let bitcode = fs::read(work.0.join(&input))?;
            if let Some(old) = previous
                && old.bitcode == bitcode
            {
                fs::write(work.0.join(&output), &old.bytes)?;
                return Ok((old, true));
            }
            let level = if fast { "-O0" } else { "-O2" };
            compile_command(clang, compiler().args([level, &input, "-o", &output]))?;
            Ok((
                Object {
                    bitcode,
                    bytes: fs::read(work.0.join(output))?,
                },
                false,
            ))
        };
        // At most two helper threads and the caller. Join them all before
        // discarding the staging directory, including on an extraction error.
        let updates = std::thread::scope(|scope| -> Result<Vec<_>, LinkError> {
            let main = old.next();
            let mut jobs = Vec::new();
            for i in 1..=groups.len() {
                let prior = old.next();
                jobs.push(std::thread::Builder::new().spawn_scoped(scope, move || unit(i, prior))?);
            }
            let mut updates = vec![unit(0, main)?];
            for job in jobs {
                updates.push(job.join().expect("LLVM worker panicked")?);
            }
            Ok(updates)
        })?;
        if config()? != current {
            return Err(LinkError::Toolchain(
                "LLVM tools changed during build".into(),
            ));
        }
        self.reused = updates.iter().filter(|(_, hit)| *hit).count();
        self.compiled = updates.len() - self.reused;
        let bytes = ir.len()
            + groups.iter().map(String::len).sum::<usize>()
            + updates
                .iter()
                .map(|(o, _)| o.bitcode.len() + o.bytes.len())
                .sum::<usize>();
        if bytes <= RETAIN_BYTES {
            self.previous = Some(Snapshot {
                config: current,
                ir: ir.to_vec(),
                groups: groups.to_vec(),
                units: updates.into_iter().map(|(unit, _)| unit).collect(),
            });
        }
        Ok(extras)
    }
}
