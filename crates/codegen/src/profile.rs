//! Execution profiles. All numbers are little endian. A build embeds its
//! immutable site table once. The runtime appends one u64 per site in ID
//! order, so a report needs neither the sources nor the corresponding binary.

use super::{BuildError, Codegen, FnGen, llvm_string};
use ingot_cfg::BodyKey;

const MAGIC: &[u8] = b"IGPROF";
pub const VERSION: u16 = 1;
const FUNCTION: u8 = 1;
pub const MAX_BYTES: usize = 64 << 20;

#[derive(Default)]
pub(super) struct Encoder {
    sites: u32,
    table: Vec<u8>,
}

fn too_large() -> BuildError {
    BuildError::NotImplemented("an execution profile larger than 64 MiB".into())
}

fn string(bytes: &mut Vec<u8>, value: &str) -> Result<(), BuildError> {
    let len = u32::try_from(value.len()).map_err(|_| too_large())?;
    bytes.extend(len.to_le_bytes());
    bytes.extend(value.as_bytes());
    Ok(())
}

impl FnGen<'_, '_> {
    /// One increment per source body, including calls later inlined. The
    /// deterministic emission order gives the site ID *within this build*.
    /// A waitable's body is its prepare function, not its forwarding wrapper.
    pub(super) fn profile_call(&mut self) -> Result<(), BuildError> {
        let cfg = &self.body.cfg;
        let program = &self.cg.program;
        if !program
            .checked_packages
            .contains(&self.cg.def_package(cfg.key.owner))
        {
            return Ok(());
        }
        let span = match cfg.key.body {
            BodyKey::Item => self.body.decl_span(program.sema),
            // The synthetic self parameter covers the entire closure expression.
            BodyKey::Closure(_) => cfg.local(cfg.params[0]).span,
            BodyKey::ParFor(_) => return Ok(()),
        };
        let source = program.sources.get(cfg.file);
        let Encoder { sites, table } = &mut self.cg.profile;
        let id = *sites;
        table.push(FUNCTION);
        string(table, &cfg.name)?;
        string(table, &self.body.symbol)?;
        string(table, &source.path)?;
        for offset in [span.start, span.end] {
            let pos = source.position(offset);
            table.extend(pos.line.to_le_bytes());
            table.extend(pos.col.to_le_bytes());
            table.extend(
                u32::try_from(offset)
                    .map_err(|_| too_large())?
                    .to_le_bytes(),
            );
        }
        if table.len() > MAX_BYTES {
            return Err(too_large());
        }
        *sites += 1;
        self.emit(format!(
            "%profile = atomicrmw add ptr getelementptr (i64, ptr @_I.profile.counts, i64 {id}), i64 1 monotonic, align 8"
        ));
        Ok(())
    }
}

impl Codegen<'_> {
    /// Both rt.start and rt.start_tasks call this entry once. No startup code
    /// or reporting machinery is linked into an ordinary build by this path.
    pub(super) fn emit_profile_entry(&mut self, fast: bool) -> Result<(), BuildError> {
        let writer = self.runtime_helper("profile_write")?;
        let Encoder { sites, mut table } = std::mem::take(&mut self.profile);
        let mut header = MAGIC.to_vec();
        header.extend(VERSION.to_le_bytes());
        string(&mut header, self.program.target)?;
        header.push(u8::from(fast));
        header.extend(sites.to_le_bytes());
        header.append(&mut table);
        let size = header.len();
        if size + sites as usize * 8 > MAX_BYTES {
            return Err(too_large());
        }
        self.globals.push(format!(
            "@_I.profile.metadata = private constant [{size} x i8] c{}, align 1",
            llvm_string(&header)
        ));
        self.globals.push(format!(
            "@_I.profile.counts = private global [{sites} x i64] zeroinitializer, align 8"
        ));
        self.functions.push(format!(
            "define internal i32 @_I.profile.entry(ptr %env) nounwind #0 {{\n\
             entry:\n  %result = call i32 @_I.entry(ptr %env)\n  call void {writer}(ptr %env, ptr @_I.profile.metadata, i64 {size}, ptr @_I.profile.counts, i64 {sites})\n  ret i32 %result\n}}\n"
        ));
        Ok(())
    }
}

pub struct Profile<'a> {
    pub target: &'a str,
    pub pipeline: &'static str,
    pub sites: Vec<Site<'a>>,
}

