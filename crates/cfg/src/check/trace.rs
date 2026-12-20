//! Optional observations of the ordinary phase 9 reporting passes.
//! Only the driver tests request a replay. No tracing enters a normal build.
pub use super::origins::{Loan, LoanStep, Origin, OriginMap};
use super::{loans, moves, origins};
use crate::{Cfg, Local};
use ingot_diag::diagnostic::Diagnostic;
use ingot_diag::source::{Sources, Span};
use ingot_sema::{Declarations, defs::Sema};
use std::collections::{BTreeMap, BTreeSet};

pub type Site = (usize, usize);

#[derive(Debug, PartialEq)]
pub enum MovePath {
    Local(Local),
    Payload(Local, u32),
    Unsupported,
}

#[derive(Default)]
pub struct Trace {
    pub loans: Vec<Loan>,
    /// Explicit non-Init facts before each row in analysis A. Storage activity
    /// is separate. Unspecified children inherit the parent fact.
    pub moves: BTreeMap<Site, Vec<(MovePath, &'static str)>>,
    pub points: BTreeMap<Site, Point>,
    pub diagnostics: Vec<Diagnostic>,
}

pub struct Point {
    pub origins: OriginMap,
    pub use_live: BTreeSet<Local>,
    /// Loan id, exclusive at this point, witness use.
    pub live: Vec<(u32, bool, Span)>,
    pub accesses: Vec<Access>,
}

pub struct Access {
    pub kind: &'static str,
    pub local: Local,
    pub steps: Vec<LoanStep>,
    pub span: Span,
    pub activation: Option<u32>,
    /// Conflicts before repeated diagnostics at the same source span coalesce.
    pub conflicts: Vec<(u32, &'static str)>,
}

/// Replay A, B and C on one lowered body with its own declaration table.
pub fn observe(
    sema: &Sema,
    decls: &mut Declarations,
    sources: &Sources,
    cfg: &Cfg,
) -> Result<Trace, String> {
    let mut trace = Trace::default();
    trace.diagnostics = moves::check_cfg(sema, decls, sources, cfg, Some(&mut trace));
    let out = origins::check_cfg(sema, decls, sources, cfg);
    if out.origins.diverged || !out.not_implemented.is_empty() || !out.from_fixes.is_empty() {
        return Err(format!(
            "incomplete origins replay: {:?}",
            out.not_implemented
        ));
    }
    trace.diagnostics.extend(out.diagnostics);
    let result = loans::check_cfg(sema, decls, sources, cfg, &out.origins, Some(&mut trace));
    if !result.not_implemented.is_empty() {
        return Err(format!(
            "incomplete loan replay: {:?}",
            result.not_implemented
        ));
    }
    trace.loans = out.origins.loans;
    trace.diagnostics.extend(result.diagnostics);
    Ok(trace)
}
