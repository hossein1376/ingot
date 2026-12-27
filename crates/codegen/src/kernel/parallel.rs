//! A synchronous exec.par submission. The caller packs a single read-only
//! record. Each callback sees the original buffers and an absolute subrange;
//! it writes only its own output elements and (for reduce) its own slot.

use super::*;

impl FnGen<'_, '_> {
    fn par_value(&mut self, expr: impl fmt::Display) -> String {
        let v = self.fresh_tmp();
        self.emit(format!("{v} = {expr}"));
        v
    }

    pub(super) fn dispatch_par(&mut self, plan: &KernelPlan<'_>) -> Result<(), BuildError> {
        // T16 has already established 0 <= lo <= hi <= INT32_MAX.
        let lo = self.index_i64(plan.lo)?;
        let hi = self.index_i64(plan.hi)?;
        let entry = self.blocks[self.cur].label.clone();
        let submit = self.fresh_label("par.submit");
        let done = self.fresh_label("par.done");
        let n = self.par_value(format!("sub i64 {hi}, {lo}"));
        let empty = self.par_value(format!("icmp eq i64 {n}, 0"));
        self.emit(format!("br i1 {empty}, label %{done}, label %{submit}"));
        self.cur = self.new_block(submit);

        // At most 1024 chunks. Round the grain up to a multiple of four
        // so that only the last chunk can have a partial SIMD batch.
        let rounded = self.par_value(format!("add i64 {n}, 1023"));
        let required = self.par_value(format!("lshr i64 {rounded}, 10"));
        let small = self.par_value(format!("icmp ult i64 {required}, 256"));
        let minimum = self.par_value(format!("select i1 {small}, i64 256, i64 {required}"));
        let padded = self.par_value(format!("add i64 {minimum}, 3"));
        let grain = self.par_value(format!("and i64 {padded}, -4"));
        let last = self.par_value(format!("sub i64 {n}, 1"));
        let last_id = self.par_value(format!("udiv i64 {last}, {grain}"));
        let count = self.par_value(format!("add i64 {last_id}, 1"));

        // All dispatches in one function share the same partial storage:
        // the barrier ends every use before another submission can start.
        let mut fields = vec![lo, hi, grain];
        let mut types = vec!["i64".to_string(); 3];
        if let Some(r) = &plan.reduction {
            let layout = self.cg.layout(r.ty)?;
            if layout.size > 32 || layout.align > 32 {
                return self.cg.ni("kernel reduction larger than 32 bytes");
            }
            self.par_stride = self.par_stride.max(8).max(layout.size).max(layout.align);
            fields.push("%par.partials".into());
            types.push("ptr".into());
        }
        // Kernel signatures are monomorphic. Use their types to keep
        // the callback and its record identical across all dispatch sites.
        for (&ty, op) in plan.params.iter().zip(&plan.args) {
            let (value, ll) = self.value(op)?;
            let expected = self.cg.llvm_ty(ty)?;
            if ll != expected {
                return self
                    .cg
                    .ni("kernel argument requires a representation change");
            }
            fields.push(value);
            types.push(ll);
        }
        let record = format!("{{ {} }}", types.join(", "));
        // The record can include vector uniforms which require more
        // alignment than the pointer and index fields.
        let mut align = 8;
        for &ty in &plan.params {
            align = align.max(self.cg.layout(ty)?.align);
        }
        let ctx = self.alloca(&record, align);
        for (i, (value, ty)) in fields.iter().zip(&types).enumerate() {
            let ptr = self.par_value(format!("getelementptr {record}, ptr {ctx}, i32 0, i32 {i}"));
            self.emit(format!("store {ty} {value}, ptr {ptr}"));
        }

        let symbol = format!("{}.par_chunk", self.cg.symbol_for_key(&plan.kernel));
        let ptr = self.cg.u8_ptr_ty();
        let i64_ty = self.cg.program.decls.types.intern(TyKind::Int(IntTy::I64));
        let cfg = self.cg.synthetic_cfg(
            plan.kernel.owner,
            self.body.cfg.file,
            symbol.clone(),
            vec![ptr, i64_ty],
            2,
        );
        self.cg.emit_synthetic(symbol.clone(), cfg, |g| {
            g.kernel_chunk(plan, &record, &types)
        })?;
        let runtime = self.cg.runtime_helper("kernel_chunks")?;
        if self.profiling() {
            let span = self.body.cfg.blocks[self.block_index].term_span;
            self.hit(crate::profile::Event::KernelSubmission, span, "1")?;
        }
        self.emit(format!(
            "call void {runtime}(ptr {ctx}, i64 {count}, ptr {})",
            global_ref(&symbol)
        ));

        let folded = plan
            .reduction
            .as_ref()
            .map(|r| self.fold_partials(r, &count));
        let back = self.blocks[self.cur].label.clone();
        self.emit(format!("br label %{done}"));
        self.cur = self.new_block(done);
        if let (Some(r), Some(dest), Some(value)) = (&plan.reduction, plan.dest, folded) {
            let result = self.par_value(format!(
                "phi {} [ {}, %{entry} ], [ {value}, %{back} ]",
                r.ll, r.identity
            ));
            let addr = self.place_addr(dest)?;
            self.emit(format!("store {} {result}, ptr {addr}", r.ll));
        }
        self.emit(format!("br label %{}", self.label_of(plan.next)));
        Ok(())
    }

