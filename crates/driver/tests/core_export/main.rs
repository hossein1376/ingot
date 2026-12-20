//! Regenerate with INGOT_BLESS=1 cargo test -p ingot-driver --test core_export
mod export;
#[path = "../support/graph.rs"]
mod graph;

use ingot_cfg::*;
use ingot_diag::json::{self, Json};
use ingot_driver::pipeline::{self, Analysis};
use std::path::{Path, PathBuf};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../proofs/core")
}

fn analyze(name: &str) -> Analysis {
    let a = pipeline::analyze_path(&root().join(format!("{name}.ingot"))).unwrap();
    assert!(a.accepted(), "{:?} {:?}", a.diagnostics, a.not_implemented);
    a
}

fn graphs(a: &Analysis) -> (&Cfg, &Cfg) {
    let front = a.front_end.as_ref().unwrap();
    let mut matches = a.cfgs.iter().filter(|(_, cfg)| {
        cfg.key.body == BodyKey::Item && front.resolved.sema.def(cfg.key.owner).name == "read_at"
    });
    let (id, before) = matches.next().expect("missing read_at");
    assert!(matches.next().is_none(), "ambiguous read_at");
    (before, a.removed_cfgs.get(id))
}

fn generate(name: &str) -> [String; 2] {
    let a = analyze(name);
    let (before, after) = graphs(&a);
    let pair = export::pair(&a, before, after).unwrap();
    let cost: Vec<_> = a
        .cost
        .iter()
        .filter(|item| item.fn_name == before.name && item.kind == removal::CostKind::BoundsCheck)
        .map(|item| item.span)
        .collect();
    let checks: Vec<_> = after
        .blocks
        .iter()
        .flat_map(|b| &b.stmts)
        .filter_map(|stmt| {
            if let StmtKind::Check(c) = &stmt.kind {
                Some(c.span)
            } else {
                None
            }
        })
        .collect();
    assert_eq!(cost, checks);
    pair
}

fn array(value: &Json) -> &[Json] {
    let Json::Array(items) = value else {
        panic!("expected array, found {value:?}")
    };
    items
}

// Consume the wire format independently of the exporter's alignment logic.
// Compare every surviving row including the slot numbers after the deletion.
fn check_pair(pair: &[String; 2], decision: &str) {
    let [before, after] = pair.each_ref().map(|text| json::parse(text).unwrap());
    for key in ["source_map", "interface", "evidence"] {
        assert_eq!(before.get(key).unwrap(), after.get(key).unwrap());
    }
    let evidence = before.get("evidence").unwrap();
    assert_eq!(
        evidence.get("decision").and_then(Json::as_str),
        Some(decision)
    );
    assert_eq!(
        evidence.get("before_sha256").unwrap() == evidence.get("after_sha256").unwrap(),
        decision == "retained"
    );
    let [b, i] = array(evidence.get("check_site").unwrap()) else {
        panic!("expected check site")
    };
    let block = b.as_i64().unwrap() as usize;
    let slot = i.as_i64().unwrap() as usize;
    let original = before.get("body").unwrap();
    let updated = after.get("body").unwrap();
    for key in ["entry", "locals"] {
        assert_eq!(original.get(key).unwrap(), updated.get(key).unwrap());
    }
    let mut expected = array(original.get("blocks").unwrap()).to_vec();
    let Json::Array(rows) = &mut expected[block] else {
        panic!("expected block")
    };
    assert_eq!(
        array(&rows[slot]),
        &[i.clone(), evidence.get("check").unwrap().clone()]
    );
    if decision == "removed" {
        rows.remove(slot);
    }
    assert_eq!(array(updated.get("blocks").unwrap()), expected);
}

#[test]
fn export_read_at() {
    let mut files = vec![];
    for (name, decision) in [("read_split", "removed"), ("read_at", "retained")] {
        let pair = generate(name);
        assert_eq!(pair, generate(name));
        check_pair(&pair, decision);
        for (phase, text) in ["before", "after"].into_iter().zip(pair) {
            files.push((root().join(format!("graphs/{name}.{phase}.json")), text));
        }
    }
    for (path, text) in files {
        if std::env::var_os("INGOT_BLESS").is_some() {
            std::fs::write(path, text).unwrap();
        } else {
            assert_eq!(
                std::fs::read_to_string(&path).unwrap(),
                text,
                "{} differs",
                path.display()
            );
        }
    }
}

