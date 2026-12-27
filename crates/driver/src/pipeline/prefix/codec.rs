//! Private schema shared by the build script and the driver. Only the
//! matching compiler's embedded bytes are read, never files or user data.
//! Encode fields and enum tags explicitly, independent of Rust layout.

use ingot_diag::source::Span;
use ingot_sema::defs::*;
use ingot_sema::hir::*;
use ingot_syntax::ast::{AssignOp, BinOp, FnMods, StructKind, UnOp};
use ingot_syntax::token::{ScalarTy, VectorTy};
use std::collections::{BTreeMap, BTreeSet};

pub trait Data: Sized {
    fn write(&self, out: &mut Vec<u8>);
    fn read(src: &mut &[u8]) -> Option<Self>;
}

pub fn bytes<'a>(src: &mut &'a [u8]) -> Option<&'a [u8]> {
    let n = usize::read(src)?;
    src.split_off(..n)
}

impl Data for String {
    fn write(&self, out: &mut Vec<u8>) {
        self.len().write(out);
        out.extend_from_slice(self.as_bytes());
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        String::from_utf8(bytes(src)?.to_vec()).ok()
    }
}

impl Data for bool {
    fn write(&self, out: &mut Vec<u8>) {
        out.push(u8::from(*self));
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        match u8::read(src)? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }
}

macro_rules! fixed {
    ($($ty:ty),*) => {$(
        impl Data for $ty {
            fn write(&self, out: &mut Vec<u8>) {
                out.extend_from_slice(&self.to_le_bytes());
            }
            fn read(src: &mut &[u8]) -> Option<Self> {
                Some(Self::from_le_bytes(*src.split_off(..std::mem::size_of::<Self>())?.first_chunk()?))
            }
        }
    )*};
}

fixed!(u8, u16, u64, u128, f64);

// Most IDs and lengths fit in one or two bytes. Use the same encoding
// on the build host and the compiler host, including for source spans.
macro_rules! small {
    ($($ty:ty),*) => {$(
        impl Data for $ty {
            fn write(&self, out: &mut Vec<u8>) {
                match *self {
                    0..=253 => out.push(*self as u8),
                    254..=65535 => {
                        out.push(254);
                        (*self as u16).write(out);
                    }
                    _ => {
                        out.push(255);
                        (*self as u64).write(out);
                    }
                }
            }
            fn read(src: &mut &[u8]) -> Option<Self> {
                match u8::read(src)? {
                    255 => Self::try_from(u64::read(src)?).ok(),
                    254 => Some(Self::from(u16::read(src)?)),
                    n => Some(Self::from(n)),
                }
            }
        }
    )*};
}

small!(usize, u32);

impl<T: Data> Data for Box<T> {
    fn write(&self, out: &mut Vec<u8>) {
        (**self).write(out);
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some(Box::new(T::read(src)?))
    }
}

impl<T: Data> Data for Option<T> {
    fn write(&self, out: &mut Vec<u8>) {
        self.is_some().write(out);
        if let Some(x) = self {
            x.write(out);
        }
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some(if bool::read(src)? {
            Some(T::read(src)?)
        } else {
            None
        })
    }
}

impl<T: Data> Data for Vec<T> {
    fn write(&self, out: &mut Vec<u8>) {
        self.len().write(out);
        for x in self {
            x.write(out);
        }
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        let n = usize::read(src)?;
        // Every encoded value consumes at least one byte.
        if n > src.len() {
            return None;
        }
        let mut v = Vec::with_capacity(n);
        for _ in 0..n {
            v.push(T::read(src)?);
        }
        Some(v)
    }
}

impl<K: Data + Ord, V: Data> Data for BTreeMap<K, V> {
    fn write(&self, out: &mut Vec<u8>) {
        self.len().write(out);
        for (k, v) in self {
            k.write(out);
            v.write(out);
        }
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some(Vec::<(K, V)>::read(src)?.into_iter().collect())
    }
}

impl<T: Data + Ord> Data for BTreeSet<T> {
    fn write(&self, out: &mut Vec<u8>) {
        self.len().write(out);
        for k in self {
            k.write(out);
        }
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some(Vec::<T>::read(src)?.into_iter().collect())
    }
}

