//! Interfaces and impls: matching a type against an impl's target, the per-type tables
//! that method lookup (pipeline section 4.4) reads in phase 7, and the question "does
//! this type satisfy this bound".

use crate::defs::DefId;
use crate::sigs::*;
use crate::ty::*;
use std::collections::{BTreeMap, BTreeSet};

/// An impl that applies to a type, with the arguments of the impl's own generic
/// parameters that make it apply.
#[derive(Clone, Debug)]
pub struct ImplMatch {
    pub impl_def: DefId,
    pub subst: Subst,
}

/// Where the function a method call resolves to comes from.
#[derive(Clone, Debug)]
pub enum MethodSource {
    /// `impl T { ... }`.
    Inherent(ImplMatch),
    /// `impl I for T { ... }`, written in a program. The function is the impl's own, or
    /// the interface's when the impl leaves out a function that has a default body.
    Impl {
        interface: DefId,
        args: Vec<GenericArg>,
        matched: ImplMatch,
    },
    /// The language's own implementation of a built-in interface for a built-in type
    /// (specification section 4.4: integers, `bool`, raw pointers and payload-free
    /// enums implement `Eq`, `Ord` and `Hash`, floats `Eq` and `Ord`, scalars, vectors
    /// and `[]u8` `Format`). The function is the one the interface declares; it has no
    /// body, and code generation supplies the implementation.
    Builtin { interface: DefId },
    /// A bound of a type parameter: the call is resolved when the generic is
    /// instantiated.
    Bound {
        interface: DefId,
        args: Vec<GenericArg>,
    },
}

/// A function that `value.name(...)` can mean for a receiver of a given type.
#[derive(Clone, Debug)]
pub struct MethodCandidate {
    pub method: DefId,
    pub source: MethodSource,
}

impl Declarations {
    pub fn head_of(&self, ty: TypeId) -> Head {
        match self.types.kind(ty) {
            TyKind::Int(i) => Head::Int(*i),
            TyKind::Float(f) => Head::Float(f.bits()),
            TyKind::Bool => Head::Bool,
            TyKind::Void => Head::Void,
            TyKind::Never => Head::Never,
            TyKind::Array(..) => Head::Array,
            TyKind::Tuple(ts) => Head::Tuple(ts.len()),
            TyKind::Adt(d, _) => Head::Adt(*d),
            TyKind::Optional(_) => Head::Optional,
            TyKind::Result(..) => Head::Result,
            TyKind::Ref(m, _) => Head::Ref(*m == Mutability::Mut),
            TyKind::Slice(m, _) => Head::Slice(*m == Mutability::Mut),
            TyKind::RawPtr(m, _) => Head::RawPtr(*m == Mutability::Mut),
            TyKind::FnPtr(_) => Head::FnPtr,
            TyKind::Dyn(_, d, _) => Head::Dyn(*d),
            TyKind::DynFn(..) => Head::DynFn,
            TyKind::Vector(..) => Head::Vector,
            TyKind::Mask(_) => Head::Mask,
            TyKind::Param(_) | TyKind::Projection(..) | TyKind::Closure(..) | TyKind::Poison => {
                Head::Other
            }
        }
    }

    /// Put a usable impl into the tables.
    pub fn register_impl(&mut self, def: DefId) {
        let Some(sig) = self.impl_sig(def).cloned() else {
            return;
        };
        if sig.poisoned {
            return;
        }
        let head = self.head_of(sig.target);
        self.impls.all.push(def);
        match &sig.of {
            ImplOf::Inherent => self.impls.inherent.entry(head).or_default().push(def),
            ImplOf::Interface(i, _) => {
                self.impls.by_interface.entry(*i).or_default().push(def);
                self.impls.by_head.entry(head).or_default().push(def);
            }
            // Only an `unsafe impl` states a property directly (section 20). `impl Send`
            // without `unsafe` is E1303, reported with the other `unsafe` rules; it
            // grants nothing.
            ImplOf::Prop(p) => {
                if sig.unsafe_ {
                    self.impls.props.entry((*p, head)).or_default().push(def);
                }
            }
        }
    }

    // ---------------------------------------------------------------- matching

    /// Match `pattern` (which may mention the `binders`) against the type `ty`,
    /// extending `s`. One-way: `ty` is never changed.
    pub fn match_ty(&self, pattern: TypeId, ty: TypeId, binders: &[DefId], s: &mut Subst) -> bool {
        let pk = self.types.kind(pattern);
        if let TyKind::Param(p) = pk
            && binders.contains(p)
        {
            return match s.get(*p) {
                Some(GenericArg::Ty(bound)) => *bound == ty,
                Some(_) => false,
                None => {
                    s.insert(*p, GenericArg::Ty(ty));
                    true
                }
            };
        }
        let tk = self.types.kind(ty);
        match (pk, tk) {
            (TyKind::Array(a, n), TyKind::Array(b, m)) => {
                self.match_ty(*a, *b, binders, s) && self.match_const(*n, *m, binders, s)
            }
            (TyKind::Tuple(a), TyKind::Tuple(b)) if a.len() == b.len() => a
                .iter()
                .zip(b)
                .all(|(x, y)| self.match_ty(*x, *y, binders, s)),
            (TyKind::Adt(d, a), TyKind::Adt(e, b)) if d == e => self.match_args(a, b, binders, s),
            (TyKind::Dyn(m, d, a), TyKind::Dyn(n, e, b)) if d == e && m == n => {
                self.match_args(a, b, binders, s)
            }
            (TyKind::Optional(a), TyKind::Optional(b)) => self.match_ty(*a, *b, binders, s),
            (TyKind::Result(a, b), TyKind::Result(c, d)) => {
                self.match_ty(*a, *c, binders, s) && self.match_ty(*b, *d, binders, s)
            }
            (TyKind::Ref(m, a), TyKind::Ref(n, b))
            | (TyKind::Slice(m, a), TyKind::Slice(n, b))
            | (TyKind::RawPtr(m, a), TyKind::RawPtr(n, b))
                if m == n =>
            {
                self.match_ty(*a, *b, binders, s)
            }
            (TyKind::FnPtr(a), TyKind::FnPtr(b)) => self.match_sig(a, b, binders, s),
            (TyKind::DynFn(m, k, a), TyKind::DynFn(n, l, b)) if m == n && k == l => {
                self.match_sig(a, b, binders, s)
            }
            (TyKind::Projection(a, d), TyKind::Projection(b, e)) if d == e => {
                self.match_ty(*a, *b, binders, s)
            }
            // Equal types are walked like any others and not short-circuited, so a
            // binder inside them is still bound (to itself: a call inside a generic body
            // passes `&W[T]` where `&W[T]` is expected, and `T` must come out as `T`).
            _ => pattern == ty,
        }
    }

