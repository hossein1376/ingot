//! The concurrency terminators: `scope`, `spawn`, `select` and `par for` (rt.md §§2–4).
//!
//! The back end only builds records and calls `std.sys.rt`; the scheduler is Ingot code.
//! Two kinds of function are written here, where the terminator that needs them is
//! emitted, because their layout depends on the types of that terminator's operands:
//!
//! * a **spawn thunk**, `fn(*mut u8)`: it reads the copied argument record, calls the
//!   target and writes the result after the record (rt.md §2);
//! * a **`par for` chunk function**, `fn(*mut u8, i64, i64)`: it loops over a part of the
//!   iteration indices and calls the per-item body (rt.md §4).
//!
//! Both are named by `mangle_key` (`InstanceBody::SpawnThunk`, `ParForChunk`) and written
//! once per symbol. Waitable methods also get a public-ABI entry for
//! indirect calls. Their typed poll thunks are instances of rt.poll_arm.

use super::*;
use ingot_cfg::model::{BodyKey, CfgKey, CfgLocal, Local, PlaceUse, SelectOp, SelectOperation};
use ingot_cfg::worker::{ChunkKind, ChunkLeaf, ChunkSource, SplitPlan, SplitRoute};

pub(super) mod worker;

/// Scheduler entry points. Function-valued callbacks are discovered
/// when emitting the body that takes their address.
const SCHEDULER_ROOTS: [&str; 5] = [
    "start_tasks",
    "scope_enter",
    "scope_cancel",
    "scope_wait",
    "par_for_range",
];

/// What a `par for` iterates, from the types of its operands.
#[derive(Clone)]
enum ParIter {
    /// `lo..hi` or `lo..=hi`, with a step: the loop variable is `lo + index * step`.
    Range { ty: TypeId, int: IntTy },
    /// A checked tree of chunks, paired or numbered by ordinal.
    Chunks(ChunkSource),
    /// A slice: the item is the element at the index, or a borrow of it.
    Slice {
        slice_ty: TypeId,
        elem: TypeId,
        exclusive: bool,
    },
}

/// Both direct loops and traversal calls flatten the checked tree in preorder
/// after the captures. An enumeration contributes one base, a leaf its
/// remaining slice and width. No iterator objects cross the barrier.
fn chunk_fields(env: TypeId, source: &ChunkSource, i64_ty: TypeId) -> Vec<TypeId> {
    fn append(fields: &mut Vec<TypeId>, source: &ChunkSource, i64_ty: TypeId) {
        match &source.kind {
            ChunkKind::Leaf(leaf) => fields.extend([leaf.slice, i64_ty]),
            ChunkKind::Zip(pair) => {
                for part in pair.iter() {
                    append(fields, part, i64_ty);
                }
            }
            ChunkKind::Enumerate(xs) => {
                fields.push(i64_ty);
                append(fields, xs, i64_ty);
            }
        }
    }
    let mut fields = vec![env];
    append(&mut fields, source, i64_ty);
    fields
}

/// A chunk callback for a loop body or a specialized traversal.
struct ChunkPlan {
    /// Captures followed by the range, slice or normalized chunk inputs.
    rec_ty: TypeId,
    /// A loop body takes its capture tuple first. A closure takes a shared
    /// pointer to its environment. A named function takes just the item.
    env_ty: Option<TypeId>,
    iter: ParIter,
    /// The types of the item and the index parameters, when the body takes them.
    item_ty: Option<TypeId>,
    index_ty: Option<TypeId>,
    item_symbol: String,
    item_sig: FnSig,
    item_subst: Subst,
    /// For try_each, the final record field holds a shared `void ! E`.
    /// Its tag doubles as the admission flag. Only the winner writes E.
    result_ty: Option<TypeId>,
}

/// Everything a spawn thunk needs.
struct ThunkPlan {
    /// The argument record: a tuple of the callee value, if the call is through a value,
    /// then the arguments.
    rec_ty: TypeId,
    field_tys: Vec<TypeId>,
    target: CallTarget,
    has_callee: bool,
    /// The result type, when it is not `void`.
    result: Option<TypeId>,
    /// Where the runtime put the result, from the start of the record.
    result_offset: u64,
}

impl<'p> Codegen<'p> {
    /// Whether a body needs a current task.
    pub(super) fn cfg_uses_scheduler(cfg: &Cfg) -> bool {
        cfg.locals.iter().any(|l| l.kind == LocalKind::Scope)
            || cfg.blocks.iter().any(|b| {
                matches!(
                    b.term,
                    Terminator::Spawn { .. }
                        | Terminator::ParFor { .. }
                        | Terminator::Select { .. }
                )
            })
    }

    fn rt_def(&self, name: &str) -> Result<DefId, BuildError> {
        find_module_item(self.program.sema, "std.sys.rt", name)
            .ok_or_else(|| BuildError::Internal(format!("std.sys.rt.{name} is missing")))
    }

    pub(super) fn rt_key(&self, name: &str) -> Result<InstanceKey, BuildError> {
        Ok(InstanceKey {
            owner: self.rt_def(name)?,
            body: InstanceBody::Item,
            subst: Subst::new(),
        })
    }

    /// The compiler-only entry substitutes for exactly this call. Keep the
    /// original argument snapshots and validate the concrete ABI first.
    pub(super) fn sort_helper(
        &mut self,
        name: &str,
        public: &FnSig,
        subst: &Subst,
    ) -> Result<InstanceKey, BuildError> {
        let bad = || BuildError::Internal(format!("missing or incompatible std.par.pool_{name}"));
        let owner = find_module_item(self.program.sema, "std.par", &format!("pool_{name}"))
            .ok_or_else(bad)?;
        let decls = &mut self.program.decls;
        let args = decls
            .generics_of(public.def)
            .iter()
            .map(|g| subst.get(g.def).cloned())
            .collect::<Option<Vec<_>>>()
            .ok_or_else(bad)?;
        let private = decls.fn_sig(owner).cloned().ok_or_else(bad)?;
        if args.len() != decls.generics_of(owner).len()
            || !private.mods.unsafe_
            || private.abi.is_some()
            || private.error.is_some()
            || private.ret != decls.types.void
            || private.params.len() != public.params.len()
        {
            return Err(bad());
        }
        let actual = decls.subst_for(owner, &args);
        for (a, b) in private.params.iter().zip(&public.params) {
            if decls.instantiate(a.ty, &actual) != decls.instantiate(b.ty, subst) {
                return Err(bad());
            }
        }
        Ok(InstanceKey {
            owner,
            body: InstanceBody::Item,
            subst: actual,
        })
    }

    /// The runtime functions a program that reaches the scheduler needs.
    pub(super) fn scheduler_roots(&self) -> Result<Vec<InstanceKey>, BuildError> {
        SCHEDULER_ROOTS.iter().map(|n| self.rt_key(n)).collect()
    }

    pub(super) fn rt_symbol(&self, name: &str) -> Result<String, BuildError> {
        let key = self.rt_key(name)?;
        self.symbols
            .get(&key)
            .cloned()
            .ok_or_else(|| BuildError::Internal(format!("std.sys.rt.{name} was not discovered")))
    }

    /// The offset and type of the field `name` of a struct type, from its layout.
    fn field_offset(&mut self, ty: TypeId, name: &str) -> Result<(u64, TypeId), BuildError> {
        let ty = self.resolve_ty(ty);
        let TyKind::Adt(def, args) = self.program.decls.types.kind(ty).clone() else {
            return Err(BuildError::Internal(format!(
                "the field `{name}` of a type that is not a struct"
            )));
        };
        let sig = self
            .program
            .decls
            .struct_sig(def)
            .cloned()
            .ok_or_else(|| BuildError::Internal("a field of a non-struct".to_string()))?;
        let index = sig
            .fields
            .iter()
            .position(|f| f.name == name)
            .ok_or_else(|| BuildError::Internal(format!("no field `{name}`")))?;
        let subst = self.program.decls.subst_for(def, &args);
        let field_ty = self.program.decls.instantiate(sig.fields[index].ty, &subst);
        let layout = self.layout(ty)?;
        let offset = layout
            .fields
            .get(index)
            .map(|f| f.offset)
            .ok_or_else(|| BuildError::Internal("a field with no layout".to_string()))?;
        Ok((offset, field_ty))
    }