impl<A: Data, B: Data> Data for (A, B) {
    fn write(&self, out: &mut Vec<u8>) {
        self.0.write(out);
        self.1.write(out);
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some((A::read(src)?, B::read(src)?))
    }
}

impl<A: Data, B: Data, C: Data> Data for (A, B, C) {
    fn write(&self, out: &mut Vec<u8>) {
        self.0.write(out);
        self.1.write(out);
        self.2.write(out);
    }
    fn read(src: &mut &[u8]) -> Option<Self> {
        Some((A::read(src)?, B::read(src)?, C::read(src)?))
    }
}

// Keep the field/variant lists exhaustive so changes to HIR require a
// matching codec change at compile time. Both directions share field order.
macro_rules! ids {
    ($($id:ident),*) => {$(
        impl Data for $id {
            fn write(&self, out: &mut Vec<u8>) { self.0.write(out) }
            fn read(src: &mut &[u8]) -> Option<Self> { Some(Self(u32::read(src)?)) }
        }
    )*};
}

macro_rules! record {
    ($ty:ident { $($field:ident),* }) => {
        impl Data for $ty {
            fn write(&self, out: &mut Vec<u8>) {
                let Self { $($field),* } = self;
                $($field.write(out);)*
            }
            fn read(src: &mut &[u8]) -> Option<Self> {
                Some(Self { $($field: Data::read(src)?),* })
            }
        }
    };
}

macro_rules! sum {
    ($ty:ident { $($name:ident $(($value:ident))? $({$($field:ident),*})?),* }) => {
        impl Data for $ty {
            fn write(&self, out: &mut Vec<u8>) {
                #[repr(u8)]
                enum Tag { $($name),* }
                match self {
                    $(Self::$name $(($value))? $({ $($field),* })? => {
                        out.push(Tag::$name as u8);
                        $($value.write(out);)?
                        $($($field.write(out);)*)?
                    })*
                }
            }
            fn read(src: &mut &[u8]) -> Option<Self> {
                #[repr(u8)]
                enum Tag { $($name),* }
                match u8::read(src)? {
                    $(tag if tag == Tag::$name as u8 => {
                        $(let $value = Data::read(src)?;)?
                        Some(Self::$name $(($value))? $({ $($field: Data::read(src)?),* })?)
                    })*
                    _ => None,
                }
            }
        }
    };
}

ids!(
    DefId, PackageId, ModuleId, ExprId, StmtId, BlockId, PatId, LocalId
);
record!(Span { start, end });
sum!(ScalarTy {
    I8,
    I16,
    I32,
    I64,
    U8,
    U16,
    U32,
    U64,
    F32,
    F64,
    Bool,
    Void,
    Never
});
record!(VectorTy { elem, lanes });
record!(FnMods {
    public,
    pkg,
    inline,
    noinline,
    unsafe_,
    export,
    kernel,
    waitable
});
sum!(StructKind {
    Plain,
    Copy,
    Linear
});
sum!(AssignOp {
    Assign,
    Add,
    Sub,
    Mul,
    Div,
    Rem,
    AddWrap,
    SubWrap,
    MulWrap,
    AddSat,
    SubSat,
    MulSat,
    BitAnd,
    BitOr,
    BitXor,
    Shl,
    Shr
});
sum!(UnOp {
    Neg,
    NegWrap,
    Not,
    BitNot,
    Borrow,
    BorrowMut,
    Try
});
sum!(BinOp {
    Add,
    Sub,
    Mul,
    Div,
    Rem,
    AddWrap,
    SubWrap,
    MulWrap,
    AddSat,
    SubSat,
    MulSat,
    BitAnd,
    BitOr,
    BitXor,
    Shl,
    Shr,
    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    And,
    Or
});
sum!(Vis { Private, Pkg, Pub });
sum!(Ns { Value, Type });
sum!(Builtin { Scalar(x), Vector(x), Option, Result, Idx, Idx2, Idx3, Executor, Grid, GridMut,
    Copy, Discard, Send, Sync, Owned, AtomicValue, Int, SInt, UInt, Float, Num, Fn, FnMut,
    FnOnce });
