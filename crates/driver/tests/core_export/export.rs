//! Typed CFG projection shared by the snapshot test and the developer example.
//! See docs/impl/core-export.md.
use super::graph::*;
use ingot_cfg::*;
use ingot_diag::json::Json;
use ingot_diag::source::Span;
use ingot_driver::pipeline::Analysis;
use ingot_sema::sigs::{Declarations, ItemSig};
use ingot_sema::ty::{IntTy, Mutability, TyKind, TypeId};

fn ty(d: &Declarations, error: TypeId, id: TypeId) -> Result<Json> {
    match d.types.kind(id) {
        TyKind::Int(IntTy::I64) => Ok(s("i64")),
        TyKind::Bool => Ok(s("bool")),
        TyKind::Slice(Mutability::Shared, elem)
            if matches!(d.types.kind(*elem), TyKind::Int(IntTy::I64)) =>
        {
            Ok(s("[]i64"))
        }
        TyKind::Adt(..) if id == error => Ok(s("error")),
        other => Err(format!("unsupported type {other:?}")),
    }
}

fn interface(
    front: &ingot_driver::pipeline::FrontEnd,
    cfg: &Cfg,
    error: TypeId,
) -> Result<(Json, Span)> {
    let d = &front.declarations;
    let sema = &front.resolved.sema;
    let owner = cfg.key.owner;
    let Some(ItemSig::Fn(sig)) = d.items.get(&owner) else {
        return Err("unsupported non-function".into());
    };
    if cfg.key.body != BodyKey::Item
        || cfg.closure_ty.is_some()
        || !cfg.closure_fields.is_empty()
        || sig.parent.is_some()
        || sig.abi.is_some()
        || sig.variadic
        || sig.mods.unsafe_
        || sig.mods.waitable
        || sig.mods.kernel
        || sig.reduce.is_some()
        || !sig.from.is_empty()
        || d.generics.get(&owner).is_some_and(|g| !g.is_empty())
        || sig.error != cfg.error
        || sig.ret != cfg.ret
        || sig.params.len() != cfg.params.len()
        || sema.def(owner).file != Some(cfg.file)
    {
        return Err("unsupported or inconsistent function signature".into());
    }
    let TyKind::Adt(def, args) = d.types.kind(error) else {
        return Err("unsupported error type".into());
    };
    let Some(ItemSig::Enum(e)) = d.items.get(def) else {
        return Err("expected error enum".into());
    };
    let [variant] = e.variants.as_slice() else {
        return Err("expected one error variant".into());
    };
    if !e.copy || !args.is_empty() || variant.payload.is_some() || variant.name != "outside" {
        return Err("unsupported error variant".into());
    }

    let mut params = vec![];
    for (p, &id) in sig.params.iter().zip(&cfg.params) {
        let l = cfg.locals.get(id as usize).ok_or("missing parameter")?;
        if p.into.is_some() || p.ty != l.ty || l.kind != LocalKind::Param {
            return Err("unsupported or inconsistent parameter".into());
        }
        params.push(Json::Array(vec![n(id), ty(d, error, p.ty)?]));
    }
    let ret = ty(d, error, cfg.ret)?;
    if params.len() != 2
        || ty(d, error, sig.params[0].ty)? != s("[]i64")
        || ty(d, error, sig.params[1].ty)? != s("i64")
        || ret != s("i64")
    {
        return Err("unsupported contract signature".into());
    }
    let interface = obj([
        ("function", s(&sema.qualified_name(owner))),
        ("params", Json::Array(params)),
        ("return", ret),
        (
            "error",
            obj([
                ("type", s(&sema.qualified_name(*def))),
                ("variant", s(&variant.name)),
                ("tag_type", s(e.tag_ty.name())),
                ("tag", s(&variant.tag.to_string())),
            ]),
        ),
        ("contract", s("ReadAt.contract")),
        (
            "requires",
            Json::Array(vec![
                s("ReadAt.i64"),
                s("Slices.represents"),
                s("stable_slice"),
            ]),
        ),
    ]);
    Ok((interface, sig.span))
}