    /// The offset of the `rt.ScopeState` inside a `std.task.Scope`
    /// (`Scope.state.value`: the state is the one field of a `Cell`).
    fn scope_state_offset(&mut self, scope_ty: TypeId) -> Result<u64, BuildError> {
        let (state, cell_ty) = self.field_offset(scope_ty, "state")?;
        let (value, _) = self.field_offset(cell_ty, "value")?;
        Ok(state + value)
    }

    pub(super) fn u8_ptr_ty(&mut self) -> TypeId {
        let u8_ty = self.program.decls.types.intern(TyKind::Int(IntTy::U8));
        self.program
            .decls
            .types
            .intern(TyKind::RawPtr(Mutability::Mut, u8_ty))
    }

    fn is_unit(&self, ty: TypeId) -> bool {
        ty == self.program.decls.types.void || ty == self.program.decls.types.never
    }

    /// A function written by this module: its signature is its CFG's own, and `generate`
    /// writes the blocks. Written once per symbol.
    pub(super) fn emit_synthetic(
        &mut self,
        symbol: String,
        cfg: Cfg,
        generate: impl FnOnce(&mut FnGen<'_, 'p>) -> Result<(), BuildError>,
    ) -> Result<(), BuildError> {
        if !self.synthetic.insert(symbol.clone()) {
            return Ok(());
        }
        let sig = Self::sig_from_cfg(cfg.key.owner, &cfg);
        let body = Body {
            symbol,
            sig,
            subst: self.subst.clone(),
            cfg,
        };
        let ret_abi = self.ret_abi(&body.sig)?;
        let abi_params = self.abi_params(&body.sig)?;
        let ret_ll = ret_abi.ret_ll();
        let text = {
            let mut g = FnGen {
                debug: self.debug_scope(&body),
                cg: self,
                body: &body,
                blocks: Vec::new(),
                cur: 0,
                cold: Vec::new(),
                next_tmp: 0,
                next_label: 0,
                ret_ll,
                ret_abi,
                abi_params,
                entry_allocas: Vec::new(),
                par_stride: 0,
                known_variants: BTreeMap::new(),
                temps: Vec::new(),
                block_index: 0,
            };
            generate(&mut g)?;
            g.render()
        };
        self.functions.push(text);
        Ok(())
    }

    /// A method value or spawn has the declared ABI, even for a waitable
    /// method. Give it an ordinary entry doing exactly one prepare/select.
    /// Direct calls already have the select terminator in the caller.
    pub(super) fn emit_wait_wrapper(
        &mut self,
        prep: &Body,
        symbol: String,
    ) -> Result<(), BuildError> {
        self.subst = prep.subst.clone();
        let owner = prep.cfg.key.owner;
        let sig = self
            .program
            .decls
            .fn_sig(owner)
            .cloned()
            .ok_or_else(|| BuildError::Internal("missing waitable method signature".into()))?;
        let ret = self.resolve_ty(sig.ret);
        let error = sig.error.map(|e| self.resolve_ty(e));
        let result = match error {
            Some(err) => self.program.decls.types.intern(TyKind::Result(ret, err)),
            None => ret,
        };
        let mut locals: Vec<_> = sig.params.iter().map(|p| self.resolve_ty(p.ty)).collect();
        let n = locals.len();
        locals.extend([self.resolve_ty(prep.cfg.ret), result]);
        let mut cfg = self.synthetic_cfg(owner, prep.cfg.file, symbol.clone(), locals, n);
        cfg.ret = ret;
        cfg.error = error;
        self.emit_synthetic(symbol, cfg, |g| {
            for i in 0..3 {
                g.new_block(g.label_of(i));
            }
            g.emit_locals()?;
            g.emit_params()?;
            let args: Vec<_> = (0..n)
                .map(|i| Operand::Place(Place::local(i as Local), PlaceUse::Move))
                .collect();
            let value = Place::local(n as Local);
            let result = Place::local(n as Local + 1);
            g.call_direct_symbol(
                &prep.symbol,
                &prep.sig,
                &prep.subst,
                &args,
                Some(&value),
                1,
                false,
            )?;
            g.cur = 1;
            g.select(&[SelectOp {
                op: Some(SelectOperation {
                    value,
                    result: result.clone(),
                }),
                successor: 2,
                is_else: false,
                span: Span::default(),
            }])?;
            g.cur = 2;
            if let RetAbi::Result(r) = g.ret_abi.clone() {
                let ptr = g.place_addr(&result)?;
                g.return_tagged(&r, &ptr);
            } else {
                g.emit_return(Some(&Operand::Place(result, PlaceUse::Move)), false)?;
            }
            Ok(())
        })
    }

    /// A CFG with only locals, for a function this module writes by hand.
    pub(super) fn synthetic_cfg(
        &self,
        owner: DefId,
        file: usize,
        name: String,
        locals: Vec<TypeId>,
        params: usize,
    ) -> Cfg {
        Cfg {
            key: CfgKey {
                owner,
                body: BodyKey::Item,
            },
            name,
            file,
            ret: self.program.decls.types.void,
            ret_name: String::new(),
            error: None,
            error_name: None,
            params: (0..params as Local).collect(),
            builtin_slots: Default::default(),
            loop_points: Vec::new(),
            locals: locals
                .into_iter()
                .map(|ty| CfgLocal {
                    kind: LocalKind::Temp,
                    name: None,
                    source: None,
                    ty,
                    ty_name: String::new(),
                    span: Span::default(),
                    decl_span: Span::default(),
                })
                .collect(),
            blocks: Vec::new(),
            entry: 0,
            closure_ty: None,
            closure_fields: Vec::new(),
        }
    }
}

impl<'a, 'p> FnGen<'a, 'p> {
    /// A call of a `std.sys.rt` function with the LLVM types of its parameters spelled
    /// out, which are checked against its signature. Gives the result, if it has one.
    fn rt_call(
        &mut self,
        name: &str,
        args: &[(&str, String)],
    ) -> Result<Option<String>, BuildError> {
        let def = self.cg.rt_def(name)?;
        let symbol = self.cg.rt_symbol(name)?;
        let sig =
            self.cg.program.decls.fn_sig(def).cloned().ok_or_else(|| {
                BuildError::Internal(format!("std.sys.rt.{name} has no signature"))
            })?;
        let expected = self.cg.abi_params(&sig)?;
        if expected
            .iter()
            .map(String::as_str)
            .ne(args.iter().map(|a| a.0))
        {
            return Err(BuildError::Internal(format!(
                "std.sys.rt.{name} takes {expected:?}, not the parameters the back end passes"
            )));
        }
        let list: Vec<String> = args.iter().map(|(ll, v)| format!("{ll} {v}")).collect();
        let ret = self.cg.plain_ret_ll(&sig)?;
        let callee = global_ref(&symbol);
        if ret == "void" {
            self.emit(format!("call void {callee}({})", list.join(", ")));
            Ok(None)
        } else {
            let out = self.fresh_tmp();
            self.emit(format!("{out} = call {ret} {callee}({})", list.join(", ")));
            Ok(Some(out))
        }
    }

    /// The address of the `rt.ScopeState` inside the `Scope` at `scope_ptr`.
    fn scope_state_at(&mut self, scope_ptr: &str, scope_ty: TypeId) -> Result<String, BuildError> {
        let offset = self.cg.scope_state_offset(scope_ty)?;
        Ok(self.ptr_at(scope_ptr, offset))
    }

