//! Implicit library bodies shared by phase 11a and native instance collection.
//! Each owner is lowered once, before substitution. Its closures and parallel
//! loops travel with it, so a second instance only looks up a graph.

use crate::{Cfg, CfgKey, lower_for_eval, removal};
use ingot_diag::diagnostic::Diagnostic;
use ingot_diag::source::Sources;
use ingot_diag::timings::{Phase, Timings};
use ingot_sema::hir::Package;
use ingot_sema::typed::Bodies;
use ingot_sema::{Declarations, DefId, Sema};
use std::collections::BTreeMap;

#[derive(Default)]
pub struct LibraryCfgs {
    pending: Bodies,
    ready: BTreeMap<CfgKey, Cfg>,
    pub diagnostics: Vec<Diagnostic>,
    pub not_implemented: Vec<String>,
}

impl LibraryCfgs {
    pub fn new(pending: Bodies) -> Self {
        Self {
            pending,
            ..Self::default()
        }
    }

    pub fn get(&self, key: CfgKey) -> Option<&Cfg> {
        self.ready.get(&key)
    }

    /// For an unverified library even a never-called body can have a
    /// diagnostic (e.g. a constant operation that would trap).
    pub fn lower_all(
        &mut self,
        sources: &Sources,
        sema: &Sema,
        packages: &[Package],
        decls: &mut Declarations,
        timings: &mut Timings,
    ) {
        while let Some(&owner) = self.pending.bodies.keys().next() {
            self.require(owner, sources, sema, packages, decls, timings);
        }
    }

    /// Called during specialization, including the late search for
    /// dependencies of generated helpers and the runtime.
    pub fn require(
        &mut self,
        owner: DefId,
        sources: &Sources,
        sema: &Sema,
        packages: &[Package],
        decls: &mut Declarations,
        timings: &mut Timings,
    ) {
        let Some(body) = self.pending.bodies.remove(&owner) else {
            return;
        };
        if body.failed {
            return;
        }
        timings.enter(Phase::StdCfg);
        match lower_for_eval(sources, sema, packages, decls, &body) {
            Ok(graphs) => {
                if let Some(counts) = timings.std_bodies_mut() {
                    counts.lowered += 1;
                }
                timings.enter(Phase::StdRemoval);
                let result = removal::remove_checks(decls, sources, &graphs);
                if let Some(counts) = timings.std_bodies_mut() {
                    counts.removal += 1;
                }
                self.ready
                    .extend(result.cfgs.into_vec().into_iter().map(|cfg| (cfg.key, cfg)));
                self.diagnostics.extend(result.diagnostics);
                self.not_implemented.extend(result.not_implemented);
            }
            Err(what) => self.not_implemented.push(format!("lowering: {what}")),
        }
        timings.enter(Phase::Specialization);
    }
}
