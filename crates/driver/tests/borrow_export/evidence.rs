use super::{body::mode, graph::*};
use ingot_cfg::check::trace::{LoanStep, MovePath, Origin, Trace};
use ingot_diag::{diagnostic::Diagnostic, json::Json};

fn path(proj: &[LoanStep]) -> Result<Json> {
    match proj {
        [] => Ok(Json::Array(vec![])),
        [LoanStep::Deref] => Ok(Json::Array(vec![s("deref")])),
        [LoanStep::Payload(v)] => Ok(Json::Array(vec![Json::Array(vec![s("payload"), n(v)])])),
        _ => Err(format!("unsupported checker path {proj:?}")),
    }
}

fn origin(o: &Origin) -> Result<Json> {
    let (kind, id) = match o {
        Origin::Param(id) => ("param", id),
        Origin::Inner(id) => ("inner", id),
        Origin::Loan(id) => ("loan", id),
        _ => return Err(format!("unsupported origin {o:?}")),
    };
    Ok(Json::Array(vec![s(kind), n(id)]))
}

pub fn diagnostics(ds: &[Diagnostic]) -> Json {
    Json::Array(
        ds.iter()
            .map(|d| {
                obj([
                    ("code", s(d.code)),
                    ("file", s(&d.file)),
                    ("span", span(d.span)),
                    (
                        "related",
                        Json::Array(
                            d.related
                                .iter()
                                .map(|r| Json::Array(vec![s(r.role), s(&r.file), span(r.span)]))
                                .collect(),
                        ),
                    ),
                ])
            })
            .collect(),
    )
}

pub fn encode(g: &Graph, trace: &Trace) -> Result<Json> {
    let mut loans = vec![];
    for l in &trace.loans {
        loans.push(obj([
            ("id", n(l.id)),
            ("site", Json::Array(vec![n(l.block), n(l.stmt)])),
            ("seq", n(l.seq)),
            ("root", n(l.local)),
            ("path", path(&l.proj)?),
            ("mode", mode(l.kind)),
            ("two_phase", Json::Bool(l.two_phase)),
            ("on_local", Json::Bool(l.on_local)),
            ("span", span(l.span)),
        ]));
    }
    let mut points = vec![];
    for (b, block) in g.blocks.iter().enumerate() {
        let mut rows = vec![];
        for i in 0..block.len() {
            let p = trace
                .points
                .get(&(b, i))
                .ok_or_else(|| format!("missing origins or liveness at [{b},{i}]"))?;
            let moves = trace.moves.get(&(b, i)).ok_or("missing move facts")?;
            let mut origins = vec![];
            for (l, set) in &p.origins {
                if !set.is_empty() {
                    origins.push(Json::Array(vec![
                        n(l),
                        Json::Array(set.iter().map(origin).collect::<Result<_>>()?),
                    ]));
                }
            }
            let mut accesses = vec![];
            for a in &p.accesses {
                let conflicts = a
                    .conflicts
                    .iter()
                    .map(|(id, code)| Json::Array(vec![n(id), s(code)]))
                    .collect();
                accesses.push(Json::Array(vec![
                    s(a.kind),
                    n(a.local),
                    path(&a.steps)?,
                    a.activation.map_or(Json::Null, n),
                    Json::Array(conflicts),
                    span(a.span),
                ]));
            }
            rows.push(Json::Array(vec![
                n(i),
                Json::Array(
                    moves
                        .iter()
                        .map(|(key, state)| {
                            let place = match key {
                                MovePath::Local(l) => n(l),
                                MovePath::Payload(l, v) => {
                                    Json::Array(vec![s("payload"), n(l), n(v)])
                                }
                                MovePath::Unsupported => {
                                    return Err("unsupported move path".to_string());
                                }
                            };
                            Ok(Json::Array(vec![place, s(state)]))
                        })
                        .collect::<Result<_>>()?,
                ),
                Json::Array(origins),
                Json::Array(p.use_live.iter().map(n).collect()),
                Json::Array(
                    p.live
                        .iter()
                        .map(|(id, exclusive, witness)| {
                            Json::Array(vec![n(id), Json::Bool(*exclusive), span(*witness)])
                        })
                        .collect(),
                ),
                Json::Array(accesses),
            ]));
        }
        points.push(Json::Array(rows));
    }
    let fingerprint = Json::Array(vec![g.interface.clone(), g.body(None)]).to_text();
    Ok(obj([
        ("sha256", digest(fingerprint.as_bytes())),
        (
            "decision",
            s(if trace.diagnostics.is_empty() {
                "accepted"
            } else {
                "rejected"
            }),
        ),
        ("diagnostics", diagnostics(&trace.diagnostics)),
        ("loans", Json::Array(loans)),
        ("points", Json::Array(points)),
    ]))
}