    fn scope_state_of_local(&mut self, local: Local) -> Result<String, BuildError> {
        let ty = self.body.cfg.local(local).ty;
        self.scope_state_at(&format!("%l{local}"), ty)
    }

    /// The start of a `scope` local's storage: the runtime initializes its state.
    pub(super) fn scope_enter(&mut self, local: Local) -> Result<(), BuildError> {
        let state = self.scope_state_of_local(local)?;
        self.rt_call("scope_enter", &[("ptr", state)])?;
        Ok(())
    }

    pub(super) fn scope_cancel(&mut self, local: Local) -> Result<(), BuildError> {
        let state = self.scope_state_of_local(local)?;
        self.rt_call("scope_cancel", &[("ptr", state)])?;
        Ok(())
    }

    pub(super) fn scope_wait(&mut self, local: Local, next: Block) -> Result<(), BuildError> {
        let state = self.scope_state_of_local(local)?;
        self.rt_call("scope_wait", &[("ptr", state)])?;
        self.emit(format!("br label %{}", self.label_of(next)));
        Ok(())
    }

    /// The operation and result locals, as well as the descriptors, live
    /// on the selecting task's stack across any suspension. The runtime
    /// permutes descriptors, then returns the original index. Only that
    /// arm has an initialized result; all operations are Discard.
    pub(super) fn select(&mut self, ops: &[SelectOp]) -> Result<(), BuildError> {
        let def = self.cg.rt_def("run_select")?;
        let Some(TyKind::Slice(Mutability::Mut, arm)) = self
            .cg
            .program
            .decls
            .fn_sig(def)
            .and_then(|sig| sig.params.first())
            .map(|param| self.cg.program.decls.types.kind(param.ty).clone())
        else {
            return Err(BuildError::Internal(
                "run_select needs a mutable arm slice".into(),
            ));
        };
        let layout = self.cg.layout(arm)?;
        let ll = self.cg.llvm_ty(arm)?;
        let op_offset = self.cg.field_offset(arm, "op")?.0;
        let poll_offset = self.cg.field_offset(arm, "poll")?.0;
        let result_offset = self.cg.field_offset(arm, "result")?.0;
        let index_offset = self.cg.field_offset(arm, "index")?.0;
        let channel_offset = self.cg.field_offset(arm, "channel")?.0;
        let completion_offset = self.cg.field_offset(arm, "completion")?.0;
        let count = ops.iter().filter(|a| a.op.is_some()).count();
        let arms = self.alloca(&format!("[{count} x {ll}]"), layout.align);
        let mut cases = String::new();
        for (i, (op, successor)) in ops
            .iter()
            .filter_map(|a| Some((a.op.as_ref()?, a.successor)))
            .enumerate()
        {
            let ty = self.place_type(&op.value)?;
            let key = poll_arm_key(
                self.cg.program.sema,
                self.cg.program.decls,
                ty,
                &Subst::new(),
            )
            .ok_or_else(|| BuildError::Internal("missing select poll instance".into()))?;
            let symbol =
                self.cg.symbols.get(&key).ok_or_else(|| {
                    BuildError::Internal("undiscovered select poll instance".into())
                })?;
            let poll = global_ref(symbol);
            let value = self.place_addr(&op.value)?;
            let result = self.place_addr(&op.result)?;
            let base = layout.size * i as u64;
            for (offset, v) in [
                (op_offset, value),
                (poll_offset, poll),
                (result_offset, result),
                (channel_offset, "null".to_string()),
                (completion_offset, "null".to_string()),
            ] {
                let dest = self.ptr_at(&arms, base + offset);
                self.emit(format!("store ptr {v}, ptr {dest}"));
            }
            let dest = self.ptr_at(&arms, base + index_offset);
            self.emit(format!("store i64 {i}, ptr {dest}"));
            cases.push_str(&format!("i64 {i}, label %{} ", self.label_of(successor)));
        }
        let otherwise = ops.iter().find(|a| a.is_else);
        let selected = self
            .rt_call(
                "run_select",
                &[
                    ("ptr", arms),
                    ("i64", count.to_string()),
                    ("i1", otherwise.is_some().to_string()),
                ],
            )?
            .ok_or_else(|| BuildError::Internal("run_select must return an index".into()))?;
        let default = match otherwise {
            Some(arm) => self.label_of(arm.successor),
            None => {
                let label = self.fresh_label("select.invalid");
                let block = self.new_block(label.clone());
                self.blocks[block].lines.push("unreachable".into());
                label
            }
        };
        self.emit(format!(
            "switch i64 {selected}, label %{default} [ {cases}]"
        ));
        Ok(())
    }

    // ------------------------------------------------------------------ spawn

    /// `spawn call in s`: copies the callee value and the arguments into a record, hands
    /// it to the runtime with the thunk that will make the call, and builds the `Task`.
    pub(super) fn spawn(
        &mut self,
        target: &CallTarget,
        args: &[Operand],
        scope: &Operand,
        dest: Option<&Place>,
        next: Block,
    ) -> Result<(), BuildError> {
        let has_callee = matches!(target, CallTarget::Value { .. });
        let mut record: Vec<Operand> = Vec::new();
        if let CallTarget::Value { callee, .. } = target {
            record.push(callee.clone());
        }
        record.extend(args.iter().cloned());
        let mut field_tys = Vec::new();
        for op in &record {
            field_tys.push(self.operand_ty(op)?);
        }
        let rec_ty = self
            .cg
            .program
            .decls
            .types
            .intern(TyKind::Tuple(field_tys.clone()));

        // The result is the `R` of the `Task[R]` the spawn gives; a statement-form spawn
        // has none.
        let void = self.cg.program.decls.types.void;
        let (task_ty, result_ty) = match dest {
            Some(place) => {
                let task_ty = self.place_type(place)?;
                let result = match self.cg.program.decls.types.kind(task_ty).clone() {
                    TyKind::Adt(_, args) => match args.first() {
                        Some(GenericArg::Ty(r)) => self.cg.resolve_ty(*r),
                        _ => void,
                    },
                    _ => {
                        return Err(BuildError::Internal(
                            "a spawn whose handle is not a `Task`".to_string(),
                        ));
                    }
                };
                (Some(task_ty), result)
            }
            None => (None, void),
        };
        let (result_size, result_align) = if self.cg.is_unit(result_ty) {
            (0, 1)
        } else {
            let l = self.cg.layout(result_ty)?;
            (l.size, l.align)
        };
        let (args_size, args_align) = if record.is_empty() {
            (0, 1)
        } else {
            let l = self.cg.layout(rec_ty)?;
            (l.size, l.align)
        };
        let result_offset = args_size.div_ceil(result_align) * result_align;

        let key = InstanceKey {
            owner: self.body.cfg.key.owner,
            body: InstanceBody::SpawnThunk {
                within: self.body.cfg.key.body,
                block: self.block_index as u32,
            },
            subst: self.cg.subst.clone(),
        };
        let thunk = mangle_key(self.cg.program.decls, self.cg.program.sema, &key);
        let plan = ThunkPlan {
            rec_ty,
            field_tys,
            target: target.clone(),
            has_callee,
            result: (!self.cg.is_unit(result_ty)).then_some(result_ty),
            result_offset,
        };
        let owner = self.body.cfg.key.owner;
        let file = self.body.cfg.file;
        let rec_local_ty = self.cg.u8_ptr_ty();
        let mut locals = vec![rec_local_ty];
        locals.extend(plan.field_tys.iter().copied());
        if let Some(r) = plan.result {
            locals.push(r);
        }
        let cfg = self.cg.synthetic_cfg(owner, file, thunk.clone(), locals, 1);
        self.cg
            .emit_synthetic(thunk.clone(), cfg, |g| g.generate_thunk(&plan))?;

        let record_ptr = if record.is_empty() {
            "null".to_string()
        } else {
            self.aggregate_slot(&AggregateKind::Tuple, rec_ty, &record)?
                .0
        };
        let (scope_v, _) = self.value(scope)?;
        let scope_ty = self.scope_pointee(scope)?;
        let state = self.scope_state_at(&scope_v, scope_ty)?;
        let decision = self
            .cg
            .pool
            .spawns
            .get(&self.body.symbol)
            .and_then(|sites| sites.get(&self.block_index))
            .copied();
        if let Some(d) = decision {
            self.emit(format!(
                "; spawn: {} reason={} polls_cancellation={}",
                d.route(),
                d.reason.name(),
                d.polls_cancellation
            ));
        }
        let launch = if decision.is_some_and(|d| d.pool_eligible()) {
            "task_spawn_pool"
        } else {
            "task_spawn"
        };
        self.cg.runtime_helper(launch)?;
        let task_ref = self
            .rt_call(
                launch,
                &[
                    ("ptr", state),
                    ("ptr", global_ref(&thunk)),
                    ("ptr", record_ptr),
                    ("i64", args_size.to_string()),
                    ("i64", args_align.to_string()),
                    ("i64", result_size.to_string()),
                    ("i64", result_align.to_string()),
                    (
                        "i1",
                        if dest.is_none() { "true" } else { "false" }.to_string(),
                    ),
                ],
            )?
            .ok_or_else(|| BuildError::Internal("task_spawn returns no handle".to_string()))?;
        if let (Some(place), Some(task_ty)) = (dest, task_ty) {
            let addr = self.place_addr(place)?;
            let (owner_off, _) = self.cg.field_offset(task_ty, "owner")?;
            let (task_off, task_field) = self.cg.field_offset(task_ty, "task")?;
            let at = self.ptr_at(&addr, owner_off);
            self.emit(format!("store ptr {scope_v}, ptr {at}"));
            let at = self.ptr_at(&addr, task_off);
            let ll = self.cg.llvm_ty(task_field)?;
            self.emit(format!("store {ll} {task_ref}, ptr {at}"));
        }
        self.emit(format!("br label %{}", self.label_of(next)));
        Ok(())
    }