    fn match_sig(&self, a: &FnPtrSig, b: &FnPtrSig, binders: &[DefId], s: &mut Subst) -> bool {
        a.ext == b.ext
            && a.params.len() == b.params.len()
            && a.params
                .iter()
                .zip(&b.params)
                .all(|(x, y)| self.match_ty(*x, *y, binders, s))
            && self.match_ty(a.ret, b.ret, binders, s)
            && match (a.error, b.error) {
                (None, None) => true,
                (Some(x), Some(y)) => self.match_ty(x, y, binders, s),
                _ => false,
            }
    }

    fn match_const(
        &self,
        pattern: ConstArg,
        c: ConstArg,
        binders: &[DefId],
        s: &mut Subst,
    ) -> bool {
        if let ConstArg::Param(p) = pattern
            && binders.contains(&p)
        {
            return match s.get(p) {
                Some(GenericArg::Const(bound)) => *bound == c,
                Some(_) => false,
                None => {
                    s.insert(p, GenericArg::Const(c));
                    true
                }
            };
        }
        pattern == c
    }

    pub fn match_args(
        &self,
        a: &[GenericArg],
        b: &[GenericArg],
        binders: &[DefId],
        s: &mut Subst,
    ) -> bool {
        a.len() == b.len()
            && a.iter().zip(b).all(|(x, y)| match (x, y) {
                (GenericArg::Ty(x), GenericArg::Ty(y)) => self.match_ty(*x, *y, binders, s),
                (GenericArg::Const(x), GenericArg::Const(y)) => {
                    self.match_const(*x, *y, binders, s)
                }
                _ => false,
            })
    }

    // ---------------------------------------------------------------- unification

    /// Whether some type is matched by both `a` and `b`, where the parameters in
    /// `vars` are variables on either side (the overlap test of E0507).
    pub fn unifiable_args(
        &self,
        a: &[GenericArg],
        b: &[GenericArg],
        vars: &BTreeSet<DefId>,
    ) -> bool {
        let mut u = Unifier {
            decls: self,
            vars,
            ty: BTreeMap::new(),
            cn: BTreeMap::new(),
        };
        u.args(a, b, 0)
    }
}

struct Unifier<'a> {
    decls: &'a Declarations,
    vars: &'a BTreeSet<DefId>,
    ty: BTreeMap<DefId, TypeId>,
    cn: BTreeMap<DefId, ConstArg>,
}

const UNIFY_DEPTH: u32 = 64;

