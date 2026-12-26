//! Layouts (spec section 25): size, alignment and field offsets of every type that
//! has no generic parameter. A layout that depends on a parameter is computed per
//! instance in a later phase; nothing is invented for it here.

use crate::defs::DefId;
use crate::lowering::Cx;
use crate::sigs::*;
use crate::ty::*;
use std::collections::BTreeSet;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LayoutError {
    /// The type mentions a generic parameter.
    Params,
    /// The type mentions poison (reported elsewhere).
    Poison,
    /// The type contains itself (E0516, reported elsewhere).
    Cycle,
    /// The specification does not define it.
    Unspecified(String),
}

pub fn align_up(offset: u64, align: u64) -> Option<u64> {
    let align = align.max(1);
    offset.checked_add(align - 1).map(|v| v / align * align)
}

/// A valid `align(...)` argument: a positive power of two.
pub fn valid_align(v: i128) -> Option<u64> {
    if v > 0 && (v & (v - 1)) == 0 && v <= 65536 {
        Some(v as u64)
    } else {
        None
    }
}

fn too_big() -> LayoutError {
    LayoutError::Unspecified(
        "the layout of a type larger than 2^64 bytes; the specification gives no limit".to_string(),
    )
}

impl Declarations {
    /// The layout of `ty`, kept for `ingot layout`.
    pub fn layout_of(&mut self, ty: TypeId) -> Result<Layout, LayoutError> {
        if let Some(l) = self.layouts.get(&ty) {
            return Ok(l.clone());
        }
        let mut stack = Vec::new();
        let l = self.layout_inner(ty, &mut stack)?;
        Ok(l)
    }

    fn layout_inner(&mut self, ty: TypeId, stack: &mut Vec<TypeId>) -> Result<Layout, LayoutError> {
        if let Some(l) = self.layouts.get(&ty) {
            return Ok(l.clone());
        }
        if stack.contains(&ty) || stack.len() > 256 {
            return Err(LayoutError::Cycle);
        }
        stack.push(ty);
        let r = self.layout_compute(ty, stack);
        stack.pop();
        if let Ok(l) = &r {
            self.layouts.insert(ty, l.clone());
        }
        r
    }

