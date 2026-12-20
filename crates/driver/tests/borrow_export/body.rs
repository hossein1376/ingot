//! Extend the guarded-read encoding with receiver calls and the push catch paths.
use super::graph::*;
use ingot_cfg::*;
use ingot_diag::json::Json;
use ingot_driver::pipeline::FrontEnd;
use ingot_sema::ty::{GenericArg, IntTy, Mutability, TyKind, TypeId};
use ingot_sema::typed::FnSource;
use std::collections::BTreeMap;

pub fn mode(m: Mutability) -> Json {
    s(match m {
        Mutability::Shared => "shared",
        Mutability::Mut => "exclusive",
    })
}

fn ty(f: &FrontEnd, id: TypeId) -> Result<&'static str> {
    let types = &f.declarations.types;
    let sema = &f.resolved.sema;
    let word = |id| matches!(types.kind(id), TyKind::Int(IntTy::I64));
    match types.kind(id) {
        TyKind::Int(IntTy::I64) => Ok("i64"),
        TyKind::Bool => Ok("bool"),
        TyKind::Void => Ok("void"),
        TyKind::Int(IntTy::U8) => Ok("u8"),
        TyKind::Result(ok, err)
            if matches!(types.kind(*ok), TyKind::Void)
                && let TyKind::Adt(def, args) = types.kind(*err)
                && args.is_empty()
                && sema.qualified_name(*def) == "std.mem.AllocErr" =>
        {
            Ok("void ! std.mem.AllocErr")
        }
        TyKind::Slice(Mutability::Shared, elem) if word(*elem) => Ok("[]i64"),
        TyKind::Optional(elem) if word(*elem) => Ok("?i64"),
        TyKind::Ref(m, t)
            if let TyKind::Adt(list, args) = types.kind(*t)
                && sema.qualified_name(*list) == "std.list.List"
                && let [GenericArg::Ty(elem), GenericArg::Ty(alloc)] = args.as_slice()
                && word(*elem)
                && let TyKind::Adt(heap, params) = types.kind(*alloc)
                && params.is_empty()
                && sema.qualified_name(*heap) == "std.mem.Heap" =>
        {
            Ok(match m {
                Mutability::Shared => "&List",
                Mutability::Mut => "&mut List",
            })
        }
        other => Err(format!("unsupported type {other:?}")),
    }
}

fn payload(p: &Place) -> Result<Json> {
    match (&p.base, p.proj.as_slice()) {
        (PlaceBase::Local(l), [Projection::Payload { variant }]) if *variant <= 1 => {
            Ok(Json::Array(vec![s("move_payload"), n(l), n(variant)]))
        }
        _ => Err(format!("unsupported payload move {p:?}")),
    }
}

fn stmt(f: &FrontEnd, row: &Stmt) -> Result<Json> {
    if row.defer.is_some() {
        return Err("unsupported deferred statement".into());
    }
    match &row.kind {
        StmtKind::Assign {
            place,
            value:
                Rvalue::Borrow {
                    place: src,
                    mutability,
                    two_phase,
                },
        } if let (PlaceBase::Local(base), [Projection::Deref]) =
            (&src.base, src.proj.as_slice()) =>
        {
            Ok(Json::Array(vec![
                s("assign"),
                n(local(place)?),
                Json::Array(vec![
                    s("borrow"),
                    mode(*mutability),
                    Json::Bool(*two_phase),
                    Json::Array(vec![s("deref"), n(base)]),
                ]),
            ]))
        }
        StmtKind::Assign {
            place,
            value: Rvalue::Discriminant(src),
        } => Ok(Json::Array(vec![
            s("assign"),
            n(local(place)?),
            Json::Array(vec![s("tag"), n(local(src)?)]),
        ])),
        StmtKind::Variant {
            place,
            variant,
            name,
            holds,
        } => Ok(Json::Array(vec![
            s("variant"),
            n(local(place)?),
            n(variant),
            s(name),
            Json::Bool(*holds),
        ])),
        StmtKind::Assign {
            place,
            value: Rvalue::Use(Operand::Place(p, PlaceUse::Move)),
        } => Ok(Json::Array(vec![
            s("assign"),
            n(local(place)?),
            Json::Array(vec![s("use"), payload(p)?]),
        ])),
        StmtKind::Use(Operand::Place(p, PlaceUse::Move)) => {
            Ok(Json::Array(vec![s("discard"), payload(p)?]))
        }
        StmtKind::Use(op) => Ok(Json::Array(vec![
            s("discard"),
            operand(&f.declarations, op)?,
        ])),
        _ => statement(&f.declarations, None, row),
    }
}

