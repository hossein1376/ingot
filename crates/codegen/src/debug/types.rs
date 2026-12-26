//! Source types, not LLVM carrier types. For example a pair may travel in
//! registers, be unpacked into a padded slot and use neither layout as its
//! source description. Member offsets always use the §25 memory layout.
use super::*;

fn list(ids: &[usize]) -> String {
    let elements = ids.iter().map(|id| format!("!{id}")).collect::<Vec<_>>();
    format!("!{{{}}}", elements.join(", "))
}

fn member(name: &str, ty: usize, bytes: u64, offset: u64) -> String {
    let name = llvm_string(name.as_bytes());
    format!(
        "!DIDerivedType(tag: DW_TAG_member, name: {name}, baseType: !{ty}, size: {}, offset: {})",
        bytes * 8,
        offset * 8
    )
}

// A nested Wrapper[Wrapper[T]] may inspect Wrapper[T] while the
// outer type is still being built. Its argument tree strictly shrinks.
fn has_argument(table: &ingot_sema::ty::TypeTable, ty: TypeId, needle: TypeId) -> bool {
    table
        .children(ty)
        .into_iter()
        .any(|t| t == needle || has_argument(table, t, needle))
}

fn alias(name: &str, base: usize) -> String {
    format!("!DIDerivedType(tag: DW_TAG_typedef, name: {name}, baseType: !{base})")
}

