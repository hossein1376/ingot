//! Structural Hash methods (§4.4). The state always lives at %a1. The same
//! Ingot helpers encode directly written fields and generated hashes.

use super::*;

impl BuiltinGen<'_, '_> {
    pub(super) fn hash(&mut self, ty: TypeId, ptr: &str) -> Result<(), BuildError> {
        if !self.uses_builtin(ty) {
            let symbol = global_ref(&self.user_method_symbol(ty)?);
            self.emit(format!("call void {symbol}(ptr {ptr}, ptr %a1)"));
            return Ok(());
        }
        match self.cg.program.decls.types.kind(ty).clone() {
            TyKind::Int(_) | TyKind::Bool => {
                let (value, ll) = self.load(ty, ptr)?;
                self.hash_word(&value, &ll)
            }
            TyKind::Adt(..) => {
                let (tag, ll) = self.tag_of(ty, ptr)?;
                self.hash_word(&tag, &ll)
            }
            TyKind::RawPtr(..) => {
                let value = self.load_ll("ptr", ptr);
                let bits = self.fresh_tmp();
                self.emit(format!("{bits} = ptrtoint ptr {value} to i64"));
                self.hash_word(&bits, "i64")
            }
            TyKind::Ref(_, inner) => {
                let value = self.load_ll("ptr", ptr);
                self.hash(inner, &value)
            }
            TyKind::Dyn(..) => {
                // &dyn Hash stores the data pointer and a table with its
                // sole method at slot zero. Forward the caller's state.
                let data = self.load_ll("ptr", ptr);
                let table_ptr = self.gep(ptr, 8);
                let table = self.load_ll("ptr", &table_ptr);
                let method = self.load_ll("ptr", &table);
                self.emit(format!("call void {method}(ptr {data}, ptr %a1)"));
                Ok(())
            }
            TyKind::Tuple(fields) => {
                for (index, field) in fields.into_iter().enumerate() {
                    let addr = self.field_ptr(ty, ptr, index)?;
                    self.hash(field, &addr)?;
                }
                Ok(())
            }
            TyKind::Optional(inner) => self.hash_optional(ty, inner, ptr),
            TyKind::Slice(_, elem) => {
                let (data, len) = self.slice_parts(ptr);
                self.hash_elements(elem, &data, &len)
            }
            TyKind::Array(elem, n) => {
                let Some(ConstValue::Int { value: len, .. }) =
                    self.cg.program.decls.types.const_arg_value(n)
                else {
                    return Err(BuildError::Internal("an array with no length".into()));
                };
                self.hash_elements(elem, ptr, &len.to_string())
            }
            other => Err(BuildError::Internal(format!(
                "no generated Hash for {other:?}"
            ))),
        }
    }

    fn hash_word(&mut self, value: &str, ll: &str) -> Result<(), BuildError> {
        // Preserve the original width, including two's-complement sign bits.
        // A bool (and an optional's presence bit) contributes one byte.
        let width = int_bits(ll).div_ceil(8);
        let bits = if ll == "i64" {
            value.to_owned()
        } else {
            let bits = self.fresh_tmp();
            self.emit(format!("{bits} = zext {ll} {value} to i64"));
            bits
        };
        let write = self.cg.runtime_helper("hash_word")?;
        self.emit(format!(
            "call void {write}(ptr %a1, i64 {bits}, i64 {width})"
        ));
        Ok(())
    }

    fn hash_optional(&mut self, ty: TypeId, inner: TypeId, ptr: &str) -> Result<(), BuildError> {
        self.cg.type_info(ty)?;
        let Shape::Enum {
            niche,
            variants,
            tag,
            payload_offset,
            ..
        } = self.cg.types[&ty].shape.clone()
        else {
            return Err(BuildError::Internal(
                "an optional that is not an enum".into(),
            ));
        };
        let present = self.fresh_tmp();
        if niche {
            let value = self.load_ll("ptr", ptr);
            self.emit(format!("{present} = icmp ne ptr {value}, null"));
        } else {
            let value = self.load_ll(&tag, ptr);
            let some = int_literal(&tag, variants[1].tag);
            self.emit(format!("{present} = icmp eq {tag} {value}, {some}"));
        }
        self.hash_word(&present, "i1")?;
        let some = self.fresh_label("some");
        let end = self.fresh_label("done");
        self.emit(format!("br i1 {present}, label %{some}, label %{end}"));
        self.cur = self.new_block(some);
        let payload = self.gep(ptr, payload_offset);
        self.hash(inner, &payload)?;
        self.br(&end);
        self.cur = self.new_block(end);
        Ok(())
    }

    fn hash_elements(&mut self, elem: TypeId, data: &str, len: &str) -> Result<(), BuildError> {
        if matches!(
            self.cg.program.decls.types.kind(elem),
            TyKind::Int(IntTy::U8)
        ) {
            let write = self.cg.runtime_helper("hash_bytes")?;
            self.emit(format!("call void {write}(ptr %a1, ptr {data}, i64 {len})"));
            return Ok(());
        }
        self.hash_word(len, "i64")?;
        let index = self.alloca("i64", 8);
        self.emit(format!("store i64 0, ptr {index}"));
        let head = self.fresh_label("head");
        let body = self.fresh_label("body");
        let end = self.fresh_label("done");
        self.br(&head);
        self.cur = self.new_block(head.clone());
        let i = self.load_ll("i64", &index);
        let more = self.fresh_tmp();
        self.emit(format!("{more} = icmp ult i64 {i}, {len}"));
        self.emit(format!("br i1 {more}, label %{body}, label %{end}"));
        self.cur = self.new_block(body);
        let item = self.elem_ptr_at(data, elem, &i)?;
        self.hash(elem, &item)?;
        let next = self.fresh_tmp();
        self.emit(format!("{next} = add i64 {i}, 1"));
        self.emit(format!("store i64 {next}, ptr {index}"));
        self.br(&head);
        self.cur = self.new_block(end);
        Ok(())
    }
}