    fn layout_compute(
        &mut self,
        ty: TypeId,
        stack: &mut Vec<TypeId>,
    ) -> Result<Layout, LayoutError> {
        let kind = self.types.kind(ty).clone();
        let layout = self.target.platform.layout;
        match kind {
            TyKind::Int(i) => {
                let n = u64::from(i.bits() / 8);
                Ok(Layout::scalar(n, n))
            }
            TyKind::Float(f) => {
                let n = u64::from(f.bits() / 8);
                Ok(Layout::scalar(n, n))
            }
            TyKind::Bool => Ok(Layout::scalar(1, 1)),
            // Section 3 gives size 0; an alignment of 1 is the only one a size-0 type
            // can have.
            TyKind::Void | TyKind::Never => Ok(Layout::scalar(0, 1)),
            TyKind::Ref(..) | TyKind::RawPtr(..) | TyKind::FnPtr(_) => {
                Ok(Layout::scalar(layout.pointer_bytes, layout.pointer_align))
            }
            TyKind::Slice(..) | TyKind::Dyn(..) | TyKind::DynFn(..) => Ok(Layout::scalar(
                2 * layout.pointer_bytes,
                layout.pointer_align,
            )),
            // A vector is as large as its width and aligned to its size; a mask is one
            // byte per lane, aligned to its size (sections 3 and 25).
            TyKind::Vector(lane, lanes) => {
                let n = u64::from(lane.bits() * lanes / 8);
                Ok(Layout::scalar(n, n))
            }
            TyKind::Mask(lanes) => Ok(Layout::scalar(u64::from(lanes), u64::from(lanes))),
            TyKind::Array(elem, n) => {
                let n = self.fold_layout_const(n);
                let len = match n {
                    ConstArg::Value(ConstValue::Int { value, .. }) if value >= 0 => value as u64,
                    ConstArg::Value(_) => return Err(LayoutError::Poison),
                    ConstArg::Param(_) => return Err(LayoutError::Params),
                    ConstArg::Expr(_) => return Err(LayoutError::Params),
                    ConstArg::Poison => return Err(LayoutError::Poison),
                };
                let e = self.layout_inner(elem, stack)?;
                let size = e.size.checked_mul(len).ok_or_else(too_big)?;
                Ok(Layout {
                    size,
                    align: e.align,
                    kind: LayoutKind::Aggregate,
                    fields: Vec::new(),
                })
            }
            TyKind::Tuple(ts) => {
                let mut fields = Vec::new();
                for (i, t) in ts.iter().enumerate() {
                    let l = self.layout_inner(*t, stack)?;
                    fields.push((i.to_string(), l, 1u64));
                }
                self.struct_layout(fields, 1)
            }
            TyKind::Optional(inner) => {
                let l = self.layout_inner(inner, stack)?;
                // `?&T`, `?&mut T`, `?[]T`, `?fn(...)` and `?extern fn(...)` use the
                // null pointer for `.none` (section 25). No other niche is guaranteed.
                let niche = matches!(
                    self.types.kind(inner),
                    TyKind::Ref(..) | TyKind::Slice(..) | TyKind::FnPtr(_)
                );
                if niche {
                    return Ok(Layout {
                        size: l.size,
                        align: l.align,
                        kind: LayoutKind::Niche,
                        fields: vec![FieldLayout {
                            name: "some".to_string(),
                            offset: 0,
                            size: l.size,
                            align: l.align,
                        }],
                    });
                }
                self.enum_layout(1, &[("some".to_string(), Some(l))])
            }
            TyKind::Result(t, e) => {
                let a = self.layout_inner(t, stack)?;
                let b = self.layout_inner(e, stack)?;
                self.enum_layout(
                    1,
                    &[("ok".to_string(), Some(a)), ("err".to_string(), Some(b))],
                )
            }
            TyKind::Adt(def, args) => {
                if Some(def) == self.builtins.idx {
                    Ok(Layout::scalar(4, 4))
                } else {
                    self.adt_layout(ty, def, &args, stack)
                }
            }
            TyKind::Param(_) | TyKind::Projection(..) => Err(LayoutError::Params),
            TyKind::Closure(def, index, args) => {
                // A closure is its capture record: a struct of the captures in
                // capture-list order (01 §5.6, 04 §25). Phase 7 recorded the field
                // types and the owner's parameters for each closure expression.
                let Some(sig) = self.closure_sigs.get(&(def, index)).cloned() else {
                    return Err(LayoutError::Unspecified(
                        "the layout of a closure with no recorded captures".to_string(),
                    ));
                };
                let mut subst = Subst::new();
                for (p, a) in sig.params.iter().zip(args) {
                    subst.insert(*p, a.clone());
                }
                let mut fields = Vec::new();
                for (i, t) in sig.fields.iter().enumerate() {
                    let t = self.types.subst(*t, &subst);
                    let t = self.fold_layout_exprs(t);
                    let l = self.layout_inner(t, stack)?;
                    fields.push((i.to_string(), l, 1u64));
                }
                self.struct_layout(fields, 1)
            }
            TyKind::Poison => Err(LayoutError::Poison),
        }
    }

    /// Fields in order, each with the alignment it is raised to (1: not raised), then
    /// the alignment of the whole.
    fn struct_layout(
        &self,
        fields: Vec<(String, Layout, u64)>,
        whole: u64,
    ) -> Result<Layout, LayoutError> {
        let mut offset: u64 = 0;
        let mut align: u64 = whole.max(1);
        let mut out = Vec::new();
        for (name, l, raised) in fields {
            let a = l.align.max(raised);
            offset = align_up(offset, a).ok_or_else(too_big)?;
            out.push(FieldLayout {
                name,
                offset,
                size: l.size,
                align: a,
            });
            offset = offset.checked_add(l.size).ok_or_else(too_big)?;
            align = align.max(a);
        }
        let size = align_up(offset, align).ok_or_else(too_big)?;
        Ok(Layout {
            size,
            align,
            kind: LayoutKind::Aggregate,
            fields: out,
        })
    }