fn term(
    f: &mut FrontEnd,
    cfg: &Cfg,
    t: &Terminator,
    calls: &mut BTreeMap<String, Json>,
) -> Result<Json> {
    match t {
        Terminator::Return {
            value: Some(x),
            end: None,
            is_error: false,
        } => Ok(Json::Array(vec![
            s("return"),
            operand(&f.declarations, x)?,
            Json::Null,
        ])),
        Terminator::Switch {
            value,
            cases,
            default,
        } => Ok(Json::Array(vec![
            s("switch"),
            operand(&f.declarations, value)?,
            Json::Array(
                cases
                    .iter()
                    .map(|(tag, b)| Json::Array(vec![s(&tag.to_string()), n(b)]))
                    .collect(),
            ),
            n(default),
        ])),
        Terminator::Call {
            target:
                CallTarget::Fn {
                    fn_ref,
                    automatic_exclusive,
                    ..
                },
            args,
            dest: Some(out),
            next,
        } => {
            let FnSource::Inherent {
                impl_def,
                impl_args,
            } = &fn_ref.source
            else {
                return Err("unsupported call source".into());
            };
            let name = f.resolved.sema.qualified_name(fn_ref.def);
            let (receiver, result, from) = match name.as_str() {
                "std.list.impl.items" => ("&List", "[]i64", true),
                "std.list.impl.len" => ("&List", "i64", false),
                "std.list.impl.pop" => ("&mut List", "?i64", false),
                "std.list.impl.push" => ("&mut List", "void ! std.mem.AllocErr", false),
                _ => return Err(format!("unsupported callee {name}")),
            };
            let d = &mut f.declarations;
            let sig = d.fn_sig(fn_ref.def).ok_or("missing callee")?.clone();
            let [param, rest @ ..] = sig.params.as_slice() else {
                return Err("missing receiver".into());
            };
            let [Operand::Place(arg, usage), tail @ ..] = args.as_slice() else {
                return Err("missing receiver argument".into());
            };
            let arg = local(arg)?;
            let dst = local(out)?;
            let subst = d.subst_for(*impl_def, impl_args);
            let input = d.types.subst(param.ty, &subst);
            let output = d.types.subst(sig.ret, &subst);
            let error = sig.error.map(|id| d.types.subst(id, &subst));
            let dest_ty = cfg.local(dst).ty;
            let item = if name == "std.list.impl.push" {
                let ([item], [op @ Operand::Place(p, PlaceUse::Copy)], Some(err)) =
                    (rest, tail, error)
                else {
                    return Err("expected push with copied item and error type".into());
                };
                let item_ty = d.types.subst(item.ty, &subst);
                if item.into.is_some()
                    || item_ty != cfg.local(local(p)?).ty
                    || !matches!(d.types.kind(item_ty), TyKind::Int(IntTy::I64))
                    || !matches!(d.types.kind(dest_ty), TyKind::Result(ok, e) if (*ok, *e) == (output, err))
                {
                    return Err("unsupported push item or result".into());
                }
                Some(operand(d, op)?)
            } else if rest.is_empty() && tail.is_empty() && error.is_none() && output == dest_ty {
                None
            } else {
                return Err(format!("unsupported arguments or result of {name}"));
            };
            let origins = match sig.from.as_slice() {
                [] => false,
                [o] if o.param == Some(0) && !o.inner && !o.is_static => true,
                _ => return Err("unsupported from clause".into()),
            };
            if !fn_ref.args.is_empty()
                || sig.parent != Some(*impl_def)
                || !sig.is_method()
                // This wire fragment only represents implicit exclusive receivers.
                || *automatic_exclusive != (receiver == "&mut List")
                || sig.mods.unsafe_
                || sig.variadic
                || sig.mods.waitable
                || sig.abi.is_some()
                || param.into.is_some()
                || origins != from
                || cfg.local(arg).ty != input
                || ty(f, input)? != receiver
                || ty(f, dest_ty)? != result
            {
                return Err(format!("unsupported instantiated signature of {name}"));
            }
            let kind = match usage {
                PlaceUse::Copy if receiver == "&List" => "copy",
                PlaceUse::Move if receiver == "&mut List" => "move",
                _ => return Err("unsupported receiver passing mode".into()),
            };
            let mut call = vec![s("call"), s(&name), Json::Array(vec![s(kind), n(arg)])];
            let signature = if let Some(item) = item {
                call.push(item);
                obj([
                    ("receiver", s(receiver)),
                    ("item", s("i64")),
                    ("return", s("void")),
                    ("error", s("std.mem.AllocErr")),
                    ("from", Json::Null),
                ])
            } else {
                obj([
                    ("receiver", s(receiver)),
                    ("return", s(result)),
                    ("from", if origins { n(0) } else { Json::Null }),
                ])
            };
            calls.insert(name, signature);
            call.extend([n(dst), n(next)]);
            Ok(Json::Array(call))
        }
        Terminator::Return { is_error: true, .. } => Err("unsupported failure".into()),
        _ => terminator(&f.declarations, t),
    }
}