    /// The `Scope` type a `&Scope` operand points at.
    fn scope_pointee(&mut self, scope: &Operand) -> Result<TypeId, BuildError> {
        let ty = self.operand_ty(scope)?;
        match self.cg.program.decls.types.kind(ty).clone() {
            TyKind::Ref(_, inner) => Ok(self.cg.resolve_ty(inner)),
            _ => Err(BuildError::Internal(
                "the scope of a spawn is not a borrow".to_string(),
            )),
        }
    }

    /// The thunk: loads each field of the record into a local, calls the target with
    /// them, and stores the result at the offset the runtime computed.
    fn generate_thunk(&mut self, plan: &ThunkPlan) -> Result<(), BuildError> {
        self.blocks = vec![
            OutBlock {
                label: "bb0".to_string(),
                lines: Vec::new(),
            },
            OutBlock {
                label: "bb1".to_string(),
                lines: Vec::new(),
            },
        ];
        self.cur = 0;
        self.emit_locals()?;
        self.emit_params()?;
        let rec = self.fresh_tmp();
        self.emit(format!("{rec} = load ptr, ptr %l0"));
        if !plan.field_tys.is_empty() {
            let layout = self.cg.layout(plan.rec_ty)?;
            for (i, ty) in plan.field_tys.iter().enumerate() {
                let resolved = self.cg.resolve_ty(*ty);
                if self.cg.is_unit(resolved) {
                    continue;
                }
                let ll = self.cg.llvm_ty(*ty)?;
                let at = self.ptr_at(&rec, layout.fields[i].offset);
                if let Some((size, _)) = self.cg.aggregate_size(resolved)?
                    && size >= BULK_BYTES
                {
                    self.move_bytes(&at, &format!("%l{}", i + 1), size);
                } else {
                    let v = self.fresh_tmp();
                    self.emit(format!("{v} = load {ll}, ptr {at}"));
                    self.emit(format!("store {ll} {v}, ptr %l{}", i + 1));
                }
            }
        }
        let local = |i: usize| Operand::Place(Place::local(i as Local), PlaceUse::Copy);
        let skip = usize::from(plan.has_callee);
        let args: Vec<Operand> = (skip..plan.field_tys.len()).map(|i| local(i + 1)).collect();
        let target = match &plan.target {
            CallTarget::Fn { .. } => plan.target.clone(),
            CallTarget::Value { kind, mode, .. } => CallTarget::Value {
                callee: local(1),
                kind: kind.clone(),
                mode: *mode,
            },
        };
        let result_local =
            (plan.result.is_some()).then(|| Place::local((plan.field_tys.len() + 1) as Local));
        self.call(&target, &args, result_local.as_ref(), 1, false)?;
        self.cur = 1;
        if plan.result.is_some() {
            let at = self.ptr_at(&rec, plan.result_offset);
            self.aggregate_field(&at, 0, &local(plan.field_tys.len() + 1))?;
        }
        self.emit("ret void");
        Ok(())
    }

    /// Only the selected call site changes. The specialized runtime body
    /// takes the same four arguments and returns the exact accumulator type.
    pub(super) fn pool_reduce(
        &mut self,
        types: [TypeId; 2],
        args: &[Operand],
        dest: Option<&Place>,
        next: Block,
    ) -> Result<(), BuildError> {
        let mut key = self.cg.rt_key("pool_map_reduce")?;
        let decls = &self.cg.program.decls;
        let sig = decls.fn_sig(key.owner).cloned().ok_or_else(|| {
            BuildError::Internal("missing signature of std.sys.rt.pool_map_reduce".into())
        })?;
        key.subst = decls.subst_for(key.owner, &types.map(ingot_sema::ty::GenericArg::Ty));
        let symbol = self.cg.symbol_for_key(&key);
        self.cg.queue_runtime_helper(key.clone());
        self.call_direct_symbol(&symbol, &sig, &key.subst, args, dest, next, false)
    }

    // ---------------------------------------------------------------- par for

    pub(super) fn split_plan(&mut self, site: &str) -> Option<SplitPlan> {
        let plan = self
            .cg
            .pool
            .splits
            .get(&self.body.symbol)?
            .get(&self.block_index)?
            .clone();
        let route = &plan.route;
        self.emit(format!(
            "; {site}: {} reason={}",
            route.route(),
            route.reason().name()
        ));
        Some(plan)
    }