sum!(DefKind { Package, Module, Fn, ExternFn, Struct, Enum, Variant, Field, Interface,
    AssocType, Impl, Const, Static, TypeAlias, GenericParam { is_const }, SelfTy, Test { bench
    }, Builtin(x), Poison });
record!(Def {
    kind,
    name,
    span,
    file,
    module,
    vis,
    parent
});
sum!(ImportTarget { Module(x), Item(x), Poison });
record!(ImportBinding {
    name,
    span,
    name_span,
    target,
    used
});
record!(ModuleData {
    id,
    path,
    package,
    def,
    file,
    poisoned,
    values,
    types,
    poison_names,
    poison_items,
    imports,
    import_names,
    when_mentions,
    items
});
record!(PackageData {
    name,
    def,
    root,
    modules
});
sum!(Res { Def(x), Local(x), Poison });
sum!(LocalKind {
    Param,
    Let,
    For,
    Catch,
    Capture,
    Scope
});
record!(Local {
    name,
    span,
    kind,
    mutable,
    read
});
record!(Ty { kind, span });
sum!(TyKind { Path(x), Borrow { mutable, inner }, Slice { mutable, elem }, Array { len, elem },
    Ptr { mutable, inner }, Optional(x), Tuple(x), Fn { ext, params, ret, error }, Dyn {
    interface, mutable }, Poison });
record!(PathRef {
    res,
    segments,
    args,
    args_span,
    fn_sig,
    assoc,
    span
});
record!(FnSig {
    params,
    ret,
    error,
    span
});
sum!(GenericArg { Ty(x), Const(x) });
record!(Expr { kind, span });
record!(OffsetOf {
    ty,
    field,
    field_span,
    module
});
sum!(ExprKind { OffsetOf(x), Int { value, negative, text }, Float(x), Str(x), CStr(x), Bool(x),
    Path(x), Block(x), Builtin { name, type_arg, args }, Unary { op, expr, op_span }, Binary {
    op, lhs, rhs, op_span }, Call { callee, args, args_span }, Index { base, index, bracket },
    Slice { base, lo, hi, bracket }, Field { base, name, name_span }, TupleField { base, index
    }, Deref { base, op_span }, TypeApply { base, args }, Cast { expr, ty, as_span }, StructLit
    { ty, fields, braces }, StructShorthand { fields, braces }, EnumLit { ty, variant,
    variant_span, payload }, ArrayLit { len, elem, elems }, Range { lo, hi, inclusive },
    Tuple(x), Paren(x), If { cond, then, otherwise }, Match { scrutinee, arms }, Closure(x),
    Catch { value, binding, binding_span, handler, catch_span }, Orelse { value, handler,
    orelse_span }, Spawn { call, scope }, Dispatch { call, domain, executor }, Unsafe { reason,
    reason_span, body }, Poison });
record!(FieldInit {
    name,
    name_span,
    value
});
record!(Cond {
    expr,
    let_pattern,
    span
});
sum!(Handler { Expr(x), Block(x) });
record!(Arm {
    patterns,
    is_else,
    guard,
    body,
    span
});
sum!(ArmBody { Block(x), Expr(x) });
record!(Capture {
    name,
    span,
    shared,
    mutable,
    outer,
    local
});
record!(Closure {
    captures,
    params,
    ret,
    error,
    body,
    span
});
record!(Pat { kind, span });
sum!(PatKind { Wild, Bind { local }, Literal(x), Range { lo, hi, inclusive }, Variant { ty,
    name, name_span, payload }, Tuple(x), Struct { ty, fields, rest, rest_span }, Poison });
