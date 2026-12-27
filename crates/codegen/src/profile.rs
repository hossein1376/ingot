//! Execution profiles. All numbers are little endian. A build embeds its
//! immutable site table once. The runtime appends one u64 per site in ID
//! order, so a report needs neither the sources nor the corresponding binary.

use super::{BuildError, Codegen, FnGen, OutputKind, find_module_item, llvm_string};
use ingot_cfg::removal::CostKind;
use ingot_cfg::{BodyKey, CallTarget, LoopPoint, Rvalue, Stmt, StmtKind, Terminator};
use ingot_diag::source::Span;
use ingot_sema::defs::DefId;
use std::collections::BTreeMap;

const MAGIC: &[u8] = b"IGPROF";
pub const VERSION: u16 = 1;
pub const MAX_BYTES: usize = 64 << 20;

// Tags are stable within the file format. New counters have exactly the
// same record layout and readers reject tags they do not understand.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Event {
    Function = 1,
    LoopEntry = 2,
    LoopIteration = 3,
    Bounds = 4,
    Overflow = 5,
    Div = 6,
    Shift = 7,
    Scatter = 8,
    Alloc = 9,
    HeapRequest = 10,
    HeapBytes = 11,
}

impl Event {
    fn decode(tag: u8) -> Parsed<Self> {
        use Event::*;
        [
            Function,
            LoopEntry,
            LoopIteration,
            Bounds,
            Overflow,
            Div,
            Shift,
            Scatter,
            Alloc,
            HeapRequest,
            HeapBytes,
        ]
        .into_iter()
        .find(|event| *event as u8 == tag)
        .ok_or("unknown profile event")
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Function => "function",
            Self::LoopEntry => "loop_entry",
            Self::LoopIteration => "loop_iteration",
            Self::Bounds => CostKind::BoundsCheck.name(),
            Self::Overflow => CostKind::OverflowCheck.name(),
            Self::Div => CostKind::DivCheck.name(),
            Self::Shift => CostKind::ShiftCheck.name(),
            Self::Scatter => CostKind::ScatterCheck.name(),
            Self::Alloc => CostKind::Alloc.name(),
            Self::HeapRequest => "heap_request",
            Self::HeapBytes => "heap_bytes",
        }
    }
}

#[derive(Default)]
pub(super) struct Encoder {
    sites: u32,
    table: Vec<u8>,
    /// A per-item CFG is part of the containing source function, even
    /// when a child is emitted before its caller or runs on a worker.
    pub(super) parents: BTreeMap<String, String>,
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
    pub(super) fn profiling(&self) -> bool {
        if !matches!(self.cg.output, OutputKind::Profiled { .. }) {
            return false;
        }
        let sema = self.cg.program.sema;
        let module = sema.module(sema.def(self.body.cfg.key.owner).module);
        !module.path.starts_with("std.sys.")
    }

    /// One increment per source body, including calls later inlined. A
    /// waitable's body is its prepare function, not its forwarding wrapper.
    pub(super) fn profile_call(&mut self) -> Result<(), BuildError> {
        let cfg = &self.body.cfg;
        let span = match cfg.key.body {
            BodyKey::Item => self.body.decl_span(self.cg.program.sema),
            // The synthetic self parameter covers the entire closure expression.
            BodyKey::Closure(_) => cfg.local(cfg.params[0]).span,
            BodyKey::ParFor(_) => return Ok(()),
        };
        self.hit(Event::Function, span, "1")
    }

    pub(super) fn profile_loops(&mut self) -> Result<(), BuildError> {
        for &(block, point, span) in &self.body.cfg.loop_points {
            if block as usize == self.block_index {
                let event = match point {
                    LoopPoint::Entry => Event::LoopEntry,
                    LoopPoint::Iteration => Event::LoopIteration,
                };
                self.hit(event, span, "1")?;
            }
        }
        Ok(())
    }

    pub(super) fn profile_statement(&mut self, stmt: &Stmt) -> Result<(), BuildError> {
        match &stmt.kind {
            StmtKind::Check(check) => {
                let Some(cost) = check.kind.cost() else {
                    return Ok(());
                };
                let event = match cost {
                    CostKind::BoundsCheck => Event::Bounds,
                    CostKind::OverflowCheck => Event::Overflow,
                    CostKind::DivCheck => Event::Div,
                    CostKind::ShiftCheck => Event::Shift,
                    CostKind::ScatterCheck => Event::Scatter,
                    _ => return Err(BuildError::Internal("unexpected check cost".into())),
                };
                self.hit(event, check.span, "1")?;
            }
            StmtKind::Assign {
                value: Rvalue::Builtin { name, args, .. },
                ..
            } => {
                let p = &mut self.cg.program;
                let fields =
                    ingot_cfg::instances::format_operands(p.decls, &self.body.cfg, name, args)
                        .collect::<Vec<_>>();
                for (ty, spec) in fields {
                    let p = &mut self.cg.program;
                    let ty = p.decls.instantiate(ty, &self.body.subst);
                    if ingot_cfg::instances::may_need_scratch(p.sema, p.decls, ty, spec) {
                        self.hit(Event::Alloc, stmt.span, "1")?;
                    }
                }
            }
            _ => {}
        }
        Ok(())
    }

