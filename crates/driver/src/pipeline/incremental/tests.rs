use super::*;
use crate::pipeline::{self, Analysis, Options};
use ingot_cfg::dump::dump;

/// Every revision is also compiled with no editor state, including the
/// front-end maps used for hover/definition and the two CFG sets.
fn check(cache: &mut BodyCache, source: &str, checked: usize, reused: usize) -> Analysis {
    let path = std::env::temp_dir().join("ingot-server-body-test.ingot");
    let mut options = Options::default();
    options.load.overlays.insert(&path, source.into());
    let (graph, _) = pipeline::load_path(&path, &options).unwrap();
    let std = pipeline::load_std_for_graph(&graph, &options).unwrap();
    let fresh = pipeline::analyze_graph_with(graph.clone(), &options).unwrap();
    let hit = pipeline::analyze_graph_incremental(
        graph,
        std,
        &options,
        cache,
        &mut Default::default(),
        &mut Default::default(),
    )
    .unwrap();
    assert_eq!(fresh.diagnostics, hit.diagnostics);
    assert_eq!(fresh.not_implemented, hit.not_implemented);
    assert_eq!(
        dump(&fresh.cfgs, &fresh.sources),
        dump(&hit.cfgs, &hit.sources)
    );
    assert_eq!(
        dump(&fresh.removed_cfgs, &fresh.sources),
        dump(&hit.removed_cfgs, &hit.sources)
    );
    assert_eq!(fresh.cost, hit.cost);
    if let (Some(a), Some(b)) = (&fresh.front_end, &hit.front_end) {
        assert!(a.bodies.bodies.keys().eq(b.bodies.bodies.keys()));
        for (owner, x) in &a.bodies.bodies {
            let y = &b.bodies.bodies[owner];
            assert_eq!(x.root, y.root);
            assert_eq!(x.params, y.params);
            assert!(x.stmts.keys().eq(y.stmts.keys()));
            assert!(x.locals.keys().eq(y.locals.keys()));
            assert!(x.pats.keys().eq(y.pats.keys()));
            assert!(x.exprs.keys().eq(y.exprs.keys()));
            for (expr, old) in &x.exprs {
                let new = &y.exprs[expr];
                assert_eq!(
                    a.declarations.types.display(&a.resolved.sema, old.ty),
                    b.declarations.types.display(&b.resolved.sema, new.ty)
                );
                if let ExprRes::Local(id) = old.res {
                    assert!(matches!(new.res, ExprRes::Local(i) if i == id));
                }
            }
        }
    }
    assert_eq!(
        cache.work(),
        BodyWork { checked, reused },
        "{source}: {:?}",
        hit.diagnostics
    );
    hit
}

#[test]
fn body_edit_relocates_later_bindings_and_checks() {
    let mut cache = BodyCache::default();
    let source = "fn first() -> i64 { return 1; }
fn second(xs: []i64, i: i64) -> i64 {
    let item = xs[i];
    return item + first();
}
fn third() -> i8 { return 100 + 100; }
";
    let hit = check(&mut cache, source, 3, 0);
    assert_eq!(hit.diagnostics[0].code, "E0806");
    let edited = source.replace(
        "return 1;",
        "let pair = (2, 3);\n    return pair.0 + pair.1;",
    );
    check(&mut cache, &edited, 1, 2);
    check(&mut cache, source, 1, 2);
}

#[test]
fn signature_edits_invalidate_direct_uses() {
    let mut cache = BodyCache::default();
    let source = "fn leaf(x: i64) -> i64 { return x; }
fn caller() -> i64 { return leaf(3); }
fn transitive() -> i64 { return caller(); }
fn independent(n: i64) -> i64 { return n + 1; }
";
    assert!(check(&mut cache, source, 4, 0).accepted());
    let changed = source.replace("x: i64) -> i64", "x: bool) -> bool");
    assert!(!check(&mut cache, &changed, 2, 2).accepted());
    assert!(check(&mut cache, source, 2, 2).accepted());
}

#[test]
fn ownership_diagnostics_retain_related_spans() {
    let mut cache = BodyCache::default();
    let source = "import std.fs.File;
fn first() -> i64 { return 1; }
fn twice(f: File) { f.close() catch _ => {}; f.close() catch _ => {}; }
";
    let hit = check(&mut cache, source, 2, 0);
    assert!(
        hit.diagnostics
            .iter()
            .any(|e| e.code == "E1001" && !e.related.is_empty())
    );
    check(&mut cache, &source.replace("1;", "3000;"), 1, 1);
}

#[test]
fn changing_a_constant_function_rechecks_its_indirect_effects() {
    let mut cache = BodyCache::default();
    let source = "fn size() -> i64 { return 3; }
const len: i64 = size();
fn get(data: [len]i64) -> i64 { return data[2]; }
";
    assert!(check(&mut cache, source, 2, 0).accepted());
    let hit = check(&mut cache, &source.replace("return 3", "return 2"), 2, 0);
    assert!(hit.diagnostics.iter().any(|e| e.code == "E0806"));
}

