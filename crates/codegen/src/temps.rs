//! Block-local scalar temporaries. Keep the SSA value produced by a single
//! assignment only when every use reads that value later in the same CFG
//! block. No expression is deferred or re-evaluated. Guards introduced by
//! emission branch away to a trap or continue with the same definition.

use ingot_cfg::model::*;

pub(super) enum Temp {
    Unseen,
    Slot,
    Defined(usize),
    Value(String),
}

struct Scan {
    locals: Vec<Temp>,
    block: usize,
}

pub(super) fn plan(cfg: &Cfg) -> Vec<Temp> {
    let mut scan = Scan {
        locals: cfg
            .locals
            .iter()
            .map(|local| {
                if local.kind == LocalKind::Temp && local.name.is_none() && local.source.is_none() {
                    Temp::Unseen
                } else {
                    Temp::Slot
                }
            })
            .collect(),
        block: 0,
    };
    for &id in &cfg.params {
        scan.locals[id as usize] = Temp::Slot;
    }
    for (&id, original) in &cfg.builtin_slots {
        scan.locals[id as usize] = Temp::Slot;
        scan.slot(original);
    }
    for (b, block) in cfg.blocks.iter().enumerate() {
        scan.block = b;
        for stmt in &block.stmts {
            match &stmt.kind {
                StmtKind::Assign { place, value } => {
                    scan.rhs(value);
                    if let Some(id) = place.root()
                        && place.proj.is_empty()
                        && !matches!(value, Rvalue::Use(Operand::Const(Const::Uninit { .. })))
                        && matches!(scan.locals[id as usize], Temp::Unseen)
                    {
                        scan.locals[id as usize] = Temp::Defined(b);
                    } else {
                        scan.slot(place);
                    }
                }
                StmtKind::Check(c) => {
                    for p in c.place.iter().chain(&c.places) {
                        scan.slot(p);
                    }
                    for op in c.lo.iter().chain(&c.hi).chain(&c.operands) {
                        scan.read(op);
                    }
                }
                StmtKind::Cancel(l) | StmtKind::Abandon(l) => scan.locals[*l as usize] = Temp::Slot,
                StmtKind::Variant { place, .. } | StmtKind::IterConsumed(place) => scan.slot(place),
                StmtKind::Use(op) => scan.read(op),
                StmtKind::StorageStart(_) | StmtKind::StorageEnd(_) | StmtKind::EnterUnsafe => {}
            }
        }
        scan.term(&block.term);
    }
    scan.locals
}

impl Scan {
    fn slot(&mut self, place: &Place) {
        if let Some(id) = place.root() {
            self.locals[id as usize] = Temp::Slot;
        }
        // Projected destinations also read their index operands.
        for projection in &place.proj {
            if let Projection::Index(index) = projection {
                self.read(index);
            }
        }
    }

    fn keep(&mut self, operand: &Operand) {
        if let Operand::Place(place, _) = operand {
            self.slot(place);
        }
    }

    fn read(&mut self, operand: &Operand) {
        if let Operand::Place(place, _) = operand {
            if place.proj.is_empty()
                && let Some(id) = place.root()
                && matches!(self.locals[id as usize], Temp::Defined(b) if b == self.block)
            {
                return;
            }
            self.slot(place);
        }
    }

    fn rhs(&mut self, value: &Rvalue) {
        match value {
            Rvalue::Use(op)
            | Rvalue::Unary { operand: op, .. }
            | Rvalue::Cast { operand: op, .. }
            | Rvalue::DynCast { operand: op, .. } => self.read(op),
            Rvalue::Binary { lhs, rhs, .. } => {
                self.read(lhs);
                self.read(rhs);
            }
            Rvalue::Borrow { place, .. }
            | Rvalue::Reborrow { place, .. }
            | Rvalue::Discriminant(place)
            | Rvalue::SliceLen(place)
            | Rvalue::SlicePtr(place) => self.slot(place),
            Rvalue::Slice { base, lo, hi, .. } => {
                self.slot(base);
                self.read(lo);
                self.read(hi);
            }
            Rvalue::SliceElem { base, index } => {
                self.slot(base);
                self.read(index);
            }
            Rvalue::Aggregate { fields, .. } => {
                for field in fields {
                    self.read(field);
                }
            }
            Rvalue::Builtin { args, .. } => {
                // Builtins including @format can implicitly take addresses.
                for arg in args {
                    match arg {
                        BuiltinArg::Value(op) => self.keep(op),
                        BuiltinArg::Place(p) => self.slot(p),
                    }
                }
            }
        }
    }

    fn term(&mut self, term: &Terminator) {
        match term {
            Terminator::Branch { cond: op, .. } | Terminator::Switch { value: op, .. } => {
                self.read(op)
            }
            Terminator::Return {
                value, is_error, ..
            } => {
                if let Some(op) = value {
                    // The test harness prints unhandled errors by address.
                    if *is_error {
                        self.keep(op);
                    } else {
                        self.read(op);
                    }
                }
            }
            Terminator::Trap { operands, .. } => {
                for op in operands {
                    self.read(op);
                }
            }
            Terminator::Call {
                target, args, dest, ..
            }
            | Terminator::Spawn {
                target, args, dest, ..
            } => {
                if let CallTarget::Value { callee, .. } = target {
                    self.keep(callee);
                }
                for arg in args {
                    self.keep(arg);
                }
                if let Some(p) = dest {
                    self.slot(p);
                }
                if let Terminator::Spawn { scope, .. } = term {
                    self.keep(scope);
                }
            }
            Terminator::ScopeWait { scope, .. } => self.locals[*scope as usize] = Temp::Slot,
            Terminator::Select { ops } => {
                for op in ops.iter().filter_map(|op| op.op.as_ref()) {
                    self.slot(&op.value);
                    self.slot(&op.result);
                }
            }
            Terminator::ParFor {
                captures,
                capture_places,
                iterand,
                grain,
                ..
            } => {
                for op in captures.iter().chain(grain) {
                    self.keep(op);
                }
                for p in capture_places {
                    self.slot(p);
                }
                match iterand {
                    ParIterand::Value(op) => self.keep(op),
                    ParIterand::Range { lo, hi, step, .. } => {
                        self.keep(lo);
                        self.keep(hi);
                        if let Some(op) = step {
                            self.keep(op);
                        }
                    }
                }
            }
            Terminator::Dispatch {
                executor,
                lo,
                hi,
                args,
                dest,
                ..
            } => {
                self.keep(executor);
                self.keep(lo);
                self.keep(hi);
                for arg in args {
                    self.keep(&arg.value);
                    if let Some(p) = &arg.place {
                        self.slot(p);
                    }
                }
                if let Some(p) = dest {
                    self.slot(p);
                }
            }
            Terminator::Goto(_) | Terminator::Unreachable => {}
        }
    }
}