    /// Keep the generic traversal implementation available for all other
    /// callers. This block alone supplied a statically checked function.
    pub(super) fn pool_for_each(
        &mut self,
        source: ChunkSource,
        key: &InstanceKey,
        args: &[Operand],
        dest: Option<&Place>,
        next: Block,
    ) -> Result<(), BuildError> {
        let item_symbol = self
            .cg
            .symbols
            .get(key)
            .cloned()
            .ok_or_else(|| BuildError::Internal("missing checked for_each instance".into()))?;
        let item_sig = self
            .cg
            .bodies
            .get(&item_symbol)
            .ok_or_else(|| BuildError::Internal("missing checked for_each body".into()))?
            .sig
            .clone();
        let env_ty = matches!(key.body, InstanceBody::Closure(_)).then(|| {
            self.cg
                .program
                .decls
                .instantiate(item_sig.params[0].ty, &key.subst)
        });

        // The caller's snapshot is live until the synchronous barrier.
        // Borrow it once rather than copying any captures onto worker stacks.
        let result_ty = item_sig.error.map(|err| {
            let decls = &mut self.cg.program.decls;
            let err = decls.instantiate(err, &key.subst);
            decls.types.intern(TyKind::Result(decls.types.void, err))
        });
        let types = &mut self.cg.program.decls.types;
        let env = env_ty.unwrap_or_else(|| types.intern(TyKind::Tuple(Vec::new())));
        let mut fields = chunk_fields(env, &source, types.i64_);
        let inputs_end = fields.len();
        fields.extend(result_ty);
        let rec_ty = types.intern(TyKind::Tuple(fields));
        let layout = self.cg.layout(rec_ty)?;
        let rec_ll = self.cg.llvm_ty(rec_ty)?;
        let rec = self.alloca(&rec_ll, layout.align);
        if env_ty.is_some() {
            let Operand::Place(p, _) = &args[1] else {
                return Err(BuildError::Internal(
                    "missing for_each closure snapshot".into(),
                ));
            };
            let address = self.place_addr(p)?;
            let field = self.ptr_at(&rec, layout.fields[0].offset);
            self.emit(format!("store ptr {address}, ptr {field}"));
        }
        let count = self.prepare_chunks(&args[0], &source, &rec, &layout.fields[1..inputs_end])?;
        let result = if let Some(ty) = result_ty {
            let dest =
                dest.ok_or_else(|| BuildError::Internal("missing try_each result".into()))?;
            if self.place_type(dest)? != ty {
                return Err(BuildError::Internal("inconsistent try_each result".into()));
            }
            // Start each submission with .ok, including zero-length ones.
            let field = &layout.fields[inputs_end];
            let shared = self.ptr_at(&rec, field.offset);
            self.clear_bytes(&shared, field.size);
            Some((shared, field.size, dest))
        } else {
            None
        };
        let name = if result.is_some() {
            "try_each"
        } else {
            "for_each"
        };
        let chunk = format!("{}.{{{name} {} chunk}}", self.body.symbol, self.block_index);
        let plan = ChunkPlan {
            rec_ty,
            env_ty,
            item_ty: Some(source.item),
            iter: ParIter::Chunks(source),
            index_ty: None,
            item_symbol,
            item_sig,
            item_subst: key.subst.clone(),
            result_ty,
        };
        self.emit_chunk(&plan, &chunk)?;
        self.submit_chunks(&chunk, &count, "0", &rec)?;
        if let Some((shared, size, dest)) = result {
            // The barrier, not the earlier claim of the tag, publishes E.
            let addr = self.place_addr(dest)?;
            self.move_bytes(&shared, &addr, size);
        }
        self.emit(format!("br label %{}", self.label_of(next)));
        Ok(())
    }

    /// `par for`: builds the capture record, counts the iterations and hands the runtime
    /// the chunk function. The index space is `0..n`; the chunk function turns an index
    /// into the loop's item, so an inclusive end at the type's maximum needs no
    /// arithmetic past it (rt.md §4).
    #[allow(clippy::too_many_arguments)]
    pub(super) fn par_for(
        &mut self,
        stmt: ingot_sema::hir::StmtId,
        captures: &[Operand],
        iterand: &ParIterand,
        split: Option<&ingot_sema::typed::FnRef>,
        grain: Option<&Operand>,
        binds_item: bool,
        binds_index: bool,
        next: Block,
    ) -> Result<(), BuildError> {
        let item_key = InstanceKey {
            owner: self.body.cfg.key.owner,
            body: InstanceBody::ParFor(stmt),
            subst: self.cg.subst.clone(),
        };
        let item_symbol = self.cg.symbols.get(&item_key).cloned().ok_or_else(|| {
            BuildError::Internal("the body of a `par for` was not discovered".to_string())
        })?;
        let item_body = self.cg.bodies.get(&item_symbol).ok_or_else(|| {
            BuildError::Internal("the body of a `par for` was not emitted".to_string())
        })?;
        let item_cfg = item_body.cfg.key;
        let item_sig = item_body.sig.clone();
        let param_ty = |i: usize| item_sig.params[i].ty;
        let tuple_ty = self.cg.resolve_ty(param_ty(0));
        let route = self.split_plan("par_for").map(|p| p.route);
        if let Some(f) = split
            && !matches!(route, Some(SplitRoute::Pool(_)))
        {
            let ParIterand::Value(it) = iterand else {
                return Err(BuildError::Internal(
                    "a range with a Split runtime call".into(),
                ));
            };
            let key = ingot_cfg::instances::callee_key(
                self.cg.program.sema,
                self.cg.program.decls,
                f,
                &self.cg.subst,
            )
            .ok_or_else(|| BuildError::Internal("missing split runtime instance".into()))?;
            let runtime = self
                .cg
                .symbols
                .get(&key)
                .cloned()
                .ok_or_else(|| BuildError::Internal("undiscovered split runtime".into()))?;
            // The iterator moves into the runtime once. The body receives
            // only shared captures, the yielded item and its global index.
            let mut types = Vec::new();
            let mut values = Vec::new();
            let ty = self.operand_ty(it)?;
            let (v, ll) = self.value(it)?;
            self.abi_arg(v, ll, ty, &mut types, &mut values)?;
            types.extend(["i64".into(), "ptr".into()]);
            values.push(match grain {
                Some(g) => self.value(g)?.0,
                None => "0".into(),
            });
            values.push(global_ref(&item_symbol));
            let (v, ll) = self.aggregate(&AggregateKind::Tuple, tuple_ty, captures)?;
            self.abi_arg(v, ll, tuple_ty, &mut types, &mut values)?;
            self.emit_call(
                &global_ref(&runtime),
                &RetAbi::Plain { ll: "void".into() },
                &mut types,
                &mut values,
                None,
            )?;
            self.emit(format!("br label %{}", self.label_of(next)));
            return Ok(());
        }
        let mut next_param = 1;
        let mut take = |wanted: bool| {
            wanted.then(|| {
                next_param += 1;
                param_ty(next_param - 1)
            })
        };
        // A Split body always has the complete fn(C, S.Item, i64) ABI.
        let item_ty = take(binds_item || split.is_some());
        let index_ty = take(binds_index || split.is_some());

        let pool = match route {
            Some(SplitRoute::Pool(_)) => true,
            Some(SplitRoute::Inline(_)) => unreachable!("inline Split already emitted"),
            None => self.cg.pool.contains(item_cfg, &Subst::new()),
        };

        // What is iterated, and the record that carries it to the chunk function.
        let (iter, record_tys) = match (iterand, route) {
            (ParIterand::Range { lo, .. }, _) => {
                let ty = self.operand_ty(lo)?;
                let Some(int) = int_of(self.cg.program.decls.types.kind(ty)) else {
                    return Err(BuildError::Internal(
                        "a `par for` range of non-integers".to_string(),
                    ));
                };
                (ParIter::Range { ty, int }, vec![tuple_ty, ty, ty])
            }
            (ParIterand::Value(_), Some(SplitRoute::Pool(source))) => {
                let fields = chunk_fields(tuple_ty, &source, self.cg.program.decls.types.i64_);
                (ParIter::Chunks(source), fields)
            }
            (ParIterand::Value(op), _) => {
                let slice_ty = self.operand_ty(op)?;
                match self.cg.program.decls.types.kind(slice_ty).clone() {
                    TyKind::Slice(m, elem) => (
                        ParIter::Slice {
                            slice_ty,
                            elem,
                            exclusive: m == Mutability::Mut,
                        },
                        vec![tuple_ty, slice_ty],
                    ),
                    _ => {
                        return Err(BuildError::Internal(
                            "a non-slice without a Split runtime call".into(),
                        ));
                    }
                }
            }
        };
        let rec_ty = self
            .cg
            .program
            .decls
            .types
            .intern(TyKind::Tuple(record_tys));
        let layout = self.cg.layout(rec_ty)?;
        let rec_ll = self.cg.llvm_ty(rec_ty)?;
        let rec = self.alloca(&rec_ll, layout.align);
        let field = |i: usize| layout.fields[i].offset;

        if !captures.is_empty() {
            let (v, ll) = self.aggregate(&AggregateKind::Tuple, tuple_ty, captures)?;
            let at = self.ptr_at(&rec, field(0));
            self.emit(format!("store {ll} {v}, ptr {at}"));
        }
        let count = match iterand {
            ParIterand::Range {
                lo,
                hi,
                inclusive,
                step,
            } => {
                let ParIter::Range { ty, int } = &iter else {
                    unreachable!("a range iterand has a range plan")
                };
                let ll = self.cg.llvm_ty(*ty)?;
                let (lo_v, _) = self.value(lo)?;
                let (hi_v, _) = self.value(hi)?;
                let step_v = match step {
                    Some(op) => self.value(op)?.0,
                    None => "1".to_string(),
                };
                let at = self.ptr_at(&rec, field(1));
                self.emit(format!("store {ll} {lo_v}, ptr {at}"));
                let at = self.ptr_at(&rec, field(2));
                self.emit(format!("store {ll} {step_v}, ptr {at}"));
                self.par_for_count(*int, &ll, &lo_v, &hi_v, &step_v, *inclusive)
            }
            ParIterand::Value(op) if let ParIter::Chunks(source) = &iter => {
                self.prepare_chunks(op, source, &rec, &layout.fields[1..])?
            }
            ParIterand::Value(op) => {
                let (v, ll) = self.value(op)?;
                let v = self.as_ssa(&v, &ll, 8)?;
                let at = self.ptr_at(&rec, field(1));
                self.emit(format!("store {ll} {v}, ptr {at}"));
                let len = self.fresh_tmp();
                self.emit(format!("{len} = extractvalue {ll} {v}, 1"));
                len
            }
        };
        let grain = match grain {
            Some(op) => self.value(op)?.0,
            None => "0".to_string(),
        };

        let chunk_key = InstanceKey {
            owner: self.body.cfg.key.owner,
            body: InstanceBody::ParForChunk(stmt),
            subst: self.cg.subst.clone(),
        };
        let chunk = mangle_key(self.cg.program.decls, self.cg.program.sema, &chunk_key);
        let plan = ChunkPlan {
            rec_ty,
            env_ty: Some(tuple_ty),
            iter,
            item_ty: item_ty.map(|t| self.cg.resolve_ty(t)),
            index_ty: index_ty.map(|t| self.cg.resolve_ty(t)),
            item_symbol,
            item_sig,
            item_subst: item_key.subst,
            result_ty: None,
        };
        self.emit_chunk(&plan, &chunk)?;

        if pool {
            if split.is_none() {
                self.emit("; par_for: pool-eligible");
            }
            self.submit_chunks(&chunk, &count, &grain, &rec)?;
        } else {
            self.emit("; par_for: inline");
            self.rt_call(
                "par_for_range",
                &[
                    ("i64", "0".to_string()),
                    ("i64", count),
                    ("i64", grain),
                    ("ptr", global_ref(&chunk)),
                    ("ptr", rec),
                ],
            )?;
        }
        self.emit(format!("br label %{}", self.label_of(next)));
        Ok(())
    }

