//! Phase 9, the ownership checker (checker.md).
//!
//! Analysis A (moves and linear values, E1001–E1006) is [`moves`]. Analysis B
//! (origin sets, E1202–E1205) is [`origins`]. Analysis C (loans, E1101–E1105 and
//! E1403) is [`loans`]. [`tasks`] is E1401, E1402 and E1407. Phase 9 never changes
//! the CFG; phase 10 ([`crate::removal`]) is what deletes check statements.

mod loans;
mod moves;
mod origins;
mod tasks;

pub use loans::live_in_locals;
pub use origins::FromFix;

use crate::model::{Block, Cfgs, SelectOp, Terminator};
use ingot_diag::diagnostic::Diagnostic;
use ingot_diag::source::{Sources, Span};
use ingot_sema::defs::Sema;
use ingot_sema::sigs::Declarations;

/// Forward analyses visit edges in terminator order. Only select has a
/// distinct transfer for each arm. Give each edge its own state, moving
/// the original down the last edge (no copy for a single successor).
fn outgoing<T: Clone>(
    term: &Terminator,
    state: T,
) -> impl Iterator<Item = (Block, Option<&SelectOp>, T)> {
    let targets = crate::validate::successors(term);
    let states = std::iter::repeat_n(state, targets.len());
    targets
        .into_iter()
        .zip(states)
        .enumerate()
        .map(move |(i, (target, state))| {
            let arm = match term {
                Terminator::Select { ops } => Some(&ops[i]),
                _ => None,
            };
            (target, arm, state)
        })
}

/// Diagnostics from analyses A, B and C, plus `from` clauses for phase 6's E1201.
pub struct OwnershipReport {
    pub diagnostics: Vec<Diagnostic>,
    pub not_implemented: Vec<String>,
    pub from_fixes: Vec<FromFix>,
}

/// Run analyses A, B and C on every CFG phase 8 produced for the checked package.
///
/// `cfgs` is that package only (std is not checked unless it is the package under
/// analysis). Constant-evaluation CFGs are a separate set and are not passed here.
pub fn check_ownership(
    sema: &Sema,
    decls: &mut Declarations,
    sources: &Sources,
    cfgs: &Cfgs,
) -> OwnershipReport {
    check_ownership_after(sema, decls, sources, cfgs, 0)
}

/// As above, with a previously checked prefix of packages in semantic
/// dependency order. The caller must establish unchanged ownership inputs
/// and an empty report for that prefix. Task checks still see all graphs.
pub fn check_ownership_after(
    sema: &Sema,
    decls: &mut Declarations,
    sources: &Sources,
    cfgs: &Cfgs,
    clean_prefix: usize,
) -> OwnershipReport {
    let mut diagnostics = Vec::new();
    let mut not_implemented = Vec::new();
    let mut from_fixes = Vec::new();
    for (_, cfg) in cfgs.iter() {
        if clean_prefix != 0
            && (sema.module(sema.def(cfg.key.owner).module).package.0 as usize) < clean_prefix
        {
            continue;
        }
        diagnostics.extend(moves::check_cfg(
            sema,
            decls,
            sources,
            cfg,
            #[cfg(feature = "ownership-trace")]
            None,
        ));
        let out = origins::check_cfg(sema, decls, sources, cfg);
        diagnostics.extend(out.diagnostics);
        not_implemented.extend(out.not_implemented);
        from_fixes.extend(out.from_fixes);
        if !out.origins.diverged {
            let loans = loans::check_cfg(
                sema,
                decls,
                sources,
                cfg,
                &out.origins,
                #[cfg(feature = "ownership-trace")]
                None,
            );
            diagnostics.extend(loans.diagnostics);
            not_implemented.extend(loans.not_implemented);
        }
    }
    diagnostics.extend(tasks::check(sema, decls, sources, cfgs));
    not_implemented.sort();
    not_implemented.dedup();
    OwnershipReport {
        diagnostics,
        not_implemented,
        from_fixes,
    }
}

/// Attach a phase-9 `from` clause to the phase-6 E1201 that names the same return type.
pub fn attach_from_fixes(diagnostics: &mut [Diagnostic], fixes: &[FromFix]) {
    for fix in fixes {
        let Some(diag) = diagnostics.iter_mut().find(|d| {
            d.code == "E1201" && d.file == fix.file && d.span == fix.span && d.fixes.is_empty()
        }) else {
            continue;
        };
        diag.fix(
            "add the `from` clause",
            ingot_diag::diagnostic::Edit {
                file: fix.file.clone(),
                span: Span::empty(fix.insert_at),
                text: fix.text.clone(),
            },
        );
    }
}

#[cfg(feature = "ownership-trace")]
pub mod trace;