impl Unifier<'_> {
    fn walk(&self, mut t: TypeId) -> TypeId {
        for _ in 0..UNIFY_DEPTH {
            match self.decls.types.kind(t) {
                TyKind::Param(p) if self.vars.contains(p) => match self.ty.get(p) {
                    Some(next) => t = *next,
                    None => return t,
                },
                _ => return t,
            }
        }
        t
    }

    fn walk_const(&self, mut c: ConstArg) -> ConstArg {
        for _ in 0..UNIFY_DEPTH {
            match c {
                ConstArg::Param(p) if self.vars.contains(&p) => match self.cn.get(&p) {
                    Some(next) => c = *next,
                    None => return c,
                },
                _ => return c,
            }
        }
        c
    }

    fn occurs(&self, var: DefId, t: TypeId, depth: u32) -> bool {
        if depth > UNIFY_DEPTH {
            return true;
        }
        let t = self.walk(t);
        if let TyKind::Param(p) = self.decls.types.kind(t)
            && *p == var
        {
            return true;
        }
        self.decls
            .types
            .children(t)
            .into_iter()
            .any(|c| self.occurs(var, c, depth + 1))
    }

    fn args(&mut self, a: &[GenericArg], b: &[GenericArg], depth: u32) -> bool {
        a.len() == b.len()
            && a.iter().zip(b).all(|(x, y)| match (x, y) {
                (GenericArg::Ty(x), GenericArg::Ty(y)) => self.unify(*x, *y, depth),
                (GenericArg::Const(x), GenericArg::Const(y)) => self.unify_const(*x, *y),
                _ => false,
            })
    }

    fn unify_const(&mut self, a: ConstArg, b: ConstArg) -> bool {
        let a = self.walk_const(a);
        let b = self.walk_const(b);
        if a == b {
            return true;
        }
        match (a, b) {
            (ConstArg::Param(p), c) if self.vars.contains(&p) => {
                self.cn.insert(p, c);
                true
            }
            (c, ConstArg::Param(p)) if self.vars.contains(&p) => {
                self.cn.insert(p, c);
                true
            }
            _ => false,
        }
    }

    fn unify(&mut self, a: TypeId, b: TypeId, depth: u32) -> bool {
        if depth > UNIFY_DEPTH {
            return false;
        }
        let a = self.walk(a);
        let b = self.walk(b);
        if a == b {
            return true;
        }
        let (ak, bk) = (
            self.decls.types.kind(a).clone(),
            self.decls.types.kind(b).clone(),
        );
        if let TyKind::Param(p) = ak
            && self.vars.contains(&p)
        {
            if self.occurs(p, b, depth) {
                return false;
            }
            self.ty.insert(p, b);
            return true;
        }
        if let TyKind::Param(p) = bk
            && self.vars.contains(&p)
        {
            if self.occurs(p, a, depth) {
                return false;
            }
            self.ty.insert(p, a);
            return true;
        }
        let d = depth + 1;
        match (ak, bk) {
            (TyKind::Array(x, n), TyKind::Array(y, m)) => {
                self.unify(x, y, d) && self.unify_const(n, m)
            }
            (TyKind::Tuple(x), TyKind::Tuple(y)) if x.len() == y.len() => {
                x.iter().zip(&y).all(|(p, q)| self.unify(*p, *q, d))
            }
            (TyKind::Adt(e, x), TyKind::Adt(f, y)) if e == f => self.args(&x, &y, d),
            (TyKind::Dyn(m, e, x), TyKind::Dyn(n, f, y)) if e == f && m == n => {
                self.args(&x, &y, d)
            }
            (TyKind::Optional(x), TyKind::Optional(y)) => self.unify(x, y, d),
            (TyKind::Result(x1, x2), TyKind::Result(y1, y2)) => {
                self.unify(x1, y1, d) && self.unify(x2, y2, d)
            }
            (TyKind::Ref(m, x), TyKind::Ref(n, y))
            | (TyKind::Slice(m, x), TyKind::Slice(n, y))
            | (TyKind::RawPtr(m, x), TyKind::RawPtr(n, y))
                if m == n =>
            {
                self.unify(x, y, d)
            }
            (TyKind::FnPtr(x), TyKind::FnPtr(y)) => self.sig(&x, &y, d),
            (TyKind::DynFn(m, k, x), TyKind::DynFn(n, l, y)) if m == n && k == l => {
                self.sig(&x, &y, d)
            }
            (TyKind::Projection(x, e), TyKind::Projection(y, f)) if e == f => self.unify(x, y, d),
            _ => false,
        }
    }

    fn sig(&mut self, a: &FnPtrSig, b: &FnPtrSig, d: u32) -> bool {
        a.ext == b.ext
            && a.params.len() == b.params.len()
            && a.params
                .iter()
                .zip(&b.params)
                .all(|(x, y)| self.unify(*x, *y, d))
            && self.unify(a.ret, b.ret, d)
            && match (a.error, b.error) {
                (None, None) => true,
                (Some(x), Some(y)) => self.unify(x, y, d),
                _ => false,
            }
    }
}

// ------------------------------------------------------------------- queries

impl Declarations {
    /// The impls (inherent) that apply to `ty`, with the substitution for each impl's
    /// generics. Their bounds are not checked.
    pub fn inherent_impls(&self, ty: TypeId) -> Vec<ImplMatch> {
        let head = self.head_of(ty);
        let mut out = Vec::new();
        if head == Head::Other {
            return out;
        }
        for &i in self.impls.inherent.get(&head).into_iter().flatten() {
            if let Some(m) = self.match_impl(i, ty) {
                out.push(m);
            }
        }
        out
    }

    /// Every interface impl that applies to `ty`: (interface, its arguments, match).
    pub fn interface_impls(&mut self, ty: TypeId) -> Vec<(DefId, Vec<GenericArg>, ImplMatch)> {
        let head = self.head_of(ty);
        let mut out = Vec::new();
        if head == Head::Other {
            return out;
        }
        let candidates: Vec<DefId> = self.impls.by_head.get(&head).cloned().unwrap_or_default();
        for i in candidates {
            let Some(m) = self.match_impl(i, ty) else {
                continue;
            };
            let Some(ImplOf::Interface(iface, args)) = self.impl_sig(i).map(|s| s.of.clone())
            else {
                continue;
            };
            let args = args
                .iter()
                .map(|a| self.types.subst_arg(a, &m.subst))
                .collect();
            out.push((iface, args, m));
        }
        out
    }

    /// Match the target of impl `i` against `ty`.
    pub fn match_impl(&self, i: DefId, ty: TypeId) -> Option<ImplMatch> {
        let sig = self.impl_sig(i)?;
        let binders: Vec<DefId> = self.generics_of(i).iter().map(|g| g.def).collect();
        let mut subst = Subst::new();
        if self.match_ty(sig.target, ty, &binders, &mut subst) {
            Some(ImplMatch { impl_def: i, subst })
        } else {
            None
        }
    }

    /// Whether the generics of impl `m` are satisfied by its match.
    pub fn impl_bounds_hold(&mut self, m: &ImplMatch) -> Tri {
        let generics: Vec<GenericSig> = self.generics_of(m.impl_def).to_vec();
        // A conditional impl cannot be the proof of its own premise.
        // Record only projected obligations, which can reintroduce the
        // complete receiver even when the impl target is a wrapper.
        let projected = generics.iter().any(|g| !g.projections.is_empty());
        if projected {
            if self.active_impls.len() >= 64
                || self
                    .active_impls
                    .iter()
                    .any(|(d, s)| *d == m.impl_def && s == &m.subst)
            {
                return Tri::No;
            }
            self.active_impls.push((m.impl_def, m.subst.clone()));
        }
        let mut result = Tri::Yes;
        for g in &generics {
            let Some(arg) = m.subst.get(g.def).cloned() else {
                // A parameter the target does not mention is not decided by matching.
                continue;
            };
            let GenericArg::Ty(ty) = arg else {
                continue;
            };
            for (assoc, b, _) in g.requirements() {
                let ty = self.bound_subject(ty, assoc);
                let b = self.subst_bound(b, &m.subst);
                result = result.and(self.satisfies(ty, &b));
            }
        }
        if projected {
            self.active_impls.pop();
        }
        result
    }

