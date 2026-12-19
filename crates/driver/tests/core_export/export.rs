//! Test-only projection of the typed CFG pair. See docs/impl/core-export.md.
use ingot_cfg::*;
use ingot_diag::json::Json;
use ingot_diag::source::Span;
use ingot_driver::{pipeline::Analysis, sha256};
use ingot_sema::sigs::{Declarations, ItemSig};
use ingot_sema::ty::{IntTy, Mutability, TyKind, TypeId};
use ingot_syntax::ast::BinOp;

type Result<T> = std::result::Result<T, String>;

fn obj<const N: usize>(fields: [(&str, Json); N]) -> Json {
    Json::Object(
        fields
            .into_iter()
            .map(|(k, v)| (k.to_string(), v))
            .collect(),
    )
}

fn s(text: &str) -> Json {
    Json::String(text.into())
}

fn n(value: impl ToString) -> Json {
    Json::Number(value.to_string())
}

fn span(value: Span) -> Json {
    Json::Array(vec![n(value.start), n(value.end)])
}

fn digest(bytes: &[u8]) -> Json {
    s(&sha256::hex(&sha256::digest(bytes)))
}

fn local(place: &Place) -> Result<Local> {
    match place.base {
        PlaceBase::Local(id) if place.proj.is_empty() => Ok(id),
        _ => Err(format!("unsupported place {place:?}")),
    }
}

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

fn operand(d: &Declarations, op: &Operand) -> Result<Json> {
    Ok(Json::Array(match op {
        Operand::Place(p, PlaceUse::Copy) => vec![s("copy"), n(local(p)?)],
        Operand::Const(Const::Bool(b)) => vec![s("bool"), Json::Bool(*b)],
        Operand::Const(Const::Int { ty, value })
            if matches!(d.types.kind(*ty), TyKind::Int(IntTy::I64))
                && IntTy::I64.contains(*value) =>
        {
            vec![s("i64"), s(&value.to_string())]
        }
        _ => return Err(format!("unsupported operand {op:?}")),
    }))
}

// Only one projection form is expressible. Keep the actual index operand,
// including the copy from the snapshot local, independent of the check.
fn rvalue(d: &Declarations, error: TypeId, value: &Rvalue) -> Result<Json> {
    Ok(Json::Array(match value {
        Rvalue::Use(Operand::Place(p, PlaceUse::Copy))
            if let (PlaceBase::Local(base), [Projection::Index(index)]) =
                (&p.base, p.proj.as_slice()) =>
        {
            vec![s("copy_index"), n(base), operand(d, index)?]
        }
        Rvalue::Use(op) => vec![s("use"), operand(d, op)?],
        Rvalue::SliceLen(p) => vec![s("len"), n(local(p)?)],
        Rvalue::Binary {
            op: op @ (BinOp::Lt | BinOp::Ge),
            lhs,
            rhs,
        } => vec![s(op.symbol()), operand(d, lhs)?, operand(d, rhs)?],
        Rvalue::Aggregate {
            kind: AggregateKind::Variant { index: 0, enum_ty },
            ty,
            fields,
            ..
        } if *enum_ty == error && *ty == error && fields.is_empty() => {
            vec![s("variant"), s("error"), n(0)]
        }
        _ => return Err(format!("unsupported rvalue {value:?}")),
    }))
}

fn statement(d: &Declarations, error: TypeId, stmt: &Stmt) -> Result<Json> {
    if stmt.defer.is_some() {
        return Err("unsupported deferred statement".into());
    }
    Ok(Json::Array(match &stmt.kind {
        StmtKind::StorageStart(l) => vec![s("start"), n(l)],
        StmtKind::StorageEnd(l) => vec![s("end"), n(l)],
        StmtKind::Assign { place, value } => {
            vec![s("assign"), n(local(place)?), rvalue(d, error, value)?]
        }
        StmtKind::Check(Check {
            kind: kind @ CheckKind::Bounds(BoundsKind::Index),
            place: Some(base),
            lo: Some(index),
            hi: None,
            operands,
            places,
            ty: None,
            ty_name: None,
            op: None,
            span,
        }) if operands.is_empty() && places.is_empty() && *span == stmt.span => vec![
            s("check"),
            s(check_trap(*kind).code()),
            n(local(base)?),
            operand(d, index)?,
        ],
        other => return Err(format!("unsupported statement {other:?}")),
    }))
}

