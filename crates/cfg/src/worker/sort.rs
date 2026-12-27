//! Sort sites share the ordinary checked callback policy. Only the library's
//! audited partition, heapsort and smaller-side recursion run outside that walk.
use super::*;
use crate::instances::{is_structural_builtin, structural_element_keys, structural_method_key};

#[derive(Clone)]
pub struct SortPlan {
    pub by: bool,
    pub reason: WorkerReason,
}

impl WorkerBodies<'_> {
    pub fn sort(
        &self,
        decls: &mut Declarations,
        caller: &Cfg,
        block: &BlockData,
        subst: &Subst,
    ) -> Option<(SortPlan, BTreeSet<WorkerInstance>)> {
        let Terminator::Call {
            target: CallTarget::Fn { fn_ref, .. },
            args,
            ..
        } = &block.term
        else {
            return None;
        };
        let by = Some(fn_ref.def) == self.sort_by;
        if !by && Some(fn_ref.def) != self.sort {
            return None;
        }
        let mut check = self.check(decls);
        // Do not classify the ordinary sort -> sort_by forwarding body.
        if !check.user_code(caller.key.owner) {
            return None;
        }
        check.mode = Mode::Sort;
        // Reserve 80 KiB in addition to the usual 16 KiB for the wrapper:
        // under 63 live intro_sort frames, plus one partition or heap repair.
        check.left -= 80 * 1024 / 128;
        let result = check.sort_site(caller, block, subst, &fn_ref.args, args, by);
        if let Err(reason) = result {
            check.reject(reason);
        }
        let reason = check.decision.reason;
        if reason != WorkerReason::Compute {
            check.helpers.clear();
        }
        Some((SortPlan { by, reason }, check.helpers))
    }
}

impl CheckBody<'_> {
    fn sort_site(
        &mut self,
        caller: &Cfg,
        block: &BlockData,
        subst: &Subst,
        types: &[GenericArg],
        args: &[Operand],
        by: bool,
    ) -> Result<(), WorkerReason> {
        use WorkerReason::*;
        let owner = caller.key.owner;
        if self.decls.fn_sig(owner).is_some_and(|s| s.mods.unsafe_) {
            return Err(UnsafeOrForeign);
        }
        if !self
            .decls
            .generics_of(owner)
            .iter()
            .all(|g| subst.get(g.def).is_some())
            || !subst.map.values().all(|a| concrete(self.decls, a))
        {
            return Err(Generic);
        }
        self.subst = subst.clone();
        let ([GenericArg::Ty(ty), rest @ ..], [Operand::Place(p, _), callbacks @ ..]) =
            (types, args)
        else {
            return Err(Abi);
        };
        let ty = self.resolve(*ty);
        let input = self.resolve(caller.local(p.root().ok_or(Abi)?).ty);
        if !p.proj.is_empty() || *self.decls.types.kind(input) != TyKind::Slice(Mutability::Mut, ty)
        {
            return Err(Abi);
        }
        let layout = self.decls.layout_of(ty).map_err(|_| UnsupportedData)?;
        if !(1..=256).contains(&layout.size)
            || layout.align > 8
            || !self.decls.props(ty).send.is_yes()
            || self.shape(ty, MAX_PARTS, Shape::Local).is_none()
        {
            return Err(UnsupportedData);
        }
        match (by, rest, callbacks) {
            (true, [GenericArg::Ty(f)], [op]) => {
                let callback = self.resolve(*f);
                self.check_callback(caller, block, op, callback, ty, None)?;
            }
            (false, [], []) => self.check_ord(ty)?,
            _ => return Err(Abi),
        }
        Ok(())
    }

    // The only trusted library Ord is the owned heap string's byte order.
    // Its two byte views and builtin unsigned slice comparison do no
    // allocation, reference counting or allocator callbacks.
    pub(super) fn heap_string(&self, ty: TypeId) -> bool {
        let sema = self.workers.sema;
        let named = |module: &str, name: &str| {
            sema.module(*sema.module_paths.get(module)?)
                .types
                .get(name)
                .copied()
        };
        let TyKind::Adt(def, args) = self.decls.types.kind(ty) else {
            return false;
        };
        let [GenericArg::Ty(a)] = args.as_slice() else {
            return false;
        };
        Some(*def) == named("std.str", "Str")
            && matches!(self.decls.types.kind(*a), TyKind::Adt(d, args) if Some(*d) == named("std.mem", "Heap") && args.is_empty())
    }

    pub(super) fn check_ord(&mut self, ty: TypeId) -> Result<(), WorkerReason> {
        use WorkerReason::*;
        let sema = self.workers.sema;
        let ord = self.decls.builtins.ord.ok_or(Unavailable)?;
        self.shape(ty, MAX_PARTS, Shape::Local)
            .ok_or(UnsupportedData)?;
        // A generated tuple, slice or array comparison may invoke a user
        // method. Inspect those exact instances, including their helpers.
        let keys = if is_structural_builtin(self.decls, ty, ord) {
            structural_element_keys(self.decls, sema, ord, ty)
        } else {
            vec![structural_method_key(sema, self.decls, ord, ty).ok_or(Unavailable)?]
        };
        for key in keys {
            let mut sig = self.decls.fn_sig(key.owner).cloned().ok_or(Unavailable)?;
            if sig.mods.unsafe_ || sig.abi.is_some() || sig.mods.export {
                return Err(UnsafeOrForeign);
            }
            if !key.subst.map.values().all(|a| concrete(self.decls, a)) {
                return Err(Generic);
            }
            for p in &mut sig.params {
                p.ty = self.decls.instantiate(p.ty, &key.subst);
            }
            if let [a, b] = sig.params.as_slice()
                && a.ty == b.ty
                && let TyKind::Ref(Mutability::Shared, t) = self.decls.types.kind(a.ty)
                && self.heap_string(*t)
                && Some(&sema.def(key.owner).module) == sema.module_paths.get("std.str")
            {
                continue;
            }
            let old = std::mem::replace(&mut self.subst, key.subst);
            self.function(key.owner, &sig);
            self.subst = old;
        }
        Ok(())
    }
}