    pub fn subst_bound(&mut self, b: &Bound, s: &Subst) -> Bound {
        match b {
            Bound::Prop(_) | Bound::Poison => b.clone(),
            Bound::Fn(k, sig) => Bound::Fn(*k, self.subst_sig(sig, s)),
            Bound::Interface(d, args) => Bound::Interface(
                *d,
                args.iter()
                    .map(|a| match a {
                        GenericArg::Ty(t) => GenericArg::Ty(self.instantiate(*t, s)),
                        _ => self.types.subst_arg(a, s),
                    })
                    .collect(),
            ),
        }
    }

    pub fn subst_sig(&mut self, sig: &FnPtrSig, s: &Subst) -> FnPtrSig {
        // Both callback inference and bound checking compare these types
        // directly. Substitution may have made S.Item concrete.
        FnPtrSig {
            ext: sig.ext,
            params: sig.params.iter().map(|t| self.instantiate(*t, s)).collect(),
            ret: self.instantiate(sig.ret, s),
            error: sig.error.map(|t| self.instantiate(t, s)),
        }
    }

    /// `subst`, fold `@sizeof`/`@alignof` once their type is concrete, then replace
    /// the projections that the impls can now decide.
    pub fn instantiate(&mut self, ty: TypeId, s: &Subst) -> TypeId {
        let t = self.types.subst(ty, s);
        let t = self.fold_layout_exprs(t);
        self.normalize(t)
    }

    /// Fold `@sizeof`/`@alignof` nodes in a type once they have no parameters.
    pub(crate) fn fold_layout_exprs(&mut self, ty: TypeId) -> TypeId {
        let kind = self.types.kind(ty).clone();
        let rebuilt = match kind {
            TyKind::Array(elem, len) => {
                TyKind::Array(self.fold_layout_exprs(elem), self.fold_layout_const(len))
            }
            TyKind::Tuple(ts) => {
                TyKind::Tuple(ts.into_iter().map(|t| self.fold_layout_exprs(t)).collect())
            }
            TyKind::Adt(d, args) => TyKind::Adt(d, self.fold_layout_args(args)),
            TyKind::Dyn(m, d, args) => TyKind::Dyn(m, d, self.fold_layout_args(args)),
            TyKind::Closure(d, i, args) => TyKind::Closure(d, i, self.fold_layout_args(args)),
            TyKind::Optional(t) => TyKind::Optional(self.fold_layout_exprs(t)),
            TyKind::Result(a, b) => {
                TyKind::Result(self.fold_layout_exprs(a), self.fold_layout_exprs(b))
            }
            TyKind::Ref(m, t) => TyKind::Ref(m, self.fold_layout_exprs(t)),
            TyKind::Slice(m, t) => TyKind::Slice(m, self.fold_layout_exprs(t)),
            TyKind::RawPtr(m, t) => TyKind::RawPtr(m, self.fold_layout_exprs(t)),
            TyKind::FnPtr(sig) => TyKind::FnPtr(self.fold_layout_sig(sig)),
            TyKind::DynFn(m, k, sig) => TyKind::DynFn(m, k, self.fold_layout_sig(sig)),
            TyKind::Projection(t, d) => TyKind::Projection(self.fold_layout_exprs(t), d),
            other => other,
        };
        self.types.intern(rebuilt)
    }

    /// Evaluate a constant expression once its layout queries are concrete.
    /// Preserve the expression if it cannot yet be evaluated.
    pub fn fold_layout_const(&mut self, c: ConstArg) -> ConstArg {
        if let ConstArg::Expr(id) = c
            && let Some(v) = self.eval_layout_expr(id)
        {
            return ConstArg::Value(v);
        }
        c
    }

    fn fold_layout_args(&mut self, args: Vec<GenericArg>) -> Vec<GenericArg> {
        args.into_iter()
            .map(|a| match a {
                GenericArg::Ty(t) => GenericArg::Ty(self.fold_layout_exprs(t)),
                GenericArg::Const(c) => GenericArg::Const(self.fold_layout_const(c)),
            })
            .collect()
    }

    fn fold_layout_sig(&mut self, sig: FnPtrSig) -> FnPtrSig {
        FnPtrSig {
            ext: sig.ext,
            params: sig
                .params
                .into_iter()
                .map(|t| self.fold_layout_exprs(t))
                .collect(),
            ret: self.fold_layout_exprs(sig.ret),
            error: sig.error.map(|t| self.fold_layout_exprs(t)),
        }
    }