    pub(super) fn profile_alloc(
        &mut self,
        term: &Terminator,
        span: Span,
    ) -> Result<(), BuildError> {
        if let Terminator::Call {
            target: CallTarget::Fn { fn_ref, .. },
            ..
        } = term
            && ingot_cfg::cost::is_alloc_call(
                self.cg.program.decls,
                self.cg.program.sema,
                fn_ref.def,
            )
        {
            self.hit(Event::Alloc, span, "1")?;
        }
        Ok(())
    }

    /// Count only the two validated, nonzero branches inside Heap.alloc.
    /// Reuse their final ABI operand, never a re-evaluation of the size.
    pub(super) fn profile_heap(
        &mut self,
        callee: DefId,
        values: &[String],
    ) -> Result<(), BuildError> {
        let sema = self.cg.program.sema;
        let caller = sema.def(self.body.cfg.key.owner);
        if caller.name == "alloc"
            && sema.module(caller.module).path == "std.mem"
            && ["os_malloc", "os_memalign"]
                .iter()
                .any(|name| find_module_item(sema, "std.sys.posix", name) == Some(callee))
        {
            let span = self.body.cfg.blocks[self.block_index].term_span;
            let size = values
                .last()
                .ok_or_else(|| BuildError::Internal("missing heap size".into()))?;
            self.hit(Event::HeapRequest, span, "1")?;
            self.hit(Event::HeapBytes, span, size)?;
        }
        Ok(())
    }

    /// Deterministic emission order gives the site ID within this build.
    fn hit(&mut self, event: Event, span: Span, amount: &str) -> Result<(), BuildError> {
        let mut body = self.body;
        while let Some(parent) = self.cg.profile.parents.get(&body.symbol) {
            body = &self.cg.bodies[parent];
        }
        let source = self.cg.program.sources.get(body.cfg.file);
        let Encoder { sites, table, .. } = &mut self.cg.profile;
        let id = *sites;
        table.push(event as u8);
        string(table, &body.cfg.name)?;
        string(table, &body.symbol)?;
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
        self.emit(format!("call void @_I.profile.add(i64 {id}, i64 {amount})"));
        Ok(())
    }
}

impl Codegen<'_> {
    /// Both rt.start and rt.start_tasks call this entry once. No startup code
    /// or reporting machinery is linked into an ordinary build by this path.
    pub(super) fn emit_profile_entry(&mut self, fast: bool) -> Result<(), BuildError> {
        let writer = self.runtime_helper("profile_write")?;
        let Encoder {
            sites, mut table, ..
        } = std::mem::take(&mut self.profile);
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
        // Constructors for the process environment run before _I.entry.
        // Disable counting again before the snapshot or dispatcher teardown.
        self.globals
            .push("@_I.profile.active = private global i8 0, align 1".into());
        self.functions.push(
            "define internal void @_I.profile.add(i64 %id, i64 %n) alwaysinline nounwind #0 {
entry:
  %active = load atomic i8, ptr @_I.profile.active monotonic, align 1
  %enabled = icmp ne i8 %active, 0
  br i1 %enabled, label %record, label %end
record:
  %slot = getelementptr i64, ptr @_I.profile.counts, i64 %id
  %old = atomicrmw add ptr %slot, i64 %n monotonic, align 8
  br label %end
end:
  ret void
}
"
            .into(),
        );
        self.functions.push(format!(
            "define internal i32 @_I.profile.entry(ptr %env) nounwind #0 {{
entry:
  store atomic i8 1, ptr @_I.profile.active monotonic, align 1
  %result = call i32 @_I.entry(ptr %env)
  store atomic i8 0, ptr @_I.profile.active monotonic, align 1
  call void {writer}(ptr %env, ptr @_I.profile.metadata, i64 {size}, ptr @_I.profile.counts, i64 {sites})
  ret i32 %result
}}
"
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
    pub event: Event,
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
        let event = Event::decode(input.array::<1>()?[0])?;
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
            event,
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
        file.push(Event::Function as u8);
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
