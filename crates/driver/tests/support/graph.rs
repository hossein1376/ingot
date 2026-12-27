//! Shared wire primitives for the compiler-to-Core snapshots.
use ingot_cfg::*;
use ingot_diag::json::Json;
use ingot_diag::source::Span;
use ingot_driver::pipeline::{self, Analysis};
use ingot_driver::sha256;
use ingot_sema::sigs::Declarations;
use ingot_sema::ty::{IntTy, TyKind, TypeId};
use ingot_syntax::ast::BinOp;

pub type Result<T> = std::result::Result<T, String>;

/// Target identity is part of the committed Core evidence on every host.
pub fn analyze_fixture(path: &std::path::Path) -> Analysis {
    let options = pipeline::Options {
        target: "aarch64-macos-m4".into(),
        ..Default::default()
    };
    pipeline::analyze_path_with(path, &options).unwrap()
}

pub fn obj<const N: usize>(fields: [(&str, Json); N]) -> Json {
    Json::Object(
        fields
            .into_iter()
            .map(|(k, v)| (k.to_string(), v))
            .collect(),
    )
}

pub fn s(text: &str) -> Json {
    Json::String(text.into())
}

pub fn n(value: impl ToString) -> Json {
    Json::Number(value.to_string())
}

pub fn span(value: Span) -> Json {
    Json::Array(vec![n(value.start), n(value.end)])
}

pub fn digest(bytes: &[u8]) -> Json {
    s(&sha256::hex(&sha256::digest(bytes)))
}

pub fn local(place: &Place) -> Result<Local> {
    match place.base {
        PlaceBase::Local(id) if place.proj.is_empty() => Ok(id),
        _ => Err(format!("unsupported place {place:?}")),
    }
}

pub fn operand(d: &Declarations, op: &Operand) -> Result<Json> {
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
pub fn rvalue(d: &Declarations, error: Option<TypeId>, value: &Rvalue) -> Result<Json> {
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
        } if Some(*enum_ty) == error && Some(*ty) == error && fields.is_empty() => {
            vec![s("variant"), s("error"), n(0)]
        }
        _ => return Err(format!("unsupported rvalue {value:?}")),
    }))
}

pub fn statement(d: &Declarations, error: Option<TypeId>, stmt: &Stmt) -> Result<Json> {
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

pub fn terminator(d: &Declarations, term: &Terminator) -> Result<Json> {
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
pub struct Instruction {
    pub op: Json,
    pub span: Span,
    pub read: Option<Span>,
}

#[derive(PartialEq)]
pub struct Graph {
    pub interface: Json,
    pub entry: Block,
    pub locals: Json,
    pub blocks: Vec<Vec<Instruction>>,
    pub local_map: Json,
    pub function_span: Span,
}

pub type Site = (usize, usize);

impl Graph {
    // Phase 10 leaves a hole at the original site when the check disappears.
    pub fn body(&self, gap: Option<Site>) -> Json {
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
    pub fn source_map(&self, a: &Analysis, file: usize) -> Json {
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
pub fn pretty(value: &Json, depth: usize) -> String {
    let compact = value.to_text();
    if compact.len() <= 100 || depth >= 4 {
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