    fn eval_layout_expr(&mut self, id: ConstExprId) -> Option<ConstValue> {
        match self.types.const_expr(id).clone() {
            ConstExpr::Int { ty, value } => Some(ConstValue::Int { ty, value }),
            ConstExpr::Bool(b) => Some(ConstValue::Bool(b)),
            ConstExpr::Param(_) => None,
            ConstExpr::Layout { query, ty } => {
                let ty = self.fold_layout_exprs(ty);
                let layout = self.layout_of(ty).ok()?;
                Some(ConstValue::Int {
                    ty: IntTy::I64,
                    value: i128::from(query.value(&layout)),
                })
            }
            ConstExpr::Unary { op, expr } => match self.eval_layout_expr(expr)? {
                ConstValue::Int { ty, value } => {
                    let value = crate::consteval::int_unary(op, ty, value).ok()?;
                    Some(ConstValue::Int { ty, value })
                }
                ConstValue::Bool(b) if op == ingot_syntax::ast::UnOp::Not => {
                    Some(ConstValue::Bool(!b))
                }
                ConstValue::Bool(_) => None,
            },
            ConstExpr::Binary { op, lhs, rhs } => {
                let a = self.eval_layout_expr(lhs)?;
                let b = self.eval_layout_expr(rhs)?;
                match (a, b) {
                    (ConstValue::Int { ty, value: x }, ConstValue::Int { value: y, .. }) => {
                        match op {
                            ingot_syntax::ast::BinOp::Eq => Some(ConstValue::Bool(x == y)),
                            ingot_syntax::ast::BinOp::Ne => Some(ConstValue::Bool(x != y)),
                            ingot_syntax::ast::BinOp::Lt => Some(ConstValue::Bool(x < y)),
                            ingot_syntax::ast::BinOp::Le => Some(ConstValue::Bool(x <= y)),
                            ingot_syntax::ast::BinOp::Gt => Some(ConstValue::Bool(x > y)),
                            ingot_syntax::ast::BinOp::Ge => Some(ConstValue::Bool(x >= y)),
                            _ => {
                                let value = crate::consteval::int_binary(op, ty, x, y).ok()?;
                                Some(ConstValue::Int { ty, value })
                            }
                        }
                    }
                    (ConstValue::Bool(x), ConstValue::Bool(y)) => match op {
                        ingot_syntax::ast::BinOp::Eq => Some(ConstValue::Bool(x == y)),
                        ingot_syntax::ast::BinOp::Ne => Some(ConstValue::Bool(x != y)),
                        ingot_syntax::ast::BinOp::And => Some(ConstValue::Bool(x && y)),
                        ingot_syntax::ast::BinOp::Or => Some(ConstValue::Bool(x || y)),
                        _ => None,
                    },
                    _ => None,
                }
            }
            ConstExpr::Cast { to, expr } => match self.eval_layout_expr(expr)? {
                ConstValue::Int { ty, value } => {
                    if crate::consteval::lossless(ty, to) {
                        Some(ConstValue::Int { ty: to, value })
                    } else {
                        None
                    }
                }
                ConstValue::Bool(b) => Some(ConstValue::Int {
                    ty: to,
                    value: i128::from(b),
                }),
            },
        }
    }

    /// Normalize the result of selecting an associated type as well as its
    /// base. For example, Wrapper[Source[T]].Item may alias Source[T].Item.
    pub fn normalize(&mut self, ty: TypeId) -> TypeId {
        self.try_normalize(ty).unwrap_or(ty)
    }

    pub(crate) fn try_normalize(&mut self, ty: TypeId) -> Option<TypeId> {
        self.normalize_inner(ty, &mut Vec::new(), &mut BTreeMap::new())
    }

    fn normalize_inner(
        &mut self,
        ty: TypeId,
        active: &mut Vec<(DefId, TypeId)>,
        done: &mut BTreeMap<TypeId, TypeId>,
    ) -> Option<TypeId> {
        let mut projections = Vec::new();
        collect_projections(&self.types, ty, &mut projections, &mut Vec::new());
        if projections.is_empty() {
            return Some(ty);
        }
        // Postorder: when looking up an outer projection, its base can
        // already be rebuilt using all inner replacements.
        for p in projections {
            let key = self.types.fold(p, &mut |_, t| done.get(&t).copied());
            let TyKind::Projection(base, assoc) = *self.types.kind(key) else {
                continue;
            };
            let Some((alias, replacement)) = self.project(base, assoc) else {
                continue;
            };
            // Re-entering an alias is permitted on a strictly smaller type
            // argument (nested wrappers), never on itself or a growing base.
            if let Some(&(_, prior)) = active.iter().rev().find(|(a, _)| *a == alias)
                && !self.types.contains_child(prior, base)
            {
                return None;
            }
            active.push((alias, base));
            let result = self.normalize_inner(replacement, active, done)?;
            active.pop();
            done.insert(key, result);
        }
        Some(self.types.fold(ty, &mut |_, t| done.get(&t).copied()))
    }

    /// The type `base.assoc` is, when an impl for `base` declares it.
    fn project(&mut self, base: TypeId, assoc: DefId) -> Option<(DefId, TypeId)> {
        if matches!(
            self.types.kind(base),
            TyKind::Param(_) | TyKind::Projection(..) | TyKind::Poison
        ) {
            return None;
        }
        let (iface, name) = self.assoc_info.get(&assoc)?.clone();
        for (i, _, m) in self.interface_impls(base) {
            if i != iface {
                continue;
            }
            let imp = self.impl_sig(m.impl_def)?;
            let alias = *imp.assoc.get(&name)?;
            if let Some(ItemSig::Alias(a)) = self.items.get(&alias)
                && let Some(t) = a.ty
            {
                return Some((alias, self.types.subst(t, &m.subst)));
            }
        }
        None
    }

    // ------------------------------------------------------------------ bounds

    /// The subject of a generic obligation after binding the argument.
    pub(crate) fn bound_subject(&mut self, arg: TypeId, assoc: Option<DefId>) -> TypeId {
        let Some(assoc) = assoc else { return arg };
        let ty = self.types.intern(TyKind::Projection(arg, assoc));
        self.normalize(ty)
    }

    /// Bounds granted to exactly this abstract type. A projection's grants
    /// are independent of both its base and the same projection on another binder.
    pub fn bounds_on(&self, ty: TypeId) -> &[Bound] {
        match self.types.kind(ty) {
            TyKind::Param(p) => self.param_bounds.get(p),
            TyKind::Projection(..) => self.projection_bounds.get(&ty),
            _ => None,
        }
        .map(Vec::as_slice)
        .unwrap_or_default()
    }

    pub fn granted(&self, ty: TypeId) -> BTreeSet<PropBound> {
        let mut out = BTreeSet::new();
        let mut seen = BTreeSet::new();
        for b in self.bounds_on(ty) {
            self.grant_bound(b, &mut out, &mut seen);
        }
        out
    }