fn terminator(d: &Declarations, term: &Terminator) -> Result<Json> {
    Ok(Json::Array(match term {
        Terminator::Goto(b) => vec![s("goto"), n(b)],
        Terminator::Branch {
            cond,
            then_block,
            else_block,
        } => vec![s("branch"), operand(d, cond)?, n(then_block), n(else_block)],
        Terminator::Return {
            value: Some(value),
            is_error,
            end: Some(end),
        } => vec![
            s(if *is_error { "fail" } else { "return" }),
            operand(d, value)?,
            n(end),
        ],
        _ => return Err(format!("unsupported terminator {term:?}")),
    }))
}

#[derive(PartialEq)]
struct Instruction {
    op: Json,
    span: Span,
    read: Option<Span>,
}

#[derive(PartialEq)]
struct Graph {
    interface: Json,
    entry: Block,
    locals: Json,
    blocks: Vec<Vec<Instruction>>,
    local_map: Json,
    function_span: Span,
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
            let op =
                statement(d, error, stmt).map_err(|e| format!("block {b} statement {i}: {e}"))?;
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

type Site = (usize, usize);

impl Graph {
    // Phase 10 leaves a hole at the original site when the check disappears.
    fn body(&self, gap: Option<Site>) -> Json {
        let blocks = self
            .blocks
            .iter()
            .enumerate()
            .map(|(b, block)| {
                Json::Array(
                    block
                        .iter()
                        .enumerate()
                        .map(|(i, inst)| {
                            let shift = gap.is_some_and(|(block, pos)| b == block && i >= pos);
                            Json::Array(vec![n(i + usize::from(shift)), inst.op.clone()])
                        })
                        .collect(),
                )
            })
            .collect();
        obj([
            ("entry", n(self.entry)),
            ("locals", self.locals.clone()),
            ("blocks", Json::Array(blocks)),
        ])
    }

    // Both artifacts use the original site table, even for a deleted check.
    fn source_map(&self, a: &Analysis, file: usize) -> Json {
        let src = a.sources.get(file);
        let sites = self
            .blocks
            .iter()
            .map(|block| {
                Json::Array(
                    block
                        .iter()
                        .map(|inst| {
                            Json::Array(vec![span(inst.span), inst.read.map_or(Json::Null, span)])
                        })
                        .collect(),
                )
            })
            .collect();
        obj([
            ("file", s(&src.path)),
            ("sha256", digest(src.text.as_bytes())),
            ("function", span(self.function_span)),
            ("locals", self.local_map.clone()),
            ("sites", Json::Array(sites)),
        ])
    }
}

// Keep short rows together for review, using the repository's JSON writer
// for every string and scalar.
fn pretty(value: &Json, depth: usize) -> String {
    let compact = value.to_text();
    if compact.len() <= 100 {
        return compact;
    }
    let (left, items, right): (_, Vec<_>, _) = match value {
        Json::Array(values) => (
            "[",
            values.iter().map(|v| pretty(v, depth + 1)).collect(),
            "]",
        ),
        Json::Object(fields) => (
            "{",
            fields
                .iter()
                .map(|(k, v)| format!("{}: {}", s(k).to_text(), pretty(v, depth + 1)))
                .collect(),
            "}",
        ),
        _ => return compact,
    };
    let pad = "  ".repeat(depth);
    let lines = items.join(&format!(",\n{pad}  "));
    format!("{left}\n{pad}  {lines}\n{pad}{right}")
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
