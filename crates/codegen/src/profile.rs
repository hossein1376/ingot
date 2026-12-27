//! Execution profiles. All numbers are little endian. A build embeds its
//! immutable site table once. The runtime appends one u64 per site in ID
//! order, so a report needs neither the sources nor the corresponding binary.

use super::{
    Block, Body, BuildError, Cfg, Codegen, Const, FnGen, InstanceBody, InstanceKey, Operand,
    OutputKind, Subst, find_module_item, llvm_string,
};
use ingot_cfg::removal::CostKind;
use ingot_cfg::{BodyKey, CallTarget, LoopPoint, Rvalue, Stmt, StmtKind, Terminator};
use ingot_diag::source::Span;
use ingot_sema::defs::DefId;
use std::collections::BTreeMap;
use std::ops::Range;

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
    SpawnCooperative = 12,
    SpawnCpu = 13,
    SpawnFallback = 14,
    KernelShared = 15,
    KernelCaller = 16,
    KernelBusy = 17,
    KernelSubmission = 18,
    SortDirect = 19,
    ReduceDirect = 20,
}

impl Event {
    fn loop_point(point: LoopPoint) -> Self {
        match point {
            LoopPoint::Entry => Self::LoopEntry,
            LoopPoint::Iteration => Self::LoopIteration,
        }
    }

    fn check(cost: CostKind) -> Result<Self, BuildError> {
        Ok(match cost {
            CostKind::BoundsCheck => Self::Bounds,
            CostKind::OverflowCheck => Self::Overflow,
            CostKind::DivCheck => Self::Div,
            CostKind::ShiftCheck => Self::Shift,
            CostKind::ScatterCheck => Self::Scatter,
            _ => return Err(BuildError::Internal("unexpected check cost".into())),
        })
    }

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
            SpawnCooperative,
            SpawnCpu,
            SpawnFallback,
            KernelShared,
            KernelCaller,
            KernelBusy,
            KernelSubmission,
            SortDirect,
            ReduceDirect,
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
            Self::SpawnCooperative => "spawn_cooperative",
            Self::SpawnCpu => "spawn_cpu",
            Self::SpawnFallback => "spawn_fallback",
            Self::KernelShared => "kernel_shared",
            Self::KernelCaller => "kernel_caller",
            Self::KernelBusy => "kernel_busy",
            Self::KernelSubmission => "kernel_submission",
            Self::SortDirect => "sort_direct",
            Self::ReduceDirect => "reduce_direct",
        }
    }
}

#[derive(Default)]
pub(super) struct Encoder {
    sites: u32,
    /// One contiguous run of events per monomorphic kernel CFG block.
    /// Check identity includes its position, even for same-span checks.
    kernels: BTreeMap<(DefId, Block), Range<u32>>,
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

    /// Each lane reaching the block executes every event in it. Kernel
    /// bodies cannot allocate or trap. The remaining checks (e.g. shifts)
    /// still have the same sites as in a scalar dispatch.
    pub(super) fn profile_kernel_block(
        &mut self,
        cfg: &Cfg,
        block: Block,
        mask: Option<(u32, &str)>,
    ) -> Result<(), BuildError> {
        let ids = self.cg.kernel_sites(cfg, block)?;
        if ids.is_empty() {
            return Ok(());
        }
        let amount = if let Some((n, active)) = mask {
            let bits = self.fresh_tmp();
            self.emit(format!("{bits} = bitcast <{n} x i1> {active} to i{n}"));
            let wide = self.fresh_tmp();
            self.emit(format!("{wide} = zext i{n} {bits} to i64"));
            self.numeric_intrinsic("llvm.ctpop.i64", "i64", "i64", &[&wide])
        } else {
            "1".into()
        };
        for id in ids {
            self.emit(format!("call void @_I.profile.add(i64 {id}, i64 {amount})"));
        }
        Ok(())
    }