impl Codegen<'_> {
    pub(super) fn debug_signature(
        &mut self,
        ret: TypeId,
        error: Option<TypeId>,
        params: &[TypeId],
    ) -> usize {
        let ret = if let Some(err) = error {
            self.program.decls.types.intern(TyKind::Result(ret, err))
        } else {
            ret
        };
        let mut types = if matches!(
            self.program.decls.types.kind(ret),
            TyKind::Void | TyKind::Never
        ) {
            "null".to_owned()
        } else {
            format!("!{}", self.debug_type(ret))
        };
        for &param in params {
            types.push_str(&format!(", !{}", self.debug_type(param)));
        }
        self.metadata(format!("!DISubroutineType(types: !{{{types}}})"))
    }

    /// Reserve the node before visiting its children. A recursive pointer can
    /// then refer back to this exact instance. Stop expanding a changing
    /// generic self-reference behind a pointer (its pointee need not even be
    /// materialized by the program).
    pub(super) fn debug_type(&mut self, ty: TypeId) -> usize {
        if let Some(id) = self.debug_types.get(&ty) {
            return *id;
        }
        let name = llvm_string(self.type_display(ty).as_bytes());
        let opaque = || {
            format!(
                "!DICompositeType(tag: DW_TAG_structure_type, name: {name}, flags: DIFlagFwdDecl)"
            )
        };
        let types = &self.program.decls.types;
        if let TyKind::Adt(def, _) = types.kind(ty)
            && let Some(&outer) = self.debug_open.get(def)
            && !has_argument(types, outer, ty)
        {
            return self.metadata(opaque());
        }
        let id = self.metadata.len();
        self.metadata.push(String::new());
        self.debug_types.insert(ty, id);
        let node = self.debug_type_node(ty, &name).unwrap_or_else(opaque);
        self.metadata[id] = format!("!{id} = {node}");
        id
    }

    fn debug_pointer(&mut self, pointee: TypeId) -> usize {
        let base = match self.program.decls.types.kind(pointee) {
            TyKind::Void | TyKind::Never => "null".to_string(),
            _ => format!("!{}", self.debug_type(pointee)),
        };
        self.metadata(format!(
            "!DIDerivedType(tag: DW_TAG_pointer_type, baseType: {base}, size: 64)"
        ))
    }

    fn debug_type_node(&mut self, ty: TypeId, name: &str) -> Option<String> {
        let layout = self.program.decls.layout_of(ty).ok()?;
        let bits = layout.size.checked_mul(8)?;
        let align = layout.align * 8;
        let basic = |encoding| {
            format!("!DIBasicType(name: {name}, size: {bits}, encoding: DW_ATE_{encoding})")
        };
        let mut members = Vec::new();
        let mut decl = String::new();
        match self.program.decls.types.kind(ty).clone() {
            TyKind::Int(i) => return Some(basic(if i.signed() { "signed" } else { "unsigned" })),
            TyKind::Float(_) => return Some(basic("float")),
            TyKind::Bool => return Some(basic("boolean")),
            TyKind::Ref(_, inner) | TyKind::RawPtr(_, inner) => {
                return Some(alias(name, self.debug_pointer(inner)));
            }
            TyKind::FnPtr(sig) => {
                let signature = self.debug_signature(sig.ret, sig.error, &sig.params);
                let ptr = self.metadata(format!(
                    "!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !{signature}, size: 64)"
                ));
                return Some(alias(name, ptr));
            }
            TyKind::Slice(_, elem) => {
                let ptr = self.debug_pointer(elem);
                let len = self.debug_type(self.program.decls.types.i64_);
                members.push(self.metadata(member("ptr", ptr, 8, 0)));
                members.push(self.metadata(member("len", len, 8, 8)));
            }
            TyKind::Dyn(..) | TyKind::DynFn(..) => {
                let ptr = self.debug_pointer(self.program.decls.types.void);
                members.push(self.metadata(member("data", ptr, 8, 0)));
                members.push(self.metadata(member("table", ptr, 8, 8)));
            }
            kind @ (TyKind::Array(..) | TyKind::Mask(_) | TyKind::Vector(..)) => {
                let (elem, n) = match kind {
                    TyKind::Array(t, n) => (t, self.program.decls.fold_layout_const(n).as_len()?),
                    TyKind::Mask(n) => (self.program.decls.types.bool_, n.into()),
                    TyKind::Vector(lane, n) => (self.lane_ty(lane), n.into()),
                    _ => unreachable!(),
                };
                let elem = self.debug_type(elem);
                let array = self.metadata(format!("!DICompositeType(tag: DW_TAG_array_type, baseType: !{elem}, size: {bits}, align: {align}, elements: !{{!DISubrange(count: {n})}})"));
                return Some(alias(name, array));
            }
            TyKind::Adt(def, _) if Some(def) == self.program.decls.builtins.idx => {
                return Some(basic("signed"));
            }
            TyKind::Adt(def, args) => {
                let d = self.program.sema.def(def);
                if let Some(file) = d.file {
                    let line = self.program.sources.get(file).position(d.span.start).line;
                    decl = format!(", file: !{}, line: {line}", self.debug_file(file));
                }
                let subst = self.program.decls.subst_for(def, &args);
                let previous = self.debug_open.insert(def, ty);
                let node = match self.program.decls.item(def).cloned() {
                    Some(ItemSig::Struct(sig)) => {
                        let fields = sig
                            .fields
                            .iter()
                            .map(|f| self.program.decls.instantiate(f.ty, &subst))
                            .collect::<Vec<_>>();
                        members = self.debug_fields(&layout, &fields);
                        None
                    }
                    Some(ItemSig::Enum(sig)) => {
                        let cases = sig
                            .variants
                            .iter()
                            .map(|v| {
                                (
                                    v.name.as_str(),
                                    v.tag,
                                    v.payload.map(|t| self.program.decls.instantiate(t, &subst)),
                                )
                            })
                            .collect::<Vec<_>>();
                        Some(self.debug_enum(name, &decl, &layout, sig.tag_ty, &cases))
                    }
                    _ => None,
                };
                if let Some(outer) = previous {
                    self.debug_open.insert(def, outer);
                } else {
                    self.debug_open.remove(&def);
                }
                if node.is_some() {
                    return node;
                }
            }
            TyKind::Tuple(fields) => members = self.debug_fields(&layout, &fields),
            TyKind::Optional(t) if layout.kind == LayoutKind::Niche => {
                return Some(alias(name, self.debug_type(t)));
            }
            TyKind::Optional(t) => {
                return Some(self.debug_enum(
                    name,
                    "",
                    &layout,
                    IntTy::U8,
                    &[("none", 0, None), ("some", 1, Some(t))],
                ));
            }
            TyKind::Result(t, e) => {
                return Some(self.debug_enum(
                    name,
                    "",
                    &layout,
                    IntTy::U8,
                    &[("ok", 0, Some(t)), ("err", 1, Some(e))],
                ));
            }
            TyKind::Closure(..) => {} // No stable source members for the capture record.
            TyKind::Void
            | TyKind::Never
            | TyKind::Param(_)
            | TyKind::Projection(..)
            | TyKind::Poison => return None,
        }
        Some(format!(
            "distinct !DICompositeType(tag: DW_TAG_structure_type, name: {name}{decl}, size: {bits}, align: {align}, elements: {})",
            list(&members)
        ))
    }

    fn debug_fields(&mut self, layout: &Layout, fields: &[TypeId]) -> Vec<usize> {
        let mut ids = Vec::new();
        for (f, &ty) in layout.fields.iter().zip(fields) {
            if f.size != 0 {
                let id = self.debug_type(ty);
                ids.push(self.metadata(member(&f.name, id, f.size, f.offset)));
            }
        }
        ids
    }

    /// Represent tagged layouts as the physical discriminant and overlapping
    /// payload storage. No variant is claimed to be active based on its bytes.
    fn debug_enum(
        &mut self,
        name: &str,
        decl: &str,
        layout: &Layout,
        repr: IntTy,
        cases: &[(&str, i128, Option<TypeId>)],
    ) -> String {
        let tag = self.program.decls.types.int(repr);
        let tag = self.debug_type(tag);
        let tag_bits = repr.bits();
        let mut labels = Vec::new();
        let mut fields = Vec::new();
        for &(case, value, ty) in cases {
            let label = llvm_string(case.as_bytes());
            labels.push(self.metadata(format!(
                "!DIEnumerator(name: {label}, value: {value}, isUnsigned: {})",
                !repr.signed()
            )));
            if let Some(ty) = ty {
                fields.push(ty);
            }
        }
        let enumeration = |attrs: &str| {
            format!(
                "distinct !DICompositeType(tag: DW_TAG_enumeration_type, {attrs}baseType: !{tag}, size: {tag_bits}, elements: {})",
                list(&labels)
            )
        };
        if fields.is_empty() {
            return enumeration(&format!("name: {name}{decl}, "));
        }
        let id = self.metadata(enumeration(""));
        let mut members = vec![self.metadata(member("tag", id, u64::from(tag_bits / 8), 0))];
        if let LayoutKind::Enum { payload_offset, .. } = layout.kind {
            let mut storage = layout.clone();
            for field in &mut storage.fields {
                field.offset = 0;
            }
            let fields = self.debug_fields(&storage, &fields);
            let size = layout.size - payload_offset;
            if size > 0 {
                let union = self.metadata(format!(
                    "distinct !DICompositeType(tag: DW_TAG_union_type, size: {}, elements: {})",
                    size * 8,
                    list(&fields)
                ));
                members.push(self.metadata(member("payload", union, size, payload_offset)));
            }
        }
        format!(
            "distinct !DICompositeType(tag: DW_TAG_structure_type, name: {name}{decl}, size: {}, align: {}, elements: {})",
            layout.size * 8,
            layout.align * 8,
            list(&members)
        )
    }
}