record!(FieldPat {
    name,
    name_span,
    pattern
});
record!(Stmt { kind, span });
record!(Block { stmts, span });
record!(Label { name, span });
record!(ForVar { name, span, local });
record!(SelectArm {
    is_else,
    pattern,
    call,
    body,
    span
});
sum!(StmtKind { Let { mutable, pattern, ty, init }, Assign { place, op, value }, Discard(x),
Expr(x), Return(x), Fail(x), Break { label, target }, Continue { label, target }, Defer {
err, body }, Block(x), If { cond, then, otherwise }, While { label, cond, body }, Loop {
label, body }, For { par, grain, label, vars, index, iter, range_end, step, body }, Match {
scrutinee, arms }, Scope { name, name_span, local, body }, Spawn { call, scope }, Dispatch
{ call, domain, executor }, Select { arms }, Unsafe { reason, reason_span, body }, Poison
});
record!(GenericParam {
    def,
    name,
    name_span,
    is_const,
    bounds,
    projections,
    const_ty,
    span
});
record!(ProjectionClause {
    root_span,
    name,
    span,
    bounds
});
record!(Param {
    name,
    name_span,
    ty,
    into,
    local,
    span
});
record!(Origin {
    name,
    inner,
    is_static,
    span,
    param
});
record!(FnArenas {
    expr,
    stmt,
    pat,
    local
});
record!(FnItem {
    arenas,
    def,
    name,
    name_span,
    mods,
    generics,
    params,
    ret,
    error,
    from,
    reduce,
    reduce_span,
    variadic,
    abi,
    body,
    span
});
record!(FieldItem {
    def,
    name,
    name_span,
    public,
    pkg,
    ty,
    align,
    span
});
record!(StructItem {
    def,
    kind,
    generics,
    fields,
    align,
    span
});
record!(VariantItem {
    def,
    name,
    name_span,
    payload,
    from,
    value,
    span
});
record!(EnumItem {
    def,
    copy,
    tag,
    generics,
    variants,
    span
});
record!(InterfaceItem {
    def,
    generics,
    bounds,
    self_def,
    members,
    span
});
record!(ImplItem {
    def,
    unsafe_,
    generics,
    interface,
    target,
    self_def,
    members,
    span
});
record!(ConstItem {
    def,
    ty,
    value,
    span
});
record!(StaticItem {
    def,
    ty,
    align,
    value,
    span
});
record!(AliasItem {
    def,
    generics,
    ty,
    span
});
record!(TestItem {
    def,
    name,
    bench,
    body,
    span
});
record!(ExternItem {
    abi,
    abi_span,
    functions,
    span
});
sum!(Item { Fn(x), Struct(x), Enum(x), Interface(x), Impl(x), Const(x), Static(x), Alias(x),
    Test(x) });
record!(ModuleItems {
    module,
    items,
    externs
});
type ArenaRange = std::ops::Range<FnArenas>;
record!(ArenaRange { start, end });

// The build script writes these sections. Only the driver reads them.
#[allow(dead_code)]
pub fn encode(sema: &Sema, pkg: &Package) -> (Vec<u8>, Vec<u8>) {
    let mut header = Vec::new();
    sema.defs.write(&mut header);
    sema.modules.write(&mut header);
    sema.packages.write(&mut header);
    sema.module_paths.write(&mut header);
    let Package {
        name,
        modules,
        items,
        exprs,
        stmts,
        blocks,
        pats,
        locals,
    } = pkg;
    name.write(&mut header);
    modules.write(&mut header);
    items.write(&mut header);
    let mut arenas = Vec::new();
    exprs.write(&mut arenas);
    stmts.write(&mut arenas);
    blocks.write(&mut arenas);
    pats.write(&mut arenas);
    locals.write(&mut arenas);
    (header, arenas)
}

pub fn decode(mut header: &[u8], mut arenas: &[u8]) -> Option<(Sema, Package)> {
    let sema = Sema::from_arenas(
        Data::read(&mut header)?,
        Data::read(&mut header)?,
        Data::read(&mut header)?,
        Data::read(&mut header)?,
    );
    let pkg = Package {
        name: Data::read(&mut header)?,
        modules: Data::read(&mut header)?,
        items: Data::read(&mut header)?,
        exprs: Data::read(&mut arenas)?,
        stmts: Data::read(&mut arenas)?,
        blocks: Data::read(&mut arenas)?,
        pats: Data::read(&mut arenas)?,
        locals: Data::read(&mut arenas)?,
    };
    (header.is_empty() && arenas.is_empty()).then_some((sema, pkg))
}