    pub(super) fn profile_loops(&mut self) -> Result<(), BuildError> {
        for &(block, point, span) in &self.body.cfg.loop_points {
            if block as usize == self.block_index {
                self.hit(Event::loop_point(point), span, "1")?;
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
                self.hit(Event::check(cost)?, check.span, "1")?;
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

    /// Instrument the branches the runtime actually took. A static pool
    /// decision is only an offer: both pools can use the caller instead.
    pub(super) fn profile_dispatch(
        &mut self,
        term: &Terminator,
        span: Span,
    ) -> Result<(), BuildError> {
        let cfg = &self.body.cfg;
        if !matches!(cfg.key.body, BodyKey::Item) {
            return Ok(());
        }
        let sema = self.cg.program.sema;
        let def = sema.def(cfg.key.owner);
        let module = sema.module(def.module).path.as_str();
        let caller = (module, def.name.as_str());
        // In each sequential fallback, count the loop around the supplied
        // callback once, not each ticket or the pool's barrier wait loop.
        if matches!(
            caller,
            ("std.sys.rt", "kernel_chunks") | ("std.sys.workers", "dispatch_chunks")
        ) {
            for &(block, point, loc) in &cfg.loop_points {
                if block as usize == self.block_index
                    && matches!(point, LoopPoint::Entry)
                    && cfg.blocks.iter().any(|b| {
                        matches!(
                            b.term,
                            Terminator::Call {
                                target: CallTarget::Value { .. },
                                ..
                            }
                        ) && b.term_span.start >= loc.start
                            && b.term_span.end <= loc.end
                    })
                {
                    let event = if module == "std.sys.rt" {
                        Event::KernelBusy
                    } else {
                        Event::KernelCaller
                    };
                    self.hit(event, loc, "1")?;
                }
            }
        }
        if caller == ("std.sys.rt", "offer_cpu")
            && let Terminator::Return { value, .. } = term
        {
            let Some(Operand::Const(Const::Bool(posted))) = value else {
                return Err(BuildError::Internal("unexpected offer_cpu return".into()));
            };
            let event = if *posted {
                Event::SpawnCpu
            } else {
                Event::SpawnFallback
            };
            return self.hit(event, span, "1");
        }
        let Terminator::Call {
            target: CallTarget::Fn { fn_ref, .. },
            ..
        } = term
        else {
            return Ok(());
        };
        let is = |module, name| find_module_item(sema, module, name) == Some(fn_ref.def);
        let event = match caller {
            ("std.sys.rt", "start" | "start_tasks") if is("std.sys.posix", "os_exit") => {
                // Process argv outlives run_entry's stack-local Env. Flush
                // only at the normal exit, after all dispatcher joins.
                self.emit("call void @_I.profile.dump(i32 %arg0, ptr %arg1)");
                return Ok(());
            }
            ("std.sys.rt", "task_spawn") if is("std.sys.rt", "spawn_inner") => {
                Event::SpawnCooperative
            }
            ("std.sys.workers", "dispatch_chunks") if is("std.sys.workers", "claim") => {
                Event::KernelShared
            }
            ("std.par", "pool_sort_by") if is("std.par", "intro_sort") => Event::SortDirect,
            ("std.sys.rt", "pool_map_reduce") if is("std.par", "map_reduce") => Event::ReduceDirect,
            _ if is("std.sys.rt", "kernel_chunks") => Event::KernelSubmission,
            _ => return Ok(()),
        };
        self.hit(event, span, "1")
    }

    /// Deterministic emission order gives the site ID within this build.
    pub(super) fn hit(&mut self, event: Event, span: Span, amount: &str) -> Result<(), BuildError> {
        let mut body = self.body;
        while let Some(parent) = self.cg.profile.parents.get(&body.symbol) {
            body = &self.cg.bodies[parent];
        }
        let id = self
            .cg
            .profile
            .site(self.cg.program.sources, body, event, span)?;
        self.emit(format!("call void @_I.profile.add(i64 {id}, i64 {amount})"));
        Ok(())
    }
}

impl Encoder {
    fn site(
        &mut self,
        sources: &super::Sources,
        body: &Body,
        event: Event,
        span: Span,
    ) -> Result<u32, BuildError> {
        let source = sources.get(body.cfg.file);
        let Encoder { sites, table, .. } = self;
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
        Ok(id)
    }
}

/// Thread slots never get recycled. A new native thread can reserve
/// a private row while the budget allows; row zero is shared forever.
/// Round each row to the larger native cache line, including row zero.
#[derive(Debug, PartialEq, Eq)]
struct CounterLayout {
    stride: usize,
    private: usize,
}

impl CounterLayout {
    fn new(sites: usize) -> Result<Self, BuildError> {
        let stride = sites.next_multiple_of(128 / 8);
        if stride == 0 || stride > MAX_BYTES / 8 {
            return Err(too_large());
        }
        let private = (MAX_BYTES / 8 / stride - 1).min(256);
        Ok(Self { stride, private })
    }
}

impl Codegen<'_> {
    // Use the original kernel, never the caller or synthetic par callback,
    // for all executors, inlined helper calls and full/masked SIMD variants.
    fn kernel_sites(&mut self, cfg: &Cfg, block: Block) -> Result<Range<u32>, BuildError> {
        let owner = cfg.key.owner;
        if let Some(ids) = self.profile.kernels.get(&(owner, block)) {
            return Ok(ids.clone());
        }
        let symbol = self.symbol_for_key(&InstanceKey {
            owner,
            body: InstanceBody::Item,
            subst: Subst::new(),
        });
        let body = self
            .bodies
            .get(&symbol)
            .ok_or_else(|| BuildError::Internal("missing kernel profile body".into()))?;
        let start = self.profile.sites;
        let sources = self.program.sources;
        if block == cfg.entry {
            self.profile.site(
                sources,
                body,
                Event::Function,
                body.decl_span(self.program.sema),
            )?;
        }
        for &(b, point, span) in &cfg.loop_points {
            if b == block {
                self.profile
                    .site(sources, body, Event::loop_point(point), span)?;
            }
        }
        for stmt in &cfg.block(block).stmts {
            if let StmtKind::Check(check) = &stmt.kind
                && let Some(cost) = check.kind.cost()
            {
                self.profile
                    .site(sources, body, Event::check(cost)?, check.span)?;
            }
        }
        let ids = start..self.profile.sites;
        self.profile.kernels.insert((owner, block), ids.clone());
        Ok(ids)
    }

    fn emit_counters(&mut self, layout: &CounterLayout) {
        let stride = layout.stride;
        let limit = layout.private;
        let exhausted = limit + 1;
        let words = stride * exhausted;
        self.globals.push(format!(
            "@_I.profile.counts = private global [{words} x i64] zeroinitializer, align 128
@_I.profile.next = private global i32 0, align 4
@_I.profile.local = internal thread_local global i32 0, align 4
@_I.profile.active = private global i8 0, align 1"
        ));
        // A failed strong CAS observes progress by another thread. Once
        // exhausted, remember that fact in TLS as well. Atomics throughout
        // keep the same counter semantics for private and shared rows.
        self.functions.push(format!(
            "define internal i32 @_I.profile.reserve() noinline nounwind #0 {{
entry:
  br label %retry
retry:
  %n = load atomic i32, ptr @_I.profile.next monotonic, align 4
  %full = icmp uge i32 %n, {limit}
  br i1 %full, label %done, label %claim
claim:
  %next = add i32 %n, 1
  %change = cmpxchg ptr @_I.profile.next, i32 %n, i32 %next monotonic monotonic, align 4
  %won = extractvalue {{ i32, i1 }} %change, 1
  br i1 %won, label %done, label %retry
done:
  %index = phi i32 [ {exhausted}, %retry ], [ %next, %claim ]
  store i32 %index, ptr @_I.profile.local, align 4
  ret i32 %index
}}

define internal void @_I.profile.add(i64 %id, i64 %n) alwaysinline nounwind #0 {{
entry:
  %active = load atomic i8, ptr @_I.profile.active monotonic, align 1
  %enabled = icmp ne i8 %active, 0
  br i1 %enabled, label %lookup, label %end
lookup:
  %index = load i32, ptr @_I.profile.local, align 4
  %new = icmp eq i32 %index, 0
  br i1 %new, label %reserve, label %record
reserve:
  %first = call i32 @_I.profile.reserve()
  br label %record
record:
  %bound = phi i32 [ %index, %lookup ], [ %first, %reserve ]
  %full = icmp eq i32 %bound, {exhausted}
  %row = select i1 %full, i32 0, i32 %bound
  %wide = zext i32 %row to i64
  %base = mul i64 %wide, {stride}
  %at = add i64 %base, %id
  %slot = getelementptr i64, ptr @_I.profile.counts, i64 %at
  %old = atomicrmw add ptr %slot, i64 %n monotonic, align 8
  br label %end
end:
  ret void
}}
"
        ));
    }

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
        let layout = CounterLayout::new(sites as usize)?;
        self.emit_counters(&layout);
        let stride = layout.stride;
        // The main scope has joined, and start_tasks has stopped the scheduler
        // and its services. Join idle kernel threads as well to exclude any
        // outstanding std helper calls. Its atexit hook checks for prior shutdown.
        let shutdown = "ingot_rt_kernel_shutdown";
        let join = if self.bodies.get(shutdown).is_some_and(|body| {
            Some(body.cfg.key.owner)
                == find_module_item(self.program.sema, "std.sys.workers", shutdown)
        }) {
            "  call void @ingot_rt_kernel_shutdown()\n"
        } else {
            ""
        };
        self.functions.push(format!(
            "define internal i32 @_I.profile.entry(ptr %env) nounwind #0 {{
entry:
  store atomic i8 1, ptr @_I.profile.active monotonic, align 1
  %result = call i32 @_I.entry(ptr %env)
  store atomic i8 0, ptr @_I.profile.active monotonic, align 1
  ret i32 %result
}}

define internal void @_I.profile.dump(i32 %argc, ptr %argv) nounwind #0 {{
entry:
{join}  %last = load atomic i32, ptr @_I.profile.next monotonic, align 4
  %private = zext i32 %last to i64
  %rows = add i64 %private, 1
  call void {writer}(i32 %argc, ptr %argv, ptr @_I.profile.metadata, i64 {size}, ptr @_I.profile.counts, i64 {sites}, i64 %rows, i64 {stride})
  ret void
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
    fn counter_rows_are_padded_and_include_the_shared_row_in_the_budget() {
        let cap = MAX_BYTES / 8;
        for (sites, stride, private) in [
            (1, 16, 256),
            (17, 32, 256),
            (cap / 8, cap / 8, 7),
            (cap / 2 + 1, cap / 2 + 16, 0),
            (cap, cap, 0),
        ] {
            let layout = CounterLayout::new(sites).unwrap();
            assert_eq!(layout, CounterLayout { stride, private });
            assert!(layout.stride * (layout.private + 1) <= cap);
        }
        assert!(CounterLayout::new(0).is_err());
        assert!(CounterLayout::new(cap + 1).is_err());
    }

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
