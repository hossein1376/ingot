//! One monotonic clock per compiler request. A boundary closes the previous
//! interval and starts the next at the same instant, including across the
//! pipeline thread and repeated targets. Nothing is stored with the analysis.

use std::time::Instant;

#[derive(Clone, Copy)]
pub enum Phase {
    Load,
    Cache,
    Parse,
    Resolve,
    Declarations,
    Typecheck,
    StdTypecheck,
    Cfg,
    StdCfg,
    Ownership,
    Removal,
    StdRemoval,
    Specialization,
    Ir,
    Toolchain,
    Llvm,
    Link,
    Debug,
    Other,
}

const PHASES: &[(Phase, &str)] = &[
    (Phase::Load, "load"),
    (Phase::Cache, "cache"),
    (Phase::Parse, "parse"),
    (Phase::Resolve, "resolve"),
    (Phase::Declarations, "declarations"),
    (Phase::Typecheck, "typecheck"),
    (Phase::StdTypecheck, "std_typecheck"),
    (Phase::Cfg, "cfg"),
    (Phase::StdCfg, "std_cfg"),
    (Phase::Ownership, "ownership"),
    (Phase::Removal, "removal"),
    (Phase::StdRemoval, "std_removal"),
    (Phase::Specialization, "specialization"),
    (Phase::Ir, "ir"),
    (Phase::Toolchain, "toolchain"),
    (Phase::Llvm, "llvm"),
    (Phase::Link, "link"),
    (Phase::Debug, "debug"),
    (Phase::Other, "other"),
];

/// Counts for implicit std. A source owner is counted once even when it
/// contributes several nested graphs or concrete instances.
#[derive(Default)]
pub struct StdBodies {
    pub typed: usize,
    pub lowered: usize,
    pub removal: usize,
    pub needed: usize,
}

/// Nested LLVM intervals. Concurrent units each get a timer. Only the
/// last finisher's intervals contribute to the request's elapsed time.
#[derive(Clone, Copy, Default)]
pub struct Llvm {
    last: Option<Instant>,
    pub inline: u128,
    pub extract: u128,
    pub reuse: u128,
    pub compile: u128,
    pub assembly: u128,
}

impl Llvm {
    pub fn start(&self) -> Self {
        Self {
            last: self.last.map(|_| Instant::now()),
            ..Self::default()
        }
    }

    pub fn finish(&mut self) -> u128 {
        let Some(last) = self.last else { return 0 };
        let now = Instant::now();
        self.last = Some(now);
        now.duration_since(last).as_nanos()
    }

    pub fn include_last(&mut self, units: impl Iterator<Item = Self>) {
        if let Some(unit) = units.max_by_key(|unit| unit.last) {
            self.extract = unit.extract;
            self.reuse = unit.reuse;
            self.compile = unit.compile;
        }
    }
}

struct Clock {
    llvm: Llvm,
    std: StdBodies,
    last: Instant,
    phase: Phase,
    ns: [u128; PHASES.len()],
}

/// Disabled by default. The ordinary pipeline neither allocates nor reads
/// the clock at phase boundaries.
#[derive(Default)]
pub struct Timings(Option<Box<Clock>>);

impl Timings {
    pub fn new(enabled: bool) -> Self {
        Self(enabled.then(|| {
            Box::new(Clock {
                last: Instant::now(),
                phase: Phase::Other,
                ns: [0; PHASES.len()],
                std: StdBodies::default(),
                llvm: Llvm::default(),
            })
        }))
    }

    pub fn llvm_start(&self) -> Llvm {
        Llvm {
            last: self.0.as_ref().map(|_| Instant::now()),
            ..Llvm::default()
        }
    }

    pub fn llvm_finish(&mut self, llvm: Llvm) {
        if let Some(clock) = &mut self.0 {
            clock.llvm = llvm;
        }
    }

    pub fn llvm_rows(&self, total: u128) -> Vec<(&'static str, u128)> {
        let Some(clock) = &self.0 else {
            return Vec::new();
        };
        if total == 0 {
            return Vec::new();
        }
        let l = &clock.llvm;
        let other = total - (l.inline + l.extract + l.reuse + l.compile + l.assembly);
        vec![
            ("inline", l.inline),
            ("extract", l.extract),
            ("reuse", l.reuse),
            ("compile", l.compile),
            ("assembly", l.assembly),
            ("other", other),
        ]
    }

    pub fn std_bodies(&self) -> Option<&StdBodies> {
        self.0.as_ref().map(|c| &c.std).filter(|b| b.typed > 0)
    }

    pub fn std_bodies_mut(&mut self) -> Option<&mut StdBodies> {
        self.0.as_mut().map(|c| &mut c.std)
    }

    pub fn enter(&mut self, phase: Phase) {
        if let Some(clock) = &mut self.0 {
            let now = Instant::now();
            clock.ns[clock.phase as usize] += now.duration_since(clock.last).as_nanos();
            clock.last = now;
            clock.phase = phase;
        }
    }

    /// Include the open interval even if the phase failed partway through.
    pub fn rows(&self) -> Vec<(&'static str, u128)> {
        let Some(clock) = &self.0 else {
            return Vec::new();
        };
        let mut ns = clock.ns;
        ns[clock.phase as usize] += clock.last.elapsed().as_nanos();
        let mut rows = Vec::with_capacity(PHASES.len() + 1);
        for &(phase, name) in PHASES {
            rows.push((name, ns[phase as usize]));
        }
        rows.push(("total", ns.iter().sum()));
        rows
    }
}