    fn grant_bound(&self, b: &Bound, out: &mut BTreeSet<PropBound>, seen: &mut BTreeSet<DefId>) {
        match b {
            Bound::Prop(pb) => {
                out.insert(*pb);
                // Only scalars satisfy `Int`, `SInt`, `UInt`, `Float` and `Num`, so each
                // implies `Copy`, `Discard`, `Owned`, `Send` and `Sync` (section 8).
                if matches!(
                    pb,
                    PropBound::Int
                        | PropBound::SInt
                        | PropBound::UInt
                        | PropBound::Float
                        | PropBound::Num
                ) {
                    out.insert(PropBound::Copy);
                    out.insert(PropBound::Owned);
                    out.insert(PropBound::Send);
                    out.insert(PropBound::Sync);
                }
                // `AtomicValue` implies `Copy`, `Discard`, `Owned` and `Eq`, but not
                // `Send` or `Sync` (01-core §8).
                if *pb == PropBound::AtomicValue {
                    out.insert(PropBound::Copy);
                    out.insert(PropBound::Discard);
                    out.insert(PropBound::Owned);
                }
                if *pb == PropBound::Copy || out.contains(&PropBound::Copy) {
                    out.insert(PropBound::Discard);
                }
            }
            Bound::Interface(i, _) => {
                if !seen.insert(*i) {
                    return;
                }
                if let Some(sig) = self.interface_sig(*i) {
                    for s in &sig.supers {
                        self.grant_bound(s, out, seen);
                    }
                }
            }
            // Spec §8: only a non-linear type satisfies `Fn` or `FnMut` (a closure
            // that owns a non-`Copy` capture is only `FnOnce`), so each implies
            // `Discard`. `FnOnce` does not.
            Bound::Fn(FnKind::Fn | FnKind::FnMut, _) => {
                out.insert(PropBound::Discard);
            }
            Bound::Fn(FnKind::FnOnce, _) | Bound::Poison => {}
        }
    }

    /// Whether `ty` satisfies `bound`. `Unknown`: the specification does not say, and
    /// the caller records it as not implemented.
    pub fn satisfies(&mut self, ty: TypeId, bound: &Bound) -> Tri {
        if self.types.has_poison(ty) {
            return Tri::Unknown;
        }
        match bound {
            Bound::Poison => Tri::Unknown,
            Bound::Prop(pb) => self.satisfies_prop(ty, *pb),
            Bound::Fn(kind, sig) => self.satisfies_fn(ty, *kind, sig),
            Bound::Interface(i, args) => self.satisfies_interface(ty, *i, args),
        }
    }

    pub fn satisfies_prop(&mut self, ty: TypeId, pb: PropBound) -> Tri {
        match pb {
            PropBound::Copy
            | PropBound::Discard
            | PropBound::Send
            | PropBound::Sync
            | PropBound::Owned => {
                let p = self.props(ty);
                match pb {
                    PropBound::Copy => p.copy,
                    PropBound::Discard => p.discard(),
                    PropBound::Send => p.send,
                    PropBound::Sync => p.sync,
                    _ => p.owned(),
                }
            }
            PropBound::AtomicValue => match self.types.kind(ty).clone() {
                TyKind::Param(_) | TyKind::Projection(..) => {
                    let g = self.granted(ty);
                    // A parameter granted `Int`, `SInt` or `UInt` is a scalar integer,
                    // and every integer satisfies `AtomicValue`. `Float` and `Num` do
                    // not: a float is not an atomic value.
                    Tri::from_bool(
                        g.contains(&PropBound::AtomicValue)
                            || g.contains(&PropBound::Int)
                            || g.contains(&PropBound::SInt)
                            || g.contains(&PropBound::UInt),
                    )
                }
                TyKind::Int(_) | TyKind::Bool => Tri::Yes,
                // A pointer to a view is itself a view (02-memory §10), and `Cell`
                // holds only `Owned` contents (02-memory §13.6).
                TyKind::RawPtr(_, t) => self.props(t).owned(),
                // An enum is `Copy` only when it is declared `copy enum` (01-core
                // §4.3), and `AtomicValue` implies `Copy`.
                TyKind::Adt(d, _) => Tri::from_bool(
                    self.is_payload_free_enum(d)
                        && matches!(self.items.get(&d), Some(ItemSig::Enum(e)) if e.copy),
                ),
                _ => Tri::No,
            },
            PropBound::Int
            | PropBound::SInt
            | PropBound::UInt
            | PropBound::Float
            | PropBound::Num => match self.types.kind(ty) {
                TyKind::Param(_) | TyKind::Projection(..) => {
                    let g = self.granted(ty);
                    // `Int`, `SInt`, `UInt`, `Float` and `Num` are each satisfied by
                    // exactly the bound of that name; `Num` also by `Int`/`Float`.
                    Tri::from_bool(
                        g.contains(&pb)
                            || (pb == PropBound::Num
                                && (g.contains(&PropBound::Int)
                                    || g.contains(&PropBound::SInt)
                                    || g.contains(&PropBound::UInt)
                                    || g.contains(&PropBound::Float)))
                            || (pb == PropBound::Int
                                && (g.contains(&PropBound::SInt) || g.contains(&PropBound::UInt))),
                    )
                }
                TyKind::Int(i) => Tri::from_bool(match pb {
                    PropBound::SInt => i.signed(),
                    PropBound::UInt => !i.signed(),
                    PropBound::Float => false,
                    _ => true,
                }),
                TyKind::Float(_) => Tri::from_bool(matches!(pb, PropBound::Float | PropBound::Num)),
                _ => Tri::No,
            },
        }
    }

