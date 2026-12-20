//! INGOT_BLESS=1 cargo test -p ingot-driver --test borrow_export
mod body;
mod evidence;
#[path = "../support/graph.rs"]
mod graph;
use graph::*;
use ingot_cfg::check::trace;
use ingot_diag::json;
use ingot_driver::pipeline;
use std::path::{Path, PathBuf};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../proofs/core/borrowing")
}

fn analyze(name: &str) -> pipeline::Analysis {
    pipeline::analyze_path(&root().join(format!("{name}.ingot"))).unwrap()
}

fn replay(a: &mut pipeline::Analysis) -> Result<(Graph, trace::Trace)> {
    if !a.not_implemented.is_empty() {
        return Err(format!("incomplete analysis: {:?}", a.not_implemented));
    }
    let mut graphs = a.cfgs.iter();
    let (_, cfg) = graphs.next().ok_or("missing CFG")?;
    if graphs.next().is_some() {
        return Err("expected one CFG".into());
    }
    let f = a.front_end.as_mut().ok_or("missing front end")?;
    let g = body::project(f, cfg)?;
    let trace = trace::observe(&f.resolved.sema, &mut f.declarations, &a.sources, cfg)?;
    if evidence::diagnostics(&a.diagnostics) != evidence::diagnostics(&trace.diagnostics) {
        return Err("phase 9 replay disagrees with pipeline diagnostics".into());
    }
    Ok((g, trace))
}

fn generate(name: &str, witness: Option<&str>) -> String {
    let mut a = analyze(name);
    let (g, t) = replay(&mut a).unwrap();
    let cfg = a.cfgs.iter().next().unwrap().1;
    assert_eq!(a.accepted(), witness.is_none());
    if let Some(later) = witness {
        let [d] = a.diagnostics.as_slice() else {
            panic!("expected one conflict")
        };
        assert_eq!(d.code, "E1102");
        let source = a.sources.get(cfg.file);
        assert_eq!(source.text_of(d.span), "xs");
        let labels: Vec<_> = d
            .related
            .iter()
            .map(|r| (r.role, source.text_of(r.span)))
            .collect();
        assert_eq!(labels, [("borrow", "xs"), ("later_use", later)]);
    }
    let result = obj([
        (
            "schema",
            s(if cfg.params == [0] {
                "ingot.borrow.v2"
            } else {
                "ingot.borrow.v1"
            }),
        ),
        ("target", s(&a.target)),
        ("phase", n(9)),
        ("interface", g.interface.clone()),
        ("body", g.body(None)),
        ("evidence", evidence::encode(&g, &t).unwrap()),
        ("source_map", g.source_map(&a, cfg.file)),
    ]);
    let text = pretty(&result, 0) + "\n";
    assert_eq!(json::parse(&text).unwrap(), result);
    text
}