pub fn project(f: &mut FrontEnd, cfg: &Cfg) -> Result<Graph> {
    let problems = cfg.validate();
    if !problems.is_empty() {
        return Err(format!("invalid CFG {problems:?}"));
    }
    let owner = cfg.key.owner;
    let sig = f.declarations.fn_sig(owner).ok_or("expected function")?;
    if cfg.key.body != BodyKey::Item
        || cfg.closure_ty.is_some()
        || !cfg.closure_fields.is_empty()
        || f.resolved.sema.def(owner).file != Some(cfg.file)
        || sig.parent.is_some()
        || sig.mods.unsafe_
        || sig.mods.waitable
        || sig.mods.kernel
        || sig.abi.is_some()
        || sig.variadic
        || sig.reduce.is_some()
        || !f.declarations.generics_of(owner).is_empty()
        || !sig.from.is_empty()
        || sig.error.is_some()
        || cfg.error.is_some()
        || sig.ret != cfg.ret
        || ty(f, cfg.ret)? != "i64"
        || !matches!(cfg.params.as_slice(), [0] | [0, 1])
        || sig.params.len() != cfg.params.len()
    {
        return Err("unsupported caller signature".into());
    }
    let function_span = sig.span;
    let mut params = vec![];
    for (i, param) in sig.params.iter().enumerate() {
        let l = cfg.locals.get(i).ok_or("missing parameter")?;
        let name = ty(f, param.ty)?;
        if param.into.is_some()
            || param.ty != l.ty
            || l.kind != LocalKind::Param
            || name != ["&mut List", "i64"][i]
        {
            return Err("unsupported parameter".into());
        }
        params.push(Json::Array(vec![n(i), s(name)]));
    }
    let mut locals = vec![];
    let mut local_map = vec![];
    for (i, l) in cfg.locals.iter().enumerate() {
        let kind = match l.kind {
            LocalKind::Param if i < cfg.params.len() => "param",
            LocalKind::User => "user",
            LocalKind::Temp => "temp",
            _ => return Err(format!("unsupported local {i}")),
        };
        locals.push(Json::Array(vec![s(kind), s(ty(f, l.ty)?)]));
        local_map.push(Json::Array(vec![
            l.name.as_deref().map_or(Json::Null, s),
            span(l.span),
            span(l.decl_span),
        ]));
    }
    let mut calls = BTreeMap::new();
    let mut blocks = vec![];
    for (b, block) in cfg.blocks.iter().enumerate() {
        let mut code = vec![];
        for (i, row) in block.stmts.iter().enumerate() {
            code.push(Instruction {
                op: stmt(f, row).map_err(|e| format!("site [{b},{i}]: {e}"))?,
                span: row.span,
                read: row.read_span,
            });
        }
        code.push(Instruction {
            op: term(f, cfg, &block.term, &mut calls)
                .map_err(|e| format!("block {b} terminator: {e}"))?,
            span: block.term_span,
            read: None,
        });
        blocks.push(code);
    }
    // The original two-parameter snapshots use v1. Keep push and its result in v2.
    if calls.contains_key("std.list.impl.push") != (cfg.params == [0]) {
        return Err("unsupported caller and callee combination".into());
    }
    let interface = obj([
        ("function", s(&f.resolved.sema.qualified_name(owner))),
        ("List", s("std.list.List[i64,std.mem.Heap]")),
        ("params", Json::Array(params)),
        ("return", s("i64")),
        ("callees", Json::Object(calls.into_iter().collect())),
    ]);
    Ok(Graph {
        interface,
        entry: cfg.entry,
        locals: Json::Array(locals),
        blocks,
        local_map: Json::Array(local_map),
        function_span,
    })
}