    /// The worker ABI is fn(ctx: *mut u8, chunk: i64). The range and
    /// original argument values are immutable throughout publication.
    fn kernel_chunk(
        &mut self,
        plan: &KernelPlan<'_>,
        record: &str,
        types: &[String],
    ) -> Result<(), BuildError> {
        self.new_block("entry".into());
        let ctx = self.par_value(format!("load {record}, ptr %arg0"));
        let lo = self.par_value(format!("extractvalue {record} {ctx}, 0"));
        let hi = self.par_value(format!("extractvalue {record} {ctx}, 1"));
        let grain = self.par_value(format!("extractvalue {record} {ctx}, 2"));
        let offset = self.par_value(format!("mul i64 %arg1, {grain}"));
        let start = self.par_value(format!("add i64 {lo}, {offset}"));
        let bound = self.par_value(format!("add i64 {start}, {grain}"));
        let end = self.numeric_intrinsic("llvm.umin.i64", "i64", "i64", &[&hi, &bound]);
        let first_arg = if plan.reduction.is_some() { 4 } else { 3 };
        let mut args = Vec::new();
        for (i, ty) in types.iter().enumerate().skip(first_arg) {
            let value = self.par_value(format!("extractvalue {record} {ctx}, {i}"));
            args.push((value, ty.clone()));
        }
        let value = self.simd_range(plan, start, end, args)?;
        if let (Some(r), Some(value)) = (&plan.reduction, value) {
            let ptr = self.par_value(format!("extractvalue {record} {ctx}, 3"));
            let at = self.par_value(format!("getelementptr {}, ptr {ptr}, i64 %arg1", r.ll));
            self.emit(format!("store {} {value}, ptr {at}", r.ll));
        }
        self.emit("ret void");
        Ok(())
    }

    /// Fold in ascending chunk order, regardless of who claimed each
    /// chunk. Seeding with slot 0 preserves -0 and all-NaN reductions.
    fn fold_partials(&mut self, r: &Reduction, count: &str) -> String {
        let ll = &r.ll;
        let entry = self.blocks[self.cur].label.clone();
        let head = self.fresh_label("par.fold");
        let body = self.fresh_label("par.combine");
        let exit = self.fresh_label("par.exit");
        let i = self.fresh_tmp();
        let acc = self.fresh_tmp();
        let first = self.par_value(format!("load {ll}, ptr %par.partials"));
        self.emit(format!("br label %{head}"));
        let header = self.new_block(head.clone());
        self.cur = self.new_block(body.clone());
        let ptr = self.par_value(format!("getelementptr {ll}, ptr %par.partials, i64 {i}"));
        let v = self.par_value(format!("load {ll}, ptr {ptr}"));
        let combined = r.apply(self, &acc, &v, None);
        let next = self.par_value(format!("add i64 {i}, 1"));
        self.emit(format!("br label %{head}"));
        self.cur = header;
        self.emit(format!(
            "{i} = phi i64 [ 1, %{entry} ], [ {next}, %{body} ]"
        ));
        self.emit(format!(
            "{acc} = phi {ll} [ {first}, %{entry} ], [ {combined}, %{body} ]"
        ));
        let more = self.par_value(format!("icmp ult i64 {i}, {count}"));
        self.emit(format!("br i1 {more}, label %{body}, label %{exit}"));
        self.cur = self.new_block(exit);
        acc
    }
}