#[test]
fn borrow_export() {
    let mut files = vec![];
    for (name, witness) in [
        ("shared_len", None),
        ("pop_live", Some("view[i]")),
        ("pop_after", None),
        ("reservation/push_before", None),
        ("reservation/push_between", None),
        ("reservation/push_through", Some("view[0]")),
        ("reservation/push_len", None),
    ] {
        let text = generate(name, witness);
        assert_eq!(text, generate(name, witness));
        // Both policies must observe the same programs. Never bless the
        // independent replay baseline with current compiler observations.
        let file = format!("{name}.json");
        let baseline = std::fs::read_to_string(root().join("baseline").join(&file)).unwrap();
        let old = json::parse(&baseline).unwrap();
        let new = json::parse(&text).unwrap();
        for field in [
            "schema",
            "target",
            "phase",
            "interface",
            "body",
            "source_map",
        ] {
            assert_eq!(old.get(field), new.get(field), "{name} changed {field}");
        }
        files.push((root().join(file), text));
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
fn shared_borrow_survives_the_call_and_copy_until_the_last_read() {
    for name in ["shared_len", "pop_live", "pop_after"] {
        let mut a = analyze(name);
        let (_, t) = replay(&mut a).unwrap();
        let holds = |site, local| {
            let p = &t.points[&site];
            p.use_live.contains(&local) && p.origins[&local].contains(&trace::Origin::Loan(0))
        };
        assert!(holds((0, 5), 2)); // items receiver
        assert!(holds((1, 1), 3)); // items result
        assert!(holds((4, 3), 4)); // user view at the shared len borrow
        let access = &t.points[&(4, 3)].accesses[0];
        assert_eq!((access.kind, access.local), ("shared", 0));
        assert_eq!(access.steps, [trace::LoanStep::Deref]);
        assert!(access.conflicts.is_empty());
        assert!(matches!(
            t.points[&(4, 5)].live.as_slice(),
            [(0, false, _), (1, false, _)]
        ));
        assert!(t.points[&(2, 0)].live.is_empty()); // early return
        assert!(holds((3, 0), 4)); // other successor
        let (b, i) = if name == "pop_live" { (9, 7) } else { (8, 9) };
        assert!(holds((b, i), 4));
        assert!(t.points[&(b, i + 1)].live.is_empty());
    }
}

#[test]
fn distinguish_creation_from_activation_and_storage_end() {
    for (name, i, holder, blocked) in [("pop_live", 6, 16, true), ("pop_after", 12, 18, false)] {
        let mut a = analyze(name);
        let (_, t) = replay(&mut a).unwrap();
        let loan = &t.loans[2];
        assert!(loan.two_phase);
        assert_eq!((loan.block, loan.stmt), (8, i as u32));
        assert!(
            t.points[&(8, i + 1)]
                .live
                .iter()
                .any(|&(id, exclusive, _)| id == 2 && !exclusive)
        );
        assert!(
            t.points[&(8, i + 2)]
                .live
                .iter()
                .any(|&(id, exclusive, _)| id == 2 && exclusive)
        );
        for (slot, activation) in [(i, None), (i + 2, Some(2))] {
            let p = &t.points[&(8, slot)];
            assert!(p.origins[&4].contains(&trace::Origin::Loan(0)));
            assert_eq!(p.use_live.contains(&4), blocked);
            assert_eq!(p.live.iter().any(|x| x.0 == 0), blocked);
            let kind = if activation.is_some() {
                "exclusive"
            } else {
                "shared"
            };
            let access = p.accesses.iter().find(|a| a.kind == kind).unwrap();
            assert_eq!(access.activation, activation);
            assert_eq!(access.local, 0);
            assert_eq!(access.steps, [trace::LoanStep::Deref]);
            if blocked && activation.is_some() {
                assert_eq!(access.conflicts, [(0, "E1102")]);
                assert_eq!(access.span, t.diagnostics[0].span);
            } else {
                assert!(access.conflicts.is_empty());
            }
        }
        assert!(t.moves[&(9, 0)].contains(&(trace::MovePath::Local(holder), "moved")));
        assert!(
            !t.moves[&(9, 0)]
                .iter()
                .any(|x| x.0 == trace::MovePath::Local(4))
        );
    }
}

#[test]
fn refuse_unsupported_or_incomplete_observations() {
    let mut a = analyze("pop_live");
    let (g, mut t) = replay(&mut a).unwrap();
    t.points.remove(&(8, 8));
    assert!(evidence::encode(&g, &t).unwrap_err().contains("missing"));
    a.diagnostics.clear();
    assert!(matches!(replay(&mut a), Err(e) if e.contains("disagrees")));

    let mut a = analyze("shared_len");
    let (_, cfg) = a.cfgs.iter_mut().next().unwrap();
    cfg.blocks[0].stmts[3].kind = ingot_cfg::StmtKind::EnterUnsafe;
    assert!(matches!(replay(&mut a),Err(e) if e.contains("unsupported statement")));
}

#[test]
fn view_last_use_distinguishes_reservation_and_activation() {
    for (name, read, reserve, call, reader_at_reserve, reader_at_call) in [
        ("push_before", 6, 8, 12, false, false),
        ("push_between", 8, 5, 10, true, false),
        ("push_through", 8, 5, 10, true, true),
    ] {
        let mut a = analyze(&format!("reservation/{name}"));
        let (g, t) = replay(&mut a).unwrap();
        let loan = &t.loans[1];
        assert!(loan.two_phase);
        assert_eq!((loan.block, loan.stmt), (4, reserve as u32));
        let point = |i| &t.points[&(4, i)];
        let view_live = |i| {
            let p = point(i);
            assert!(p.origins[&3].contains(&trace::Origin::Loan(0)));
            let live = p.use_live.contains(&3);
            assert_eq!(p.live.iter().any(|x| x.0 == 0), live);
            live
        };
        assert!(view_live(read - 2)); // T01
        assert!(view_live(read)); // indexed copy
        assert_eq!(view_live(read + 1), reader_at_call);
        assert_eq!(view_live(reserve), reader_at_reserve);
        assert_eq!(view_live(call), reader_at_call);
        for i in reserve + 1..=call {
            assert!(
                point(i)
                    .live
                    .iter()
                    .any(|&(id, exclusive, _)| id == 1 && exclusive == (i == call))
            );
        }
        let [receiver, item, activate] = point(call).accesses.as_slice() else {
            panic!("expected receiver, item and activation");
        };
        assert_eq!(
            (receiver.kind, item.kind, activate.activation),
            ("move", "copy", Some(1))
        );
        assert!(
            point(call)
                .origins
                .get(&item.local)
                .is_none_or(|set| set.is_empty())
        );
        assert!(t.moves[&(5, 0)].contains(&(trace::MovePath::Local(receiver.local), "moved")));
        let reservation = &point(reserve).accesses[0];
        assert_eq!((reservation.kind, reservation.activation), ("shared", None));
        assert!(reservation.conflicts.is_empty());
        assert_eq!((activate.kind, activate.local), ("exclusive", 0));
        let conflicts: Vec<_> = t
            .points
            .iter()
            .flat_map(|(&site, p)| {
                p.accesses
                    .iter()
                    .filter(|a| !a.conflicts.is_empty())
                    .map(move |_| site)
            })
            .collect();
        if reader_at_reserve {
            assert_eq!(point(reserve).live[0].2, g.blocks[4][read].span);
        }
        if reader_at_call {
            assert_eq!(conflicts, [(4, call)]);
            assert_eq!(activate.conflicts, [(0, "E1102")]);
            assert_eq!(activate.span, t.diagnostics[0].span);
            let later = point(call).live[0].2;
            assert_ne!(later, point(reserve).live[0].2);
            assert_eq!(later, g.blocks[8][5].span); // check on success only
            assert_eq!(t.diagnostics[0].related[1].span, later);
            assert!(t.points[&(7, 0)].live.is_empty());
        } else {
            assert!(conflicts.is_empty());
        }
    }
}

#[test]
fn nested_len_reads_during_reservation() {
    let mut a = analyze("reservation/push_len");
    let (_, t) = replay(&mut a).unwrap();
    assert!(t.loans[0].two_phase);
    assert_eq!(t.points[&(0, 2)].accesses[0].kind, "shared");
    assert_eq!(t.points[&(0, 4)].accesses[0].kind, "shared");
    assert!(matches!(
        t.points[&(0, 6)].live.as_slice(),
        [(0, false, _), (1, false, _)]
    ));
    assert!(matches!(t.points[&(1, 0)].live.as_slice(), [(0, false, _)]));
    let push = &t.points[&(1, 3)];
    assert!(matches!(push.live.as_slice(), [(0, true, _)]));
    assert_eq!(push.accesses[2].activation, Some(0));
    assert!(
        t.points
            .values()
            .flat_map(|p| &p.accesses)
            .all(|a| a.conflicts.is_empty())
    );
}

#[test]
fn push_consumes_the_selected_payload_and_requires_a_copied_item() {
    let mut a = analyze("reservation/push_between");
    let (_, t) = replay(&mut a).unwrap();
    for (b, i, v) in [(6, 2, 0), (7, 1, 1)] {
        let access = &t.points[&(b, i)].accesses[0];
        assert_eq!((access.kind, access.local), ("move", 10));
        assert_eq!(access.steps, [trace::LoanStep::Payload(v)]);
        assert!(t.moves[&(b, i + 1)].contains(&(trace::MovePath::Payload(10, v), "moved")));
    }
    let (_, cfg) = a.cfgs.iter_mut().next().unwrap();
    let ingot_cfg::Terminator::Call { args, .. } = &mut cfg.blocks[4].term else {
        panic!()
    };
    let ingot_cfg::Operand::Place(_, usage) = &mut args[1] else {
        panic!()
    };
    *usage = ingot_cfg::PlaceUse::Move;
    assert!(matches!(replay(&mut a),Err(e) if e.contains("copied item")));
}

#[test]
fn reservation_needs_its_own_implicit_receiver_activation() {
    use ingot_cfg::{CallTarget, Operand, PlaceUse, Terminator};
    for implicit in [false, true] {
        let mut a = analyze("reservation/push_between");
        let (_, cfg) = a.cfgs.iter_mut().next().unwrap();
        let Terminator::Call {
            target:
                CallTarget::Fn {
                    automatic_exclusive,
                    ..
                },
            args,
            ..
        } = &mut cfg.blocks[4].term
        else {
            panic!()
        };
        // Either remove the implicit-receiver marker or break the consuming move.
        if implicit {
            let Operand::Place(_, usage) = &mut args[0] else {
                panic!()
            };
            *usage = PlaceUse::Copy;
        } else {
            *automatic_exclusive = false;
        }
        let f = a.front_end.as_mut().unwrap();
        assert!(body::project(f, cfg).is_err());
        let t = trace::observe(&f.resolved.sema, &mut f.declarations, &a.sources, cfg).unwrap();
        assert_eq!(t.points[&(4, 5)].accesses[0].conflicts, [(0, "E1102")]);
    }
}

#[test]
fn nested_exclusive_receiver_conflicts_already_at_reservation() {
    let file = root().join("../../../conformance/borrows/reservation_compete.ingot");
    let mut a = pipeline::analyze_path(&file).unwrap();
    let (_, cfg) = a
        .cfgs
        .iter()
        .find(|(_, cfg)| cfg.name.ends_with(".f"))
        .unwrap();
    let f = a.front_end.as_mut().unwrap();
    let t = trace::observe(&f.resolved.sema, &mut f.declarations, &a.sources, cfg).unwrap();
    let inner = &t.loans[1];
    let site = (inner.block as usize, inner.stmt as usize);
    let point = &t.points[&site];
    assert!(matches!(point.live.as_slice(), [(0, false, _)]));
    assert_eq!(point.accesses[0].activation, None);
    assert_eq!(point.accesses[0].conflicts, [(0, "E1102")]);
}