    fn emit_chunk(&mut self, plan: &ChunkPlan, chunk: &str) -> Result<(), BuildError> {
        let rec_local_ty = self.cg.u8_ptr_ty();
        let i64_ty = self.cg.program.decls.types.i64_;
        let mut locals = vec![rec_local_ty, i64_ty, i64_ty];
        locals.extend(plan.env_ty);
        locals.extend(plan.item_ty);
        locals.extend(plan.index_ty);
        locals.extend(plan.result_ty);
        let cfg = self.cg.synthetic_cfg(
            self.body.cfg.key.owner,
            self.body.cfg.file,
            chunk.to_string(),
            locals,
            3,
        );
        self.cg
            .emit_synthetic(chunk.to_string(), cfg, |g| g.generate_chunk(plan))
    }

    fn submit_chunks(
        &mut self,
        chunk: &str,
        count: &str,
        grain: &str,
        rec: &str,
    ) -> Result<(), BuildError> {
        let pool = self.cg.runtime_helper("par_for_pool")?;
        self.emit(format!(
            "call void {pool}(i64 {count}, i64 {grain}, ptr {}, ptr {rec})",
            global_ref(chunk)
        ));
        Ok(())
    }

    /// Unpack the snapshot into the flat record, computing the ordinal
    /// count for each subtree before dispatch.
    fn prepare_chunks(
        &mut self,
        op: &Operand,
        source: &ChunkSource,
        rec: &str,
        inputs: &[ingot_sema::sigs::FieldLayout],
    ) -> Result<String, BuildError> {
        let Operand::Place(place, _) = op else {
            return Err(BuildError::Internal(
                "chunk iterator without a snapshot".into(),
            ));
        };
        let mut offsets = inputs.iter().map(|f| f.offset);
        let count = self.prepare_tree(place.clone(), source, rec, &mut offsets)?;
        debug_assert!(offsets.next().is_none());
        Ok(count)
    }

    fn prepare_tree(
        &mut self,
        place: Place,
        source: &ChunkSource,
        rec: &str,
        offsets: &mut impl Iterator<Item = u64>,
    ) -> Result<String, BuildError> {
        match &source.kind {
            ChunkKind::Leaf(leaf) => {
                let dst = self.ptr_at(rec, offsets.next().expect("slice field"));
                let width = self.ptr_at(rec, offsets.next().expect("width field"));
                self.prepare_leaf(place, *leaf, &dst, &width)
            }
            ChunkKind::Zip(pair) => {
                let a = self.prepare_tree(place.clone().field(0, None), &pair[0], rec, offsets)?;
                let b = self.prepare_tree(place.field(1, None), &pair[1], rec, offsets)?;
                Ok(self.chunk_min(&a, &b))
            }
            ChunkKind::Enumerate(xs) => {
                let (base, _) = self.value(&Operand::Place(
                    place.clone().field(1, None),
                    PlaceUse::Copy,
                ))?;
                let dst = self.ptr_at(rec, offsets.next().expect("base field"));
                self.emit(format!("store i64 {base}, ptr {dst}"));
                let n = self.prepare_tree(place.field(0, None), xs, rec, offsets)?;
                // Validate this subtree's exclusive end, even if an outer
                // zip will shorten it. Unsigned comparison rejects negatives.
                let limit = self.fresh_tmp();
                self.emit(format!("{limit} = sub i64 {}, {n}", i64::MAX));
                let invalid = self.fresh_tmp();
                self.emit(format!("{invalid} = icmp ugt i64 {base}, {limit}"));
                let span = self.body.cfg.blocks[self.block_index].term_span;
                self.guard(&invalid, Trap::T08, b"invalid enumeration base", span, &[])?;
                Ok(n)
            }
        }
    }

    /// Write the item at local dispatch ordinal k. A Zip sends the same
    /// ordinal down both sides. Each Enumerate adds its own saved base
    /// only to the index field, leaving k unchanged for all descendants.
    fn store_item(
        &mut self,
        source: &ChunkSource,
        inputs: &mut std::slice::Iter<'_, String>,
        k: &str,
        dst: &str,
    ) -> Result<(), BuildError> {
        match &source.kind {
            ChunkKind::Leaf(leaf) => {
                let slice = inputs.next().expect("slice input");
                let width = inputs.next().expect("width input");
                self.store_chunk(*leaf, slice, width, k, dst)
            }
            ChunkKind::Zip(pair) => {
                let layout = self.cg.layout(source.item)?;
                for (part, field) in pair.iter().zip(&layout.fields) {
                    let at = self.ptr_at(dst, field.offset);
                    self.store_item(part, inputs, k, &at)?;
                }
                Ok(())
            }
            ChunkKind::Enumerate(xs) => {
                let layout = self.cg.layout(source.item)?;
                let base = inputs.next().expect("base input");
                let index = self.fresh_tmp();
                self.emit(format!("{index} = add i64 {base}, {k}"));
                let at = self.ptr_at(dst, layout.fields[0].offset);
                self.emit(format!("store i64 {index}, ptr {at}"));
                let item = self.ptr_at(dst, layout.fields[1].offset);
                self.store_item(xs, inputs, k, &item)
            }
        }
    }