    /// A tag of `tag_size` bytes, then the payload at the alignment of the most
    /// aligned payload (section 25).
    fn enum_layout(
        &self,
        tag_size: u64,
        variants: &[(String, Option<Layout>)],
    ) -> Result<Layout, LayoutError> {
        let mut max_size = 0u64;
        let mut max_align = 1u64;
        let mut any = false;
        for (_, p) in variants {
            if let Some(l) = p {
                any = true;
                max_size = max_size.max(l.size);
                max_align = max_align.max(l.align);
            }
        }
        if !any {
            return Ok(Layout {
                size: tag_size,
                align: tag_size,
                kind: LayoutKind::Enum {
                    tag_size,
                    payload_offset: tag_size,
                },
                fields: Vec::new(),
            });
        }
        let payload_offset = align_up(tag_size, max_align).ok_or_else(too_big)?;
        let align = tag_size.max(max_align);
        let size = align_up(
            payload_offset.checked_add(max_size).ok_or_else(too_big)?,
            align,
        )
        .ok_or_else(too_big)?;
        let fields = variants
            .iter()
            .filter_map(|(n, p)| {
                p.as_ref().map(|l| FieldLayout {
                    name: n.clone(),
                    offset: payload_offset,
                    size: l.size,
                    align: l.align,
                })
            })
            .collect();
        Ok(Layout {
            size,
            align,
            kind: LayoutKind::Enum {
                tag_size,
                payload_offset,
            },
            fields,
        })
    }

    fn adt_layout(
        &mut self,
        ty: TypeId,
        def: DefId,
        args: &[GenericArg],
        stack: &mut Vec<TypeId>,
    ) -> Result<Layout, LayoutError> {
        if self.types.has_params(ty) {
            return Err(LayoutError::Params);
        }
        if self.infinite.contains(&def) {
            return Err(LayoutError::Cycle);
        }
        let s = self.subst_for(def, args);
        match self.items.get(&def).cloned() {
            Some(ItemSig::Struct(st)) => {
                let mut fields = Vec::new();
                for f in &st.fields {
                    let t = self.types.subst(f.ty, &s);
                    let t = self.fold_layout_exprs(t);
                    let l = self.layout_inner(t, stack)?;
                    let raised = f.align.and_then(|a| valid_align(a.value)).unwrap_or(1);
                    fields.push((f.name.clone(), l, raised));
                }
                let whole = st.align.and_then(|a| valid_align(a.value)).unwrap_or(1);
                self.struct_layout(fields, whole)
            }
            Some(ItemSig::Enum(en)) => {
                let mut variants = Vec::new();
                // An enum with no variants has size 0 and alignment 1 (section 25).
                if en.variants.is_empty() {
                    return Ok(Layout {
                        size: 0,
                        align: 1,
                        kind: LayoutKind::Enum {
                            tag_size: 0,
                            payload_offset: 0,
                        },
                        fields: Vec::new(),
                    });
                }
                for v in &en.variants {
                    let p = match v.payload {
                        Some(t) => {
                            let t = self.types.subst(t, &s);
                            let t = self.fold_layout_exprs(t);
                            Some(self.layout_inner(t, stack)?)
                        }
                        None => None,
                    };
                    variants.push((v.name.clone(), p));
                }
                self.enum_layout(u64::from(en.tag_ty.bits() / 8), &variants)
            }
            _ => Err(LayoutError::Unspecified(
                "the layout of a built-in type with no declaration (`Idx`, `Grid`)".to_string(),
            )),
        }
    }