fn project(a: &Analysis, cfg: &Cfg) -> Result<Graph> {
    let front = a.front_end.as_ref().ok_or("missing front end")?;
    let d = &front.declarations;
    let Some(error) = cfg.error else {
        return Err("expected fallible function".into());
    };
    let (interface, function_span) = interface(front, cfg, error)?;
    let mut locals = vec![];
    let mut local_map = vec![];
    for (i, l) in cfg.locals.iter().enumerate() {
        let kind = match l.kind {
            LocalKind::Param if cfg.params.contains(&(i as Local)) => "param",
            LocalKind::Temp => "temp",
            _ => return Err(format!("unsupported local {i}: {:?}", l.kind)),
        };
        locals.push(Json::Array(vec![s(kind), ty(d, error, l.ty)?]));
        local_map.push(Json::Array(vec![
            l.name.as_deref().map_or(Json::Null, s),
            span(l.span),
            span(l.decl_span),
        ]));
    }
    let mut blocks = vec![];
    for (b, block) in cfg.blocks.iter().enumerate() {
        let mut code = vec![];
        for (i, stmt) in block.stmts.iter().enumerate() {
            let op = statement(d, Some(error), stmt)
                .map_err(|e| format!("block {b} statement {i}: {e}"))?;
            code.push(Instruction {
                op,
                span: stmt.span,
                read: stmt.read_span,
            });
        }
        let op = terminator(d, &block.term).map_err(|e| format!("block {b}: {e}"))?;
        code.push(Instruction {
            op,
            span: block.term_span,
            read: None,
        });
        blocks.push(code);
    }
    let problems = cfg.validate();
    if !problems.is_empty() {
        return Err(format!("invalid CFG: {problems:?}"));
    }
    Ok(Graph {
        interface,
        entry: cfg.entry,
        locals: Json::Array(locals),
        blocks,
        local_map: Json::Array(local_map),
        function_span,
    })
}

pub fn pair(a: &Analysis, before: &Cfg, after: &Cfg) -> Result<[String; 2]> {
    if !a.accepted() {
        return Err("analysis was not accepted".into());
    }
    if before.key != after.key || before.file != after.file {
        return Err("mismatched CFG identity".into());
    }
    let mut old = project(a, before).map_err(|e| format!("before: {e}"))?;
    let new = project(a, after).map_err(|e| format!("after: {e}"))?;

    // A single T01 and indexed copy make alignment unambiguous. No inference
    // about dominance, operand equality or safety follows from this pairing.
    let mut checks = vec![];
    let mut loads = vec![];
    for (b, block) in before.blocks.iter().enumerate() {
        for (i, stmt) in block.stmts.iter().enumerate() {
            match &stmt.kind {
                StmtKind::Check(_) => checks.push((b, i)),
                StmtKind::Assign {
                    value: Rvalue::Use(Operand::Place(p, _)),
                    ..
                } if !p.proj.is_empty() => loads.push((b, i)),
                _ => {}
            }
        }
    }
    let (&[(b, i)], &[(lb, li)]) = (checks.as_slice(), loads.as_slice()) else {
        return Err("unsupported pair: expected one original T01 and one indexed copy".into());
    };
    let check = old.blocks[b][i].op.clone();
    let source = old.source_map(a, before.file);
    let original = old.body(None);
    let removed = !after
        .blocks
        .iter()
        .flat_map(|block| &block.stmts)
        .any(|stmt| matches!(stmt.kind, StmtKind::Check(_)));
    if removed {
        old.blocks[b].remove(i);
    }
    if old != new {
        return Err("phase 10 changed more than the check".into());
    }

    let transformed = new.body(removed.then_some((b, i)));
    let fingerprint = |body: &Json| {
        digest(
            Json::Array(vec![new.interface.clone(), body.clone()])
                .to_text()
                .as_bytes(),
        )
    };
    let evidence = obj([
        ("before_sha256", fingerprint(&original)),
        ("after_sha256", fingerprint(&transformed)),
        ("check_site", Json::Array(vec![n(b), n(i)])),
        ("check", check),
        ("load_site", Json::Array(vec![n(lb), n(li)])),
        ("decision", s(if removed { "removed" } else { "retained" })),
    ]);
    let artifact = |phase: &str, body| {
        let value = obj([
            ("schema", s("ingot.read_at.v1")),
            ("target", s(&a.target)),
            ("phase", s(phase)),
            ("interface", new.interface.clone()),
            ("body", body),
            ("evidence", evidence.clone()),
            ("source_map", source.clone()),
        ]);
        pretty(&value, 0) + "\n"
    };
    Ok([artifact("before", original), artifact("after", transformed)])
}