    /// A callable requirement has the same meaning on a function, a nominal
    /// type and a conditional impl, including when its subject is projected.
    fn satisfies_fn(&mut self, ty: TypeId, kind: FnKind, sig: &FnPtrSig) -> Tri {
        match self.types.kind(ty).clone() {
            TyKind::Param(_) | TyKind::Projection(..) => Tri::from_bool(
                self.bounds_on(ty)
                    .iter()
                    .any(|b| matches!(b, Bound::Fn(k, s) if fn_kind_meets(*k, kind) && s == sig)),
            ),
            TyKind::Closure(owner, idx, args) => {
                let Some(c) = self.closure_sigs.get(&(owner, idx)).cloned() else {
                    return Tri::Unknown;
                };
                let mut subst = Subst::new();
                for (p, arg) in c.params.into_iter().zip(args) {
                    subst.insert(p, arg);
                }
                Tri::from_bool(
                    fn_kind_meets(c.kind, kind) && self.subst_sig(&c.call, &subst) == *sig,
                )
            }
            TyKind::FnPtr(f) => Tri::from_bool(!f.ext && f == *sig),
            TyKind::DynFn(_, k, f) => Tri::from_bool(fn_kind_meets(k, kind) && f == *sig),
            TyKind::Ref(m, inner) => {
                // Calling through a borrow cannot consume the referent, even
                // when the caller only requires FnOnce.
                let required = if m == Mutability::Shared || kind == FnKind::Fn {
                    FnKind::Fn
                } else {
                    FnKind::FnMut
                };
                self.satisfies_fn(inner, required, sig)
            }
            TyKind::Poison => Tri::Unknown,
            _ => Tri::No,
        }
    }

    fn satisfies_interface(&mut self, ty: TypeId, iface: DefId, args: &[GenericArg]) -> Tri {
        match self.types.kind(ty).clone() {
            TyKind::Param(_) | TyKind::Projection(..) => {
                return Tri::from_bool(
                    self.bound_interfaces(ty)
                        .iter()
                        .any(|(i, a)| *i == iface && a == args),
                );
            }
            TyKind::Dyn(_, d, a) if d == iface && a == args => return Tri::Yes,
            _ => {}
        }
        let mut result = Tri::No;
        for (i, a, m) in self.interface_impls(ty) {
            if i == iface && a == args {
                result = result.or(self.impl_bounds_hold(&m));
            }
        }
        if result != Tri::No {
            return result;
        }
        if args.is_empty() {
            self.builtin_implements(ty, iface)
        } else {
            Tri::No
        }
    }

    /// Whether the language itself implements the built-in interface `iface` for `ty`
    /// (specification section 4.4), with no `impl` written. `No` for a user-declared
    /// interface, and for a built-in one the section does not list `ty` under.
    pub fn builtin_implements(&mut self, ty: TypeId, iface: DefId) -> Tri {
        let b = self.builtins;
        let is = |d: Option<DefId>| d == Some(iface);
        if is(b.eq) || is(b.ord) || is(b.hash) {
            let hash = is(b.hash);
            // Structural implementations use the element's full interface
            // resolution, including user impls and generic bounds (§4.4).
            return match self.types.kind(ty).clone() {
                TyKind::Int(_) | TyKind::Bool | TyKind::RawPtr(..) => Tri::Yes,
                // The IEEE total order: `Eq` and `Ord`, not `Hash`.
                TyKind::Float(_) => Tri::from_bool(!hash),
                TyKind::Adt(d, _) => Tri::from_bool(self.is_payload_free_enum(d)),
                TyKind::Array(e, _)
                | TyKind::Slice(_, e)
                | TyKind::Optional(e)
                | TyKind::Ref(_, e) => self.satisfies_interface(e, iface, &[]),
                TyKind::Tuple(ts) => ts.into_iter().fold(Tri::Yes, |result, t| {
                    result.and(self.satisfies_interface(t, iface, &[]))
                }),
                _ => Tri::No,
            };
        }
        if is(b.format) {
            return match self.types.kind(ty) {
                TyKind::Int(_)
                | TyKind::Float(_)
                | TyKind::Bool
                | TyKind::Vector(..)
                | TyKind::Mask(_) => Tri::Yes,
                // `[]u8` and `[]mut u8` alike: formatting only reads.
                TyKind::Slice(_, e) if matches!(self.types.kind(*e), TyKind::Int(IntTy::U8)) => {
                    Tri::Yes
                }
                _ => Tri::No,
            };
        }
        Tri::No
    }

    /// An enum none of whose variants has a payload.
    pub fn is_payload_free_enum(&self, def: DefId) -> bool {
        matches!(
            self.items.get(&def),
            Some(ItemSig::Enum(e)) if e.variants.iter().all(|v| v.payload.is_none())
        )
    }

    /// The built-in interfaces the language implements for `ty` (the `Yes` answers of
    /// [`Declarations::builtin_implements`]).
    pub fn builtin_interface_impls(&mut self, ty: TypeId) -> Vec<DefId> {
        let b = self.builtins;
        [b.eq, b.ord, b.hash, b.format]
            .into_iter()
            .flatten()
            .filter(|i| self.builtin_implements(ty, *i) == Tri::Yes)
            .collect()
    }

    /// The function called `name` that interface `iface` declares.
    pub fn interface_method(&self, iface: DefId, name: &str) -> Option<DefId> {
        self.interface_sig(iface)?
            .methods
            .iter()
            .copied()
            .find(|m| self.fn_sig(*m).is_some_and(|f| f.name == name))
    }