    /// The alignment a struct has without its own `align(...)`: the largest alignment
    /// of its fields.
    pub fn natural_struct_align(&mut self, def: DefId) -> Result<u64, LayoutError> {
        let Some(ItemSig::Struct(st)) = self.items.get(&def).cloned() else {
            return Err(LayoutError::Poison);
        };
        let mut align = 1u64;
        for f in &st.fields {
            let l = self.layout_of(f.ty)?;
            let raised = f.align.and_then(|a| valid_align(a.value)).unwrap_or(1);
            align = align.max(l.align).max(raised);
        }
        Ok(align)
    }
}

impl Cx<'_, '_> {
    /// Resolve the field before substitution, even when its offset depends on
    /// type or constant parameters. Apply the same visibility as a field read.
    pub(crate) fn offset_field(
        &mut self,
        ty: TypeId,
        spec: &crate::hir::OffsetOf,
    ) -> Option<(usize, DefId)> {
        if self.d.types.has_poison(ty) {
            return None;
        }
        if let TyKind::Adt(def, _) = *self.d.types.kind(ty) {
            if self.is_busy(def) {
                self.err(
                    "E0812",
                    "the field offset depends on its own declaration",
                    spec.field_span,
                );
                return None;
            }
            self.ensure_sig(def);
            if let Some(sig) = self.d.struct_sig(def) {
                let Some((index, field)) = sig
                    .fields
                    .iter()
                    .enumerate()
                    .find(|(_, f)| f.name == spec.field)
                else {
                    let candidates: Vec<_> = sig
                        .fields
                        .iter()
                        .filter(|f| {
                            self.sema.field_visible(
                                self.sema.def(def).module,
                                spec.module,
                                f.public,
                                f.pkg,
                            )
                        })
                        .map(|f| f.name.clone())
                        .collect();
                    self.unknown_member(&spec.field, spec.field_span, &candidates, ty);
                    return None;
                };
                if !self.sema.field_visible(
                    self.sema.def(def).module,
                    spec.module,
                    field.public,
                    field.pkg,
                ) {
                    let span = field.name_span;
                    let path = self.sources.get(self.file_of(def)).path.clone();
                    self.err(
                        "E0307",
                        format!("field `{}` is private", spec.field),
                        spec.field_span,
                    )
                    .relate_in("declared", &path, span);
                    return None;
                }
                return Some((index, field.def));
            }
        }
        self.err("E0401", "`@offsetof` expects a struct type", spec.ty.span);
        None
    }

    /// The layout of `ty`, after making sure every struct and enum it is made of has a
    /// signature. A part of it the specification does not define is recorded.
    pub(crate) fn layout_of_checked(&mut self, ty: TypeId) -> Option<Layout> {
        if !self.ensure_layout_sigs(ty, &mut BTreeSet::new()) {
            return None;
        }
        match self.d.layout_of(ty) {
            Ok(l) => Some(l),
            Err(LayoutError::Unspecified(m)) => {
                self.ni(m);
                None
            }
            Err(_) => None,
        }
    }

    fn ensure_layout_sigs(&mut self, ty: TypeId, seen: &mut BTreeSet<DefId>) -> bool {
        if let TyKind::Adt(def, _) = self.d.types.kind(ty).clone()
            && seen.insert(def)
        {
            if self.is_busy(def) {
                self.ni(format!(
                    "a type whose layout depends on itself (`{}`); the specification defines no \
                     error for it",
                    self.sema.def(def).name
                ));
                return false;
            }
            self.ensure_sig(def);
            let fields: Vec<TypeId> = match self.d.items.get(&def) {
                Some(ItemSig::Struct(s)) => s.fields.iter().map(|f| f.ty).collect(),
                Some(ItemSig::Enum(e)) => e.variants.iter().filter_map(|v| v.payload).collect(),
                _ => Vec::new(),
            };
            for f in fields {
                if !self.ensure_layout_sigs(f, seen) {
                    return false;
                }
            }
        }
        for c in self.d.types.children(ty) {
            if !self.ensure_layout_sigs(c, seen) {
                return false;
            }
        }
        true
    }
}