    fn chunk_min(&mut self, a: &str, b: &str) -> String {
        let shorter = self.fresh_tmp();
        self.emit(format!("{shorter} = icmp ult i64 {a}, {b}"));
        let n = self.fresh_tmp();
        self.emit(format!("{n} = select i1 {shorter}, i64 {a}, i64 {b}"));
        n
    }

    /// Each leaf uses the same ordinal but its own width and short tail.
    /// k < count implies k * width < len; (k + 1) * width could overflow.
    fn store_chunk(
        &mut self,
        leaf: ChunkLeaf,
        slice: &str,
        width: &str,
        k: &str,
        dst: &str,
    ) -> Result<(), BuildError> {
        let TyKind::Slice(_, elem) = *self.cg.program.decls.types.kind(leaf.slice) else {
            return Err(BuildError::Internal("non-slice chunk item".into()));
        };
        let elem_ll = self.cg.llvm_ty(elem)?;
        let ll = self.cg.llvm_ty(leaf.slice)?;
        let base = self.fresh_tmp();
        self.emit(format!("{base} = extractvalue {ll} {slice}, 0"));
        let len = self.fresh_tmp();
        self.emit(format!("{len} = extractvalue {ll} {slice}, 1"));
        let at = self.fresh_tmp();
        self.emit(format!("{at} = mul i64 {k}, {width}"));
        let remaining = self.fresh_tmp();
        self.emit(format!("{remaining} = sub i64 {len}, {at}"));
        let n = self.chunk_min(&remaining, width);
        let data = self.fresh_tmp();
        self.emit(format!(
            "{data} = getelementptr {elem_ll}, ptr {base}, i64 {at}"
        ));
        let ptr = self.fresh_tmp();
        self.emit(format!(
            "{ptr} = insertvalue {ll} zeroinitializer, ptr {data}, 0"
        ));
        let value = self.fresh_tmp();
        self.emit(format!("{value} = insertvalue {ll} {ptr}, i64 {n}, 1"));
        self.emit(format!("store {ll} {value}, ptr {dst}"));
        Ok(())
    }

    /// Move the iterator's unconsumed slice and positive width into the
    /// synchronous dispatch record. ChunksMut holds a temporary optional:
    /// validate its discriminant before reading any part of the payload.
    fn prepare_leaf(
        &mut self,
        place: Place,
        source: ChunkLeaf,
        dst: &str,
        width_dst: &str,
    ) -> Result<String, BuildError> {
        let span = self.body.cfg.blocks[self.block_index].term_span;
        let mut src = place.clone().field(0, None);
        if source.optional_rest {
            let (tag, ll) = self.discriminant(&src)?;
            let missing = self.fresh_tmp();
            self.emit(format!("{missing} = icmp ne {ll} {tag}, 1"));
            self.guard(&missing, Trap::T09, b"missing remainder", span, &[])?;
            src = src.payload(1);
        }
        let (width, _) = self.value(&Operand::Place(place.field(1, None), PlaceUse::Copy))?;
        let invalid = self.fresh_tmp();
        self.emit(format!("{invalid} = icmp sle i64 {width}, 0"));
        self.guard(&invalid, Trap::T08, b"invalid chunk width", span, &[])?;

        let (value, ll) = self.value(&Operand::Place(src, PlaceUse::Move))?;
        self.emit(format!("store {ll} {value}, ptr {dst}"));
        self.emit(format!("store i64 {width}, ptr {width_dst}"));
        // b + (len - b) / width, with b=1 iff nonempty. Both empty
        // and maximal inputs are exact, including width=i64::MAX.
        let len = self.fresh_tmp();
        self.emit(format!("{len} = extractvalue {ll} {value}, 1"));
        let any = self.fresh_tmp();
        self.emit(format!("{any} = icmp ne i64 {len}, 0"));
        let bias = self.fresh_tmp();
        self.emit(format!("{bias} = zext i1 {any} to i64"));
        let tail = self.fresh_tmp();
        self.emit(format!("{tail} = sub i64 {len}, {bias}"));
        let q = self.fresh_tmp();
        self.emit(format!("{q} = udiv i64 {tail}, {width}"));
        let count = self.fresh_tmp();
        self.emit(format!("{count} = add i64 {q}, {bias}"));
        Ok(count)
    }

    /// The number of iterations of `lo..hi` or `lo..=hi` by `step`, as an `i64` in
    /// `0..=i64::MAX` (a range with more iterations than that cannot finish). The
    /// difference is taken in 64 bits after extending both ends the way the type is
    /// extended, so it is exact for every width; nothing here overflows, whatever the
    /// ends are, and an inclusive end equal to the maximum is the same as any other.
    fn par_for_count(
        &mut self,
        int: IntTy,
        ll: &str,
        lo: &str,
        hi: &str,
        step: &str,
        inclusive: bool,
    ) -> String {
        let signed = int.signed();
        let extend = |g: &mut Self, v: &str| -> String {
            if int.bits() == 64 {
                return v.to_string();
            }
            let out = g.fresh_tmp();
            let op = if signed { "sext" } else { "zext" };
            g.emit(format!("{out} = {op} {ll} {v} to i64"));
            out
        };
        let lo64 = extend(self, lo);
        let hi64 = extend(self, hi);
        let step64 = extend(self, step);
        let pred = match (inclusive, signed) {
            (false, true) => "sle",
            (false, false) => "ule",
            (true, true) => "slt",
            (true, false) => "ult",
        };
        let empty = self.fresh_tmp();
        self.emit(format!("{empty} = icmp {pred} {ll} {hi}, {lo}"));
        let diff = self.fresh_tmp();
        self.emit(format!("{diff} = sub i64 {hi64}, {lo64}"));
        let span = if inclusive {
            diff
        } else {
            let t = self.fresh_tmp();
            self.emit(format!("{t} = sub i64 {diff}, 1"));
            t
        };
        let q = self.fresh_tmp();
        self.emit(format!("{q} = udiv i64 {span}, {step64}"));
        let big = self.fresh_tmp();
        self.emit(format!("{big} = icmp uge i64 {q}, 9223372036854775807"));
        let q1 = self.fresh_tmp();
        self.emit(format!("{q1} = add i64 {q}, 1"));
        let capped = self.fresh_tmp();
        self.emit(format!(
            "{capped} = select i1 {big}, i64 9223372036854775807, i64 {q1}"
        ));
        let n = self.fresh_tmp();
        self.emit(format!("{n} = select i1 {empty}, i64 0, i64 {capped}"));
        n
    }