#[test]
fn scope_exit_fixes_and_related_spans_move_together() {
    let mut cache = BodyCache::default();
    let source = "linear struct Token { id: i32 }
impl Token {
    fn release(self: Token) { let Token.{ id: _ } = self; }
}
fn first() -> i64 { return 1; }
fn leak() -> i32 {
    let held = Token.{ id: 3 };
    return held.id;
}
";
    let hit = check(&mut cache, source, 3, 0);
    assert!(
        hit.diagnostics
            .iter()
            .any(|e| e.code == "E1003" && !e.fixes.is_empty() && !e.related.is_empty())
    );
    check(
        &mut cache,
        &source.replace("return 1;", "\n   return 1234;\n"),
        1,
        2,
    );
    check(&mut cache, source, 1, 2);
}

#[test]
fn inserting_a_closure_moves_the_index_of_a_cached_cfg_and_costs() {
    let mut cache = BodyCache::default();
    let source = "fn first() -> i64 { return 1; }
fn next(xs: []i64, n: i64) -> i64 { return xs[n]; }
";
    assert!(check(&mut cache, source, 2, 0).accepted());
    let closure = source.replace(
        "return 1;",
        "let f = fn []() -> i64 { return 2; }; return f();",
    );
    assert!(check(&mut cache, &closure, 1, 1).accepted());
    assert!(check(&mut cache, source, 1, 1).accepted());
}

#[test]
fn signature_change_rechecks_function_values() {
    let mut cache = BodyCache::default();
    let source = "fn leaf(x: i64) -> i64 { return x; }
fn take(f: fn(i64) -> i64) -> i64 { return f(1); }
fn caller() -> i64 { return take(leaf); }
fn independent() -> i64 { return 1; }
";
    assert!(check(&mut cache, source, 4, 0).accepted());
    assert!(
        !check(
            &mut cache,
            &source.replace("x: i64) -> i64", "x: bool) -> bool"),
            2,
            2
        )
        .accepted()
    );
}

#[test]
fn cached_callee_still_checks_new_instances() {
    let mut cache = BodyCache::default();
    let source = r#"fn run() -> i64 { return verify.[33](); }
fn verify[const n: i64]() -> i64 {
    @static_assert(n > 0, "positive");
    return n;
}
fn independent() -> i64 { return 1; }
"#;
    assert!(check(&mut cache, source, 3, 0).accepted());
    let hit = check(&mut cache, &source.replace("[33]", "[0]"), 1, 2);
    assert!(
        hit.diagnostics
            .iter()
            .any(|e| e.code == "E0810" && !e.related.is_empty())
    );
    assert!(check(&mut cache, source, 1, 2).accepted());
}

#[test]
fn body_time_interpretation_dependencies_survive_intervening_edits() {
    let mut cache = BodyCache::default();
    let source = r#"fn number() -> i64 { return 1; }
fn verify() { @static_assert(number() == 1, "wrong number"); }
fn edited() -> i64 { return 2; }
fn independent() -> i64 { return 3; }
"#;
    assert!(check(&mut cache, source, 4, 0).accepted());
    let edited = source.replace("return 2;", "return 222;");
    assert!(check(&mut cache, &edited, 3, 1).accepted());
    let hit = check(&mut cache, &edited.replace("return 1;", "return 0;"), 4, 0);
    assert!(hit.diagnostics.iter().any(|e| e.code == "E0810"));
}

#[test]
fn recovery_and_changed_declarations_do_not_resurrect_stale_checks() {
    let mut cache = BodyCache::default();
    let source = "struct Boxed { value: i64 }
fn leaf(x: Boxed) -> i64 { return x.value; }
fn other() -> i64 { return 1; }
";
    assert!(check(&mut cache, source, 2, 0).accepted());
    assert!(
        !check(
            &mut cache,
            &source.replace("value: i64", "value: bool"),
            2,
            0
        )
        .accepted()
    );
    assert!(
        !check(
            &mut cache,
            &source.replace("return 1;", "return unknown;"),
            2,
            0
        )
        .accepted()
    );
    assert!(!check(&mut cache, &source.replace("return 1;", "return +"), 0, 0).accepted());
    assert!(check(&mut cache, source, 2, 0).accepted());
}

#[test]
fn incomplete_checks_do_not_supply_cached_results() {
    let mut cache = BodyCache::default();
    let source = "fn narrowed[T](x: T) -> i8 { return @wrap(i8, x); }
fn other() -> i64 { return 2; }
";
    let hit = check(&mut cache, source, 2, 0);
    assert!(hit.not_implemented.iter().any(|n| n.contains("@wrap")));
    assert!(!check(&mut cache, &source.replace("2;", "222;"), 2, 0).accepted());
}