#[test]
fn unsupported_is_an_error_even_if_both_graphs_agree() {
    let a = analyze("read_split");
    let (original, _) = graphs(&a);
    let mut cfg = original.clone();
    let StmtKind::Assign {
        value: Rvalue::Binary { op, .. },
        ..
    } = &mut cfg.blocks[3].stmts[10].kind
    else {
        panic!("expected upper guard")
    };
    *op = ingot_syntax::ast::BinOp::Gt;
    let error = export::pair(&a, &cfg, &cfg).unwrap_err();
    assert!(
        error.contains("block 3 statement 10: unsupported rvalue"),
        "{error}"
    );

    let mut cfg = original.clone();
    cfg.blocks[2].term = Terminator::Call {
        target: CallTarget::Value {
            callee: Operand::Place(Place::local(0), PlaceUse::Copy),
            kind: ValueKind::FnPtr,
            mode: None,
        },
        args: vec![],
        dest: None,
        next: 3,
    };
    let error = export::pair(&a, &cfg, &cfg).unwrap_err();
    assert!(
        error.contains("block 2: unsupported terminator Call"),
        "{error}"
    );

    let mut cfg = original.clone();
    let extra = cfg.blocks[6].stmts[7].clone();
    cfg.blocks[6].stmts.insert(7, extra);
    assert!(
        export::pair(&a, &cfg, &cfg)
            .unwrap_err()
            .contains("unsupported pair")
    );
}

#[test]
fn refuse_other_phase_10_edits() {
    let a = analyze("read_split");
    let (before, after) = graphs(&a);
    let refuse = |cfg: &Cfg| {
        assert!(cfg.validate().is_empty());
        assert_eq!(
            export::pair(&a, before, cfg).unwrap_err(),
            "phase 10 changed more than the check"
        );
    };
    for b in [0, 3] {
        let mut cfg = after.clone();
        let Terminator::Branch { else_block, .. } = cfg.blocks[b].term else {
            panic!("expected guard")
        };
        cfg.blocks[b].term = Terminator::Goto(else_block);
        refuse(&cfg);
    }
    let mut cfg = after.clone();
    let Terminator::Return { is_error, .. } = &mut cfg.blocks[1].term else {
        panic!("expected fail")
    };
    *is_error = false;
    refuse(&cfg);

    let mut cfg = after.clone();
    let StmtKind::Assign {
        value: Rvalue::Use(Operand::Place(place, _)),
        ..
    } = &mut cfg.blocks[6].stmts[8].kind
    else {
        panic!("expected load")
    };
    place.proj[0] = Projection::Index(Operand::Place(Place::local(1), PlaceUse::Copy));
    refuse(&cfg);

    let mut cfg = before.clone();
    let StmtKind::Check(check) = &mut cfg.blocks[6].stmts[7].kind else {
        panic!("expected check")
    };
    check.lo = Some(Operand::Place(Place::local(1), PlaceUse::Copy));
    refuse(&cfg);
}

#[test]
fn unchanged_sites_do_not_identify_an_edited_body() {
    let a = analyze("read_split");
    let (before, after) = graphs(&a);
    let evidence = |x, y| {
        let text = &export::pair(&a, x, y).unwrap()[0];
        json::parse(text).unwrap().get("evidence").unwrap().clone()
    };
    let old = evidence(before, after);
    let mut x = before.clone();
    let mut y = after.clone();
    for cfg in [&mut x, &mut y] {
        let Terminator::Branch {
            then_block,
            else_block,
            ..
        } = &mut cfg.blocks[3].term
        else {
            panic!("expected guard")
        };
        std::mem::swap(then_block, else_block);
    }
    let new = evidence(&x, &y);
    assert_eq!(old.get("check_site"), new.get("check_site"));
    for key in ["before_sha256", "after_sha256"] {
        assert_ne!(old.get(key), new.get(key));
    }
}