    /// Every function `value.name(...)` can mean for a receiver of type `ty` (pipeline
    /// section 4.4): the inherent impls first, then the interfaces `ty` implements,
    /// whether by an impl or by the language (`MethodSource::Builtin`), or, for a type
    /// parameter, the interfaces its bounds name. More than one interface candidate
    /// is the ambiguity the call has to resolve by writing `I.name(value, args)`.
    pub fn method_candidates(&mut self, ty: TypeId, name: &str) -> Vec<MethodCandidate> {
        let mut out = Vec::new();
        for m in self.inherent_impls(ty) {
            if let Some(&f) = self.impl_sig(m.impl_def).and_then(|s| s.methods.get(name)) {
                out.push(MethodCandidate {
                    method: f,
                    source: MethodSource::Inherent(m),
                });
            }
        }
        if let TyKind::Param(_) | TyKind::Projection(..) = self.types.kind(ty) {
            for (iface, args) in self.bound_interfaces(ty) {
                if let Some(f) = self.interface_method(iface, name) {
                    out.push(MethodCandidate {
                        method: f,
                        source: MethodSource::Bound {
                            interface: iface,
                            args,
                        },
                    });
                }
            }
            return out;
        }
        for (iface, args, m) in self.interface_impls(ty) {
            let own = self
                .impl_sig(m.impl_def)
                .and_then(|s| s.methods.get(name))
                .copied();
            if let Some(f) = own.or_else(|| self.interface_method(iface, name)) {
                out.push(MethodCandidate {
                    method: f,
                    source: MethodSource::Impl {
                        interface: iface,
                        args,
                        matched: m,
                    },
                });
            }
        }
        for iface in self.builtin_interface_impls(ty) {
            if let Some(f) = self.interface_method(iface, name) {
                out.push(MethodCandidate {
                    method: f,
                    source: MethodSource::Builtin { interface: iface },
                });
            }
        }
        out
    }

    /// Every method a value of `ty` can name, for completion: the same tables and
    /// order as [`Declarations::method_candidates`], without a name to select one.
    pub fn methods_of(&mut self, ty: TypeId) -> Vec<DefId> {
        let mut out = Vec::new();
        let mut seen = BTreeSet::new();
        let add = |methods: &[DefId], out: &mut Vec<DefId>, seen: &mut BTreeSet<DefId>| {
            for method in methods {
                if seen.insert(*method) {
                    out.push(*method);
                }
            }
        };
        for m in self.inherent_impls(ty) {
            let methods: Vec<DefId> = self
                .impl_sig(m.impl_def)
                .map(|sig| sig.methods.values().copied().collect())
                .unwrap_or_default();
            add(&methods, &mut out, &mut seen);
        }
        if let TyKind::Param(_) | TyKind::Projection(..) = self.types.kind(ty) {
            for (iface, _) in self.bound_interfaces(ty) {
                let methods: Vec<DefId> = self
                    .interface_sig(iface)
                    .map(|sig| sig.methods.clone())
                    .unwrap_or_default();
                add(&methods, &mut out, &mut seen);
            }
            return out;
        }
        if let TyKind::Dyn(_, iface, _) = self.types.kind(ty).clone() {
            let methods: Vec<DefId> = self
                .interface_sig(iface)
                .map(|sig| sig.methods.clone())
                .unwrap_or_default();
            add(&methods, &mut out, &mut seen);
            return out;
        }
        for (iface, _args, m) in self.interface_impls(ty) {
            let own: Vec<DefId> = self
                .impl_sig(m.impl_def)
                .map(|sig| sig.methods.values().copied().collect())
                .unwrap_or_default();
            add(&own, &mut out, &mut seen);
            let methods: Vec<DefId> = self
                .interface_sig(iface)
                .map(|sig| sig.methods.clone())
                .unwrap_or_default();
            add(&methods, &mut out, &mut seen);
        }
        for iface in self.builtin_interface_impls(ty) {
            let methods: Vec<DefId> = self
                .interface_sig(iface)
                .map(|sig| sig.methods.clone())
                .unwrap_or_default();
            add(&methods, &mut out, &mut seen);
        }
        out
    }

    /// Enumerate exactly the interfaces a parameter or projection grants.
    /// Instantiate each edge (Child[B]: Parent[B]) before forwarding it, so
    /// method lookup and obligation checking see the same concrete arguments.
    fn bound_interfaces(&mut self, ty: TypeId) -> Vec<(DefId, Vec<GenericArg>)> {
        let mut out = Vec::new();
        let mut active = BTreeSet::new();
        for bound in self.bounds_on(ty).to_vec() {
            self.visit_interface_bound(ty, bound, &mut active, &mut out);
        }
        out
    }

    fn visit_interface_bound(
        &mut self,
        ty: TypeId,
        bound: Bound,
        active: &mut BTreeSet<DefId>,
        out: &mut Vec<(DefId, Vec<GenericArg>)>,
    ) {
        let (iface, args) = match bound {
            Bound::Interface(d, a) => (d, a),
            // `AtomicValue` implies `Eq` (§8).
            Bound::Prop(PropBound::AtomicValue) => {
                let Some(eq) = self.builtins.eq else { return };
                (eq, Vec::new())
            }
            _ => return,
        };
        // Distinct specializations reached by different paths count
        // separately. A cycle on the *current* path stops even if the
        // arguments would grow without bound.
        if out.iter().any(|(i, a)| *i == iface && *a == args) || !active.insert(iface) {
            return;
        }
        let mut s = self.subst_for(iface, &args);
        out.push((iface, args));
        if let Some(sig) = self.interface_sig(iface) {
            s.insert(sig.self_def, GenericArg::Ty(ty));
            for sup in sig.supers.clone() {
                let sup = self.subst_bound(&sup, &s);
                self.visit_interface_bound(ty, sup, active, out);
            }
        }
        active.remove(&iface);
    }
}

fn collect_projections(
    types: &TypeTable,
    ty: TypeId,
    out: &mut Vec<TypeId>,
    seen: &mut Vec<TypeId>,
) {
    if seen.contains(&ty) {
        return;
    }
    seen.push(ty);
    for c in types.children(ty) {
        collect_projections(types, c, out, seen);
    }
    if matches!(types.kind(ty), TyKind::Projection(..)) {
        out.push(ty);
    }
}

/// `Fn` implies `FnMut`, which implies `FnOnce` (section 5.6).
fn fn_kind_meets(actual: FnKind, wanted: FnKind) -> bool {
    match wanted {
        FnKind::Fn => actual == FnKind::Fn,
        FnKind::FnMut => matches!(actual, FnKind::Fn | FnKind::FnMut),
        FnKind::FnOnce => true,
    }
}