    /// Form the requested arguments for each index in `lo..hi`.
    fn generate_chunk(&mut self, plan: &ChunkPlan) -> Result<(), BuildError> {
        // Locals 0..3 hold the record and bounds. Additional locals
        // match the item function's parameters in order.
        const REC: usize = 0;
        const LO: usize = 1;
        const HI: usize = 2;
        const CAPTURES: usize = 3;
        let start = CAPTURES + usize::from(plan.env_ty.is_some());
        let item_local = plan.item_ty.map(|_| start);
        let index_local = plan
            .index_ty
            .map(|_| start + usize::from(plan.item_ty.is_some()));

        self.blocks = (0..5)
            .map(|i| OutBlock {
                label: format!("bb{i}"),
                lines: Vec::new(),
            })
            .collect();
        self.cur = 0;
        self.emit_locals()?;
        self.emit_params()?;
        let rec = self.fresh_tmp();
        self.emit(format!("{rec} = load ptr, ptr %l{REC}"));
        let layout = self.cg.layout(plan.rec_ty)?;
        if let Some(ty) = plan.env_ty {
            let tuple_ll = self.cg.llvm_ty(ty)?;
            let at = self.ptr_at(&rec, layout.fields[0].offset);
            let tuple = self.fresh_tmp();
            self.emit(format!("{tuple} = load {tuple_ll}, ptr {at}"));
            self.emit(format!("store {tuple_ll} {tuple}, ptr %l{CAPTURES}"));
        }
        // Load the iterator inputs once, outside the ordinal loop.
        let TyKind::Tuple(mut fields) = self.cg.program.decls.types.kind(plan.rec_ty).clone()
        else {
            unreachable!("parallel loop record is a tuple")
        };
        // Exclude the shared, mutable result from the ordinary input loads.
        let result = if let Some(ty) = plan.result_ty {
            assert_eq!(fields.pop(), Some(ty));
            let field = &layout.fields[fields.len()];
            let shared = self.ptr_at(&rec, field.offset);
            let slot = Place::local((self.body.cfg.locals.len() - 1) as Local);
            Some((shared, slot))
        } else {
            None
        };
        let mut inputs = Vec::new();
        for (i, ty) in fields.into_iter().enumerate().skip(1) {
            let ll = self.cg.llvm_ty(ty)?;
            let at = self.ptr_at(&rec, layout.fields[i].offset);
            let value = self.fresh_tmp();
            self.emit(format!("{value} = load {ll}, ptr {at}"));
            inputs.push(value);
        }
        if let ParIter::Slice { slice_ty, .. } = plan.iter {
            let ll = self.cg.llvm_ty(slice_ty)?;
            let data = self.fresh_tmp();
            self.emit(format!("{data} = extractvalue {ll} {}, 0", inputs[0]));
            inputs[0] = data;
        }
        let k_slot = self.alloca("i64", 8);
        let lo = self.fresh_tmp();
        self.emit(format!("{lo} = load i64, ptr %l{LO}"));
        self.emit(format!("store i64 {lo}, ptr {k_slot}"));
        self.emit("br label %bb1");

        // The loop head.
        self.cur = 1;
        let k = self.fresh_tmp();
        self.emit(format!("{k} = load i64, ptr {k_slot}"));
        let hi = self.fresh_tmp();
        self.emit(format!("{hi} = load i64, ptr %l{HI}"));
        let more = self.fresh_tmp();
        self.emit(format!("{more} = icmp slt i64 {k}, {hi}"));
        self.emit(format!("br i1 {more}, label %bb2, label %bb4"));

        // The body: the item, the index, the call.
        self.cur = 2;
        if let Some((shared, _)) = &result {
            // A zero read admits exactly this ordinal, even if another
            // worker claims failure before this callback starts.
            let tag = self.fresh_tmp();
            self.emit(format!(
                "{tag} = load atomic i8, ptr {shared} seq_cst, align 1"
            ));
            let stop = self.fresh_tmp();
            self.emit(format!("{stop} = icmp ne i8 {tag}, 0"));
            self.emit(format!("br i1 {stop}, label %bb4, label %admitted"));
            self.cur = self.new_block("admitted".into());
        }
        let k = self.fresh_tmp();
        self.emit(format!("{k} = load i64, ptr {k_slot}"));
        if let Some(local) = item_local {
            match &plan.iter {
                ParIter::Range { ty, int } => {
                    let (first, second) = (&inputs[0], &inputs[1]);
                    let ll = self.cg.llvm_ty(*ty)?;
                    let index = if int.bits() < 64 {
                        let t = self.fresh_tmp();
                        self.emit(format!("{t} = trunc i64 {k} to {ll}"));
                        t
                    } else {
                        k.clone()
                    };
                    let scaled = self.fresh_tmp();
                    self.emit(format!("{scaled} = mul {ll} {index}, {second}"));
                    let v = self.fresh_tmp();
                    self.emit(format!("{v} = add {ll} {first}, {scaled}"));
                    self.emit(format!("store {ll} {v}, ptr %l{local}"));
                }
                ParIter::Chunks(source) => {
                    let mut values = inputs.iter();
                    self.store_item(source, &mut values, &k, &format!("%l{local}"))?;
                    debug_assert!(values.next().is_none());
                }
                ParIter::Slice {
                    elem, exclusive, ..
                } => {
                    let first = &inputs[0];
                    let elem_ll = self.cg.llvm_ty(*elem)?;
                    let p = self.fresh_tmp();
                    self.emit(format!(
                        "{p} = getelementptr {elem_ll}, ptr {first}, i64 {k}"
                    ));
                    if *exclusive {
                        self.emit(format!("store ptr {p}, ptr %l{local}"));
                    } else {
                        let v = self.fresh_tmp();
                        self.emit(format!("{v} = load {elem_ll}, ptr {p}"));
                        self.emit(format!("store {elem_ll} {v}, ptr %l{local}"));
                    }
                }
            }
        }
        if let Some(local) = index_local {
            self.emit(format!("store i64 {k}, ptr %l{local}"));
        }
        let local = |i: usize| Operand::Place(Place::local(i as Local), PlaceUse::Copy);
        let mut args = Vec::new();
        args.extend(plan.env_ty.map(|_| local(CAPTURES)));
        args.extend(item_local.map(local));
        args.extend(index_local.map(local));
        let continuation = if result.is_some() {
            let block = self.blocks.len() as Block;
            self.new_block(self.label_of(block));
            block
        } else {
            3
        };
        self.call_direct_symbol(
            &plan.item_symbol,
            &plan.item_sig,
            &plan.item_subst,
            &args,
            result.as_ref().map(|(_, slot)| slot),
            continuation,
            false,
        )?;
        if let Some((shared, slot)) = result {
            self.cur = continuation as usize;
            self.claim_failure(&shared, &slot)?;
        }

        // The next index.
        self.cur = 3;
        let k = self.fresh_tmp();
        self.emit(format!("{k} = load i64, ptr {k_slot}"));
        let next = self.fresh_tmp();
        self.emit(format!("{next} = add i64 {k}, 1"));
        self.emit(format!("store i64 {next}, ptr {k_slot}"));
        self.emit("br label %bb1");

        self.cur = 4;
        self.emit("ret void");
        Ok(())
    }

    /// The callback (including deferred cleanup) has returned to its
    /// private reusable result slot. Only one failure can change the
    /// shared tag. Losing failures are Discard and never touch the payload.
    fn claim_failure(&mut self, shared: &str, slot: &Place) -> Result<(), BuildError> {
        let ty = self.place_type(slot)?;
        let layout = self.cg.layout(ty)?;
        let LayoutKind::Enum {
            tag_size: 1,
            payload_offset,
        } = layout.kind
        else {
            return Err(BuildError::Internal(
                "unexpected try_each result layout".into(),
            ));
        };
        let local = self.place_addr(slot)?;
        let tag = self.fresh_tmp();
        self.emit(format!("{tag} = load i8, ptr {local}"));
        let failed = self.fresh_tmp();
        self.emit(format!("{failed} = icmp ne i8 {tag}, 0"));
        self.emit(format!("br i1 {failed}, label %claim, label %bb3"));
        self.cur = self.new_block("claim".into());
        let claim = self.fresh_tmp();
        self.emit(format!(
            "{claim} = cmpxchg ptr {shared}, i8 0, i8 1 seq_cst seq_cst, align 1"
        ));
        if layout.size > payload_offset {
            let won = self.fresh_tmp();
            self.emit(format!("{won} = extractvalue {{ i8, i1 }} {claim}, 1"));
            self.emit(format!("br i1 {won}, label %winner, label %bb4"));
            self.cur = self.new_block("winner".into());
            let src = self.ptr_at(&local, payload_offset);
            let dst = self.ptr_at(shared, payload_offset);
            self.move_bytes(&src, &dst, layout.size - payload_offset);
        }
        self.emit("br label %bb4");
        Ok(())
    }
}