pub struct Site<'a> {
    pub id: u32,
    pub name: &'a str,
    pub symbol: &'a str,
    pub file: &'a str,
    pub start: Point,
    pub end: Point,
    pub count: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Point {
    pub line: u32,
    pub col: u32,
    pub offset: u32,
}

struct Reader<'a>(&'a [u8]);
type Parsed<T> = Result<T, &'static str>;

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Parsed<&'a [u8]> {
        let (data, rest) = self.0.split_at_checked(n).ok_or("truncated profile")?;
        self.0 = rest;
        Ok(data)
    }

    fn array<const N: usize>(&mut self) -> Parsed<[u8; N]> {
        Ok(self.take(N)?.try_into().unwrap())
    }

    fn number(&mut self) -> Parsed<u32> {
        Ok(u32::from_le_bytes(self.array()?))
    }

    fn text(&mut self) -> Parsed<&'a str> {
        let n = self.number()? as usize;
        let s = std::str::from_utf8(self.take(n)?).map_err(|_| "invalid UTF-8 in profile")?;
        if s.is_empty() || s.contains('\0') {
            return Err("invalid profile string");
        }
        Ok(s)
    }

    fn point(&mut self) -> Parsed<Point> {
        let line = self.number()?;
        let col = self.number()?;
        let offset = self.number()?;
        if line == 0 || col == 0 || u64::from(line) + u64::from(col) > u64::from(offset) + 2 {
            return Err("invalid profile position");
        }
        Ok(Point { line, col, offset })
    }
}

/// Validate the whole stream, including its exact size, before exposing any
/// rows to the reporter. Strings borrow the bounded input buffer.
pub fn decode(data: &[u8]) -> Parsed<Profile<'_>> {
    if data.len() > MAX_BYTES {
        return Err("profile larger than 64 MiB");
    }
    let mut input = Reader(data);
    if input.take(MAGIC.len())? != MAGIC {
        return Err("invalid profile magic");
    }
    if u16::from_le_bytes(input.array()?) != VERSION {
        return Err("unsupported profile version");
    }
    let target = input.text()?;
    let pipeline = match input.array()? {
        [0] => "opt",
        [1] => "fast",
        _ => return Err("invalid profile pipeline"),
    };
    let n = input.number()?;
    // Minimum record = tag, three nonempty strings, two positions, counter.
    if n == 0 || n as usize > input.0.len() / (1 + 3 * 5 + 2 * 12 + 8) {
        return Err("invalid profile site count");
    }
    let mut sites = Vec::with_capacity(n as usize);
    for id in 0..n {
        if input.array()? != [FUNCTION] {
            return Err("unknown profile event");
        }
        let name = input.text()?;
        let symbol = input.text()?;
        let file = input.text()?;
        let start = input.point()?;
        let end = input.point()?;
        if end.offset < start.offset || (end.line, end.col) < (start.line, start.col) {
            return Err("invalid profile span");
        }
        sites.push(Site {
            id,
            name,
            symbol,
            file,
            start,
            end,
            count: 0,
        });
    }
    for site in &mut sites {
        site.count = u64::from_le_bytes(input.array()?);
    }
    if !input.0.is_empty() {
        return Err("trailing bytes after profile");
    }
    Ok(Profile {
        target,
        pipeline,
        sites,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profiles_are_bounded_and_checked_before_reporting() {
        let mut file = MAGIC.to_vec();
        file.extend(VERSION.to_le_bytes());
        string(&mut file, "target").unwrap();
        file.push(0);
        let count = file.len();
        file.extend(1_u32.to_le_bytes());
        file.push(FUNCTION);
        string(&mut file, "name").unwrap();
        string(&mut file, "symbol").unwrap();
        string(&mut file, "file").unwrap();
        let span = file.len();
        for n in [1_u32, 1, 0, 1, 5, 4] {
            file.extend(n.to_le_bytes());
        }
        file.extend(u64::MAX.to_le_bytes());
        assert_eq!(decode(&file).unwrap().sites[0].count, u64::MAX);
        for end in 0..file.len() {
            assert!(decode(&file[..end]).is_err(), "cut at {end}");
        }
        for index in [
            0,
            MAGIC.len(),
            MAGIC.len() + 2,
            count - 1,
            count + 3,
            count + 4,
            count + 8,
            count + 9,
        ] {
            let mut bad = file.clone();
            bad[index] = 255;
            assert!(decode(&bad).is_err(), "bad byte at {index}");
        }
        file[span] = 0;
        assert!(decode(&file).is_err());
        file[span] = 1;
        file.push(0);
        assert!(decode(&file).is_err());
    }
}
