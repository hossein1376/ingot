//! Analysis A (moves and linear values) on source, through the pipeline.
//!
//! Each hard case has a rejecting example and, where the case has an accepting
//! twin, an accepting one. Assertions name the code, the primary span's text and
//! the related labels.

use ingot_diag::source::Span;
use ingot_driver::pipeline::{self, Analysis};

fn analyze(name: &str, files: &[(&str, &str)]) -> Analysis {
    let dir = std::env::temp_dir().join(format!(
        "ingot-own-{}-{}-{name}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0)
    ));
    std::fs::create_dir_all(&dir).expect("temp dir");
    std::fs::write(dir.join("ingot.toml"), "name = \"app\"\n").expect("manifest");
    for (file, text) in files {
        let path = dir.join(file);
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).expect("module dir");
        }
        std::fs::write(&path, text).expect("source");
    }
    let analysis = pipeline::analyze_path(&dir).expect("analysis");
    let _ = std::fs::remove_dir_all(&dir);
    analysis
}

fn analyze_main(name: &str, source: &str) -> Analysis {
    analyze(name, &[("main.ingot", source)])
}

fn assert_reached_phase_8(analysis: &Analysis) {
    assert!(
        !analysis.cfgs.is_empty(),
        "the body must reach phase 8, got {:?}",
        analysis.not_implemented
    );
}

fn text_of(analysis: &Analysis, file: &str, span: Span) -> String {
    let source = analysis
        .sources
        .files
        .iter()
        .find(|s| s.path == file)
        .unwrap_or_else(|| panic!("no source {file}"));
    source.text_of(span).to_string()
}

/// `CODE \`span\` role=\`span\` ...` plus a fix edit when the diagnostic has one.
fn fmt_diag(analysis: &Analysis, d: &ingot_diag::diagnostic::Diagnostic) -> String {
    let mut labels = Vec::new();
    for r in &d.related {
        labels.push(format!(
            "{}=`{}`",
            r.role,
            text_of(analysis, &r.file, r.span)
        ));
    }
    let mut line = format!(
        "{} {} `{}`",
        d.code,
        d.message,
        text_of(analysis, &d.file, d.span)
    );
    if !labels.is_empty() {
        line.push(' ');
        line.push_str(&labels.join(" "));
    }
    if let Some(e) = d.fixes.first().and_then(|f| f.edits.first()) {
        line.push_str(&format!(" fix=`{}`", e.text));
    }
    line
}

fn e10(analysis: &Analysis) -> Vec<String> {
    analysis
        .diagnostics
        .iter()
        .filter(|d| d.code.starts_with("E10"))
        .map(|d| fmt_diag(analysis, d))
        .collect()
}

fn others(analysis: &Analysis) -> Vec<String> {
    analysis
        .diagnostics
        .iter()
        .filter(|d| !d.code.starts_with("E10"))
        .map(|d| format!("{}: {}", d.code, d.message))
        .collect()
}

fn expect(name: &str, source: &str, diags: &[&str]) {
    let analysis = analyze_main(name, source);
    assert_reached_phase_8(&analysis);
    assert_eq!(
        e10(&analysis),
        diags.iter().map(|s| s.to_string()).collect::<Vec<_>>(),
        "other diagnostics: {:?}",
        others(&analysis)
    );
}

fn expect_files(name: &str, files: &[(&str, &str)], diags: &[&str]) {
    let analysis = analyze(name, files);
    assert_reached_phase_8(&analysis);
    assert_eq!(
        e10(&analysis),
        diags.iter().map(|s| s.to_string()).collect::<Vec<_>>(),
        "other diagnostics: {:?}",
        others(&analysis)
    );
}

const TOKEN: &str = "\
linear struct Token { id: i32 }

impl Token {
    fn make(id: i32) -> Token { return Token.{ id: id }; }
    fn release(self: Token) { let Token.{ id: _ } = self; }
}
";

const MOVED: &str = "\
struct M { v: i64 }

struct S { a: M, b: M }
";

#[test]
fn moved_on_one_branch_is_maybe_after_the_join() {
    let src = format!(
        "{MOVED}
fn bad(flag: bool) -> i64 {{
    let m = M.{{ v: 1 }};
    if flag {{
        let x = m;
        let _ = x.v;
    }}
    return m.v;
}}

fn good(flag: bool) -> i64 {{
    var m = M.{{ v: 1 }};
    if flag {{
        let x = m;
        let _ = x.v;
    }} else {{
        let y = m;
        let _ = y.v;
    }}
    m = M.{{ v: 2 }};
    return m.v;
}}
"
    );
    // Spans are filled from the first failure's actual text if these miss.
    expect(
        "branch",
        &src,
        &["E1001 may be moved `return m.v;` move=`let x = m;`"],
    );
}

#[test]
fn move_inside_a_loop_reports_the_second_iteration() {
    let src = format!(
        "{MOVED}
fn bad() -> i64 {{
    let m = M.{{ v: 1 }};
    var i = 0;
    while i < 2 {{
        let x = m;
        let _ = x.v;
        i = i + 1;
    }}
    return 0;
}}

fn good() -> i64 {{
    var i = 0;
    while i < 2 {{
        let m = M.{{ v: 1 }};
        let x = m;
        let _ = x.v;
        i = i + 1;
    }}
    return 0;
}}
"
    );
    expect(
        "loop",
        &src,
        &[
            "E1001 may be moved `let x = m;` loop=`while i < 2 {\n        let x = m;\n        let _ = x.v;\n        i = i + 1;\n    }` move=`let x = m;`",
        ],
    );
}

#[test]
fn nested_moves_inherit_the_parent_and_keep_loop_witnesses() {
    expect(
        "nested-joins",
        "\
struct M { v: i64 }
struct S { a: M, b: M }
struct T { inner: S }
fn f(t: T, flag: bool) -> i64 {
    if flag {
        let x = t;
        _ = x.inner.b.v;
    } else {
        let y = t.inner.a;
        _ = y.v;
    }
    return t.inner.a.v;
}

fn g(t: T, flag: bool) -> i64 {
    while flag {
        let y = t.inner.a;
        _ = y.v;
    }
    return t.inner.b.v;
}
",
        &[
            "E1001 was moved `return t.inner.a.v;` move=`let x = t;` move=`let y = t.inner.a;`",
            "E1001 may be moved `let y = t.inner.a;` loop=`while flag {\n        let y = t.inner.a;\n        _ = y.v;\n    }` move=`let y = t.inner.a;`",
        ],
    );
}

#[test]
fn field_move_leaves_the_sibling_and_blocks_the_whole() {
    let src = format!(
        "{MOVED}
fn sibling() -> i64 {{
    let s = S.{{ a: M.{{ v: 1 }}, b: M.{{ v: 2 }} }};
    let x = s.a;
    return x.v + s.b.v;
}}

fn whole() -> i64 {{
    let s = S.{{ a: M.{{ v: 1 }}, b: M.{{ v: 2 }} }};
    let x = s.a;
    let _ = x.v;
    let y = s;
    return y.a.v + y.b.v;
}}

fn restored() -> i64 {{
    var s = S.{{ a: M.{{ v: 1 }}, b: M.{{ v: 2 }} }};
    let x = s.a;
    let _ = x.v;
    s.a = M.{{ v: 3 }};
    let y = s;
    return y.a.v + y.b.v;
}}
"
    );
    expect(
        "fields",
        &src,
        &["E1001 was moved `let y = s;` move=`let x = s.a;`"],
    );
}

#[test]
fn linear_struct_field_by_field_is_only_inside_its_module() {
    let pair = "\
pub struct M { pub v: i64 }

pub linear struct Box { pub m: M, tag: i64 }

pub linear struct Open { pub m: M }

pub fn open(v: i64) -> Open { return Open.{ m: M.{ v: v } }; }

pub linear struct Bit { pub n: i64 }

pub linear struct Two { pub a: M, pub b: Bit }

impl Box {
    pub fn make(v: i64) -> Box { return Box.{ m: M.{ v: v }, tag: 0 }; }
    pub fn consume(self: Box) -> i64 {
        let Box.{ m, tag: _ } = self;
        return m.v;
    }
}

fn dropped(t: Two) -> i64 {
    let Two.{ a, .. } = t;
    return a.v;
}
";
    let main = "\
import app.pair;
import app.pair.Box;
import app.pair.Open;

// `Box` has a private field: a pattern cannot cover it here (E0307), and moving the
// public field out is E1006.
fn steal() -> i64 {
    let b = Box.make(1);
    let m = b.m;
    return m.v;
}

// Every field of `Open` is visible here, so it may be taken apart (02 section 10).
fn opened() -> i64 {
    let o = pair.open(1);
    let Open.{ m } = o;
    return m.v;
}

fn whole() -> i64 {
    let b = Box.make(1);
    return b.consume();
}
";
    expect_files(
        "module",
        &[("pair.ingot", pair), ("main.ingot", main)],
        &[
            "E1006 cannot move a field of `Box` where one of its fields is not visible `let m = b.m;`",
            "E1003 `t` is not consumed; no consuming function `t` scope_end=`return a.v;`",
        ],
    );
}

#[test]
fn linear_enum_payloads_follow_the_variant_records() {
    let src = format!(
        "{TOKEN}
enum Tri {{ a: Token, b: Token, c: Token }}

fn matched(o: ?Token) {{
    match o {{
        .some(t) => {{ t.release(); }}
        .none => {{}}
    }}
}}

fn if_let(o: ?Token) {{
    if let .some(t) = o {{
        t.release();
    }}
}}

fn none_literal() -> ?Token {{
    let o: ?Token = .none;
    return o;
}}

fn from_call() -> i32 {{
    let o = make();
    let p = &o;
    let _ = p;
    return 0;
}}

fn make() -> ?Token {{ return .some(Token.make(1)); }}

fn none_arm(o: ?Token) -> ?Token {{
    match o {{
        .some(t) => {{ t.release(); return .none; }}
        .none => {{ return o; }}
    }}
}}

fn one_arm(o: Tri) -> i32 {{
    match o {{
        .a(t) => {{ t.release(); return 1; }}
        .b(held) => {{
            if held.id == 0 {{ return 2; }}
            return 3;
        }}
        .c(t) => {{ t.release(); return 4; }}
    }}
}}
"
    );
    expect(
        "enum",
        &src,
        &[
            "E1003 `o` is not consumed; no consuming function `o` scope_end=`return 0;`",
            "E1003 `held` is not consumed `held` scope_end=`return 2;` scope_end=`return 3;` fix=`\n        defer { held.release(); }`",
        ],
    );
}

#[test]
fn enum_obligations_follow_results_tuples_and_fields() {
    let src = format!(
        "{TOKEN}
enum Value {{ token: Token, number: i64 }}
enum Error {{ no }}
linear struct Rejected {{ value: Value }}

fn make() -> Value ! Error {{ return .token(Token.make(1)); }}
fn by_catch() {{
    let result = make() catch _ => {{ return; }};
    _ = &result;
}}
fn from_pair(pair: (Value, i64), ok: bool) -> Value ! Error {{
    let (root, _) = pair;
    if !ok {{ fail .no; }}
    return root;
}}
fn recover(f: Rejected) {{
    let Rejected.{{ value }} = f;
    _ = &value;
}}
fn valid_recovery(f: Rejected) {{
    let Rejected.{{ value }} = f;
    match value {{
        .token(t) => {{ t.release(); }}
        .number(_) => {{}}
    }}
}}
fn known_number(flag: bool) {{
    let maybe: ?Value = if flag {{ .some(.number(1)) }} else {{ .none }};
    let n = maybe orelse {{ return; }};
    _ = &n;
}}
"
    );
    expect(
        "nested-enums",
        &src,
        &[
            "E1003 `result` is not consumed; no consuming function `result` scope_end=`}`",
            "E1003 `root` is not consumed; no consuming function `root` scope_end=`fail .no;`",
            "E1003 `value` is not consumed; no consuming function `value` scope_end=`}`",
        ],
    );
}

#[test]
fn nested_enum_moves_discharge_only_the_selected_payload() {
    let src = [
        TOKEN,
        "
enum Rejected { full: Token, closed: Token }
enum Event { sent, unsent: Rejected }

fn recover(e: Event) {
    match e {
        .unsent(.full(t)) => { t.release(); }
        .unsent(.closed(t)) => { t.release(); }
        .sent => {}
    }
}

fn incomplete(e: Event) {
    match e {
        .unsent(.full(t)) => { t.release(); }
        else => {}
    }
}

fn one_path_only(pending: Event, check: bool) {
    if check {
        match pending {
            .unsent(.full(t)) => { t.release(); }
            .unsent(.closed(t)) => { t.release(); }
            .sent => {}
        }
    }
}

fn untouched_result() {
    let r: Result[?Token, i64] = .ok(.none);
    _ = &r;
}
",
    ]
    .concat();
    expect(
        "nested-variants",
        &src,
        &[
            "E1003 `e` is not consumed; no consuming function `e` scope_end=`}`",
            "E1003 `pending` is not consumed; no consuming function `pending` scope_end=`}`",
            "E1003 `r` is not consumed; no consuming function `r` scope_end=`}`",
        ],
    );
}

#[test]
fn an_unseen_optional_field_can_still_hold_a_token() {
    let src = format!(
        "{TOKEN}
linear struct Pair {{ token: Token, maybe: ?Token }}
fn partial(p: Pair, flag: bool) {{
    p.token.release();
    if flag {{
        if let .some(t) = p.maybe {{ t.release(); }}
    }}
}}
fn overwrite(p: &mut Pair) {{ p.maybe = .none; }}
fn complete(p: Pair) {{
    p.token.release();
    if let .some(t) = p.maybe {{ t.release(); }}
}}
fn known_empty(t: Token) {{
    let p = Pair.{{ token: t, maybe: .none }};
    let x = p.maybe;
    p.token.release();
    _ = &x;
}}
"
    );
    expect(
        "optional-field",
        &src,
        &[
            "E1003 `p` is not consumed; no consuming function `p` scope_end=`}`",
            "E1004 assignment overwrites a linear value `p.maybe = .none;`",
        ],
    );
}

#[test]
fn mutation_and_index_aliases_do_not_preserve_an_empty_variant() {
    let src = format!(
        "{TOKEN}
enum Item {{ empty, full: Token }}
linear struct Pair {{ first: Token, other: Item }}
fn take(x: Item) {{
    match x {{
        .empty => {{}}
        .full(t) => {{ t.release(); }}
    }}
}}
fn fill(x: &mut Item, t: Token) {{
    take(@replace(&mut x.*, .full(t)));
}}
fn stale(x: Token, t: Token) {{
    var p = Pair.{{ first: x, other: .empty }};
    fill(&mut p.other, t);
    p.first.release();
}}
fn aliases(x: Token) {{
    var a = [2]Item.{{ Item.empty, Item.full(x) }};
    take(@replace(&mut a[0], .empty));
    let v = @replace(&mut a[1], .empty);
    _ = &v;
    for item in a {{ take(item); }}
}}
fn overwrite(x: Token) {{
    var a = [2]Item.{{ Item.empty, Item.full(x) }};
    take(@replace(&mut a[0], .empty));
    a[1] = .empty;
    for item in a {{ take(item); }}
}}
"
    );
    expect(
        "variant-aliases",
        &src,
        &[
            "E1003 `p` is not consumed; no consuming function `p` scope_end=`}`",
            "E1003 `v` is not consumed; no consuming function `v` scope_end=`}`",
            "E1004 assignment overwrites a linear value `a[1] = .empty;`",
        ],
    );
}

#[test]
fn results_are_consumed_on_every_arm() {
    let src = format!(
        "{TOKEN}
enum E {{ no }}

fn parse(ok: bool) -> Token ! E {{
    if !ok {{ fail .no; }}
    return Token.make(1);
}}

fn by_try(ok: bool) -> i32 ! E {{
    let t = try parse(ok);
    let id = t.id;
    t.release();
    return id;
}}

fn by_catch(ok: bool) -> i32 {{
    let t = parse(ok) catch _ => {{ return 0; }};
    let id = t.id;
    t.release();
    return id;
}}

fn by_orelse() -> i32 {{
    let o: ?Token = .some(Token.make(1));
    let t = o orelse {{ return 0; }};
    let id = t.id;
    t.release();
    return id;
}}

fn handed_off(ok: bool) -> Token ! E {{
    let t = Token.make(1);
    errdefer {{ t.release(); }}
    let u = try parse(ok);
    u.release();
    return t;
}}

fn leaked(ok: bool) -> i32 ! E {{
    let t = try parse(ok);
    return t.id;
}}
"
    );
    expect(
        "result",
        &src,
        &[
            "E1003 `t` is not consumed `t` scope_end=`return t.id;` fix=`\n    defer { t.release(); }`",
        ],
    );
}

#[test]
fn defer_moves_are_e1005() {
    let src = format!(
        "{TOKEN}
fn both() {{
    let t = Token.make(1);
    defer {{ t.release(); }}
    t.release();
}}

fn borrowed() -> i32 {{
    let t = Token.make(1);
    defer {{ t.release(); }}
    return t.id;
}}
"
    );
    expect(
        "defer",
        &src,
        &["E1005 moved while a deferred block still uses it `t` defer=`defer { t.release(); }`"],
    );
}

#[test]
fn an_unconsumed_linear_temporary_is_e1003() {
    let src = format!(
        "{TOKEN}
fn leaked() -> i32 {{
    let id = Token.make(1).id;
    return id;
}}

fn bound() -> i32 {{
    let t = Token.make(1);
    let id = t.id;
    t.release();
    return id;
}}
"
    );
    expect(
        "temp",
        &src,
        &["E1003 a temporary is not consumed; consuming functions: release `Token.make(1)`"],
    );
}

#[test]
fn replace_swap_take_and_forget_are_not_moves() {
    let src = format!(
        "{TOKEN}
fn replaced() -> i32 {{
    var t = Token.make(1);
    let old = @replace(&mut t, Token.make(2));
    let a = old.id;
    old.release();
    let b = t.id;
    t.release();
    return a + b;
}}

fn swapped() -> i32 {{
    var a = Token.make(1);
    var b = Token.make(2);
    @swap(&mut a, &mut b);
    let ia = a.id;
    let ib = b.id;
    a.release();
    b.release();
    return ia + ib;
}}

fn forgotten() {{
    let t = Token.make(1);
    @forget(t);
}}

fn taken(p: &mut ?Token) -> i32 {{
    let o = p.take();
    match o {{
        .some(t) => {{
            let id = t.id;
            t.release();
            return id;
        }}
        .none => {{ return 0; }}
    }}
}}
"
    );
    expect("builtins", &src, &[]);
    expect(
        "swapped-obligation",
        "linear struct Token { id: i32 }
fn leak(t: Token) {
    var a: ?Token = .some(t);
    var b: ?Token = .none;
    @swap(&mut a, &mut b);
}
",
        &["E1003 `b` is not consumed; no consuming function `b` scope_end=`}`"],
    );
}

#[test]
fn moves_out_of_a_deref_an_element_or_a_static_are_e1002() {
    let src = format!(
        "{MOVED}
{TOKEN}
static item: M = M.{{ v: 1 }};

fn from_ref(r: &M) -> M {{
    return r.*;
}}

fn from_elem(a: [2]M) -> M {{
    return a[0];
}}

fn from_linear_elem(a: [1]Token) -> Token {{
    return a[0];
}}

fn from_static() -> M {{
    return item;
}}

fn reborrowed(p: &mut M) -> i64 {{
    poke(p);
    return p.v;
}}

fn poke(p: &mut M) {{
    p.v = p.v + 1;
}}

fn bound_ref(p: &mut M) -> i64 {{
    let q = p;
    return p.v + q.v;
}}
"
    );
    expect(
        "illegal",
        &src,
        &[
            "E1002 cannot move out of a borrow, an element or a static; use `@replace`, `@swap` or `.take()` `r.*`",
            "E1002 cannot move out of a borrow, an element or a static; use `@replace`, `@swap` or `.take()` `return a[0];`",
            "E1003 `a` is not consumed; no consuming function `a` scope_end=`return a[0];`",
            "E1002 cannot move out of a borrow, an element or a static; use `@replace`, `@swap` or `.take()` `return a[0];`",
            "E1002 cannot move out of a borrow, an element or a static; use `@replace`, `@swap` or `.take()` `return item;`",
            "E1001 was moved `p.v` move=`let q = p;`",
        ],
    );
}

#[test]
fn closures_move_captures_by_the_call_mode() {
    let src = format!(
        "{MOVED}
fn once_ok() -> i64 {{
    let m = M.{{ v: 1 }};
    let f = fn [m]() -> i64 {{
        let x = m;
        return x.v;
    }};
    return f();
}}

fn once_outer() -> i64 {{
    let m = M.{{ v: 1 }};
    let f = fn [m]() -> i64 {{ return m.v; }};
    return m.v + f();
}}

fn mut_ok() -> i64 {{
    var m = M.{{ v: 1 }};
    var f = fn [&mut m]() -> i64 {{ return m.v; }};
    return f();
}}

fn mut_moves() -> i64 {{
    var m = M.{{ v: 1 }};
    var f = fn [&mut m]() -> i64 {{
        let p = m;
        return p.v;
    }};
    return f();
}}
"
    );
    expect(
        "closure",
        &src,
        &[
            "E1001 was moved `m.v` move=`fn [m]() -> i64 { return m.v; }`",
            "E1002 cannot move out of a borrow, an element or a static; use `@replace`, `@swap` or `.take()` `let p = m;`",
        ],
    );
}

#[test]
fn a_type_parameter_without_discard_is_linear() {
    expect(
        "generic",
        "fn drop_it[T](x: T) {}\nfn kept[T: Discard](x: T) {}\n",
        &["E1003 `x` is not consumed `x` scope_end=`}` fix=`: Discard`"],
    );
}

#[test]
fn a_consuming_for_moves_the_array() {
    let src = format!(
        "{MOVED}
fn later() -> [2]M {{
    let ms: [2]M = [2]M.{{ M.{{ v: 1 }}, M.{{ v: 2 }} }};
    for m in ms {{
        let _ = m.v;
    }}
    return pass(ms);
}}

fn pass(a: [2]M) -> [2]M {{ return a; }}

fn copied() -> i64 {{
    let xs: [2]i64 = [2]i64.{{ 1, 2 }};
    var total = 0;
    for x in xs {{
        total = total + x;
    }}
    return total + xs[0];
}}
"
    );
    expect(
        "forloop",
        &src,
        &["E1001 was moved `ms` move=`for m in ms {\n        let _ = m.v;\n    }`"],
    );
}

#[test]
fn overwriting_a_linear_value_is_e1004() {
    let src = format!(
        "{TOKEN}
fn overwritten() {{
    var t = Token.make(1);
    t = Token.make(2);
    t.release();
}}

fn after_move() {{
    var t = Token.make(1);
    let u = t;
    u.release();
    t = Token.make(2);
    t.release();
}}
"
    );
    expect(
        "assign",
        &src,
        &["E1004 assignment overwrites a linear value `t = Token.make(2);`"],
    );
}

fn expect_clean(name: &str, source: &str) {
    let analysis = analyze_main(name, source);
    assert_reached_phase_8(&analysis);
    assert_eq!(
        e10(&analysis),
        Vec::<String>::new(),
        "other diagnostics: {:?}",
        others(&analysis)
    );
}

#[test]
fn match_of_a_result_moves_every_payload() {
    let src = "\
enum E { no }

fn f(ok: bool) -> i64 ! E {
    if !ok { fail .no; }
    return 1;
}

fn g(ok: bool) -> i64 {
    let r = f(ok);
    match r {
        .ok(v) => { return v; }
        .err(_) => { return 0; }
    }
}

fn h(ok: bool) -> i64 {
    let r = f(ok);
    match r {
        .ok(v) => { return v; }
        .err(e) => {
            match e {
                .no => { return 0; }
            }
        }
    }
}

fn w(ok: bool) -> i64 {
    var r = f(ok);
    while let .ok(v) = r {
        return v;
    }
    match r {
        .ok(_) => { return 0; }
        .err(_) => { return 0; }
    }
}

fn k(ok: bool) -> i64 {
    let r = f(ok);
    if let .ok(v) = r {
        return v;
    }
    return 0;
}

fn unused(ok: bool) -> i64 {
    let r = f(ok);
    match &r {
        .ok(_) => { return 1; }
        .err(_) => { return 0; }
    }
}
";
    let analysis = analyze_main("resmatch", src);
    assert_reached_phase_8(&analysis);
    let got = e10(&analysis);
    assert!(
        got.iter().all(|d| d.contains("`r`")),
        "only `r` should be reported, got {got:?}\nother: {:?}",
        others(&analysis)
    );
    assert!(
        got.iter()
            .any(|d| d.starts_with("E1003") && d.contains("`r`")),
        "if let and match &r stay E1003, got {got:?}"
    );
    assert_eq!(got.len(), 2, "k and unused, got {got:?}");
}

#[test]
fn nested_result_patterns_take_the_payload_only_on_a_selected_arm() {
    let src = [
        TOKEN,
        "
copy enum Problem { read: i64, other }

fn good(r: Result[(i64, ?Token), Problem]) {
    match &r {
        .err(.read(_)) => {}
        else => {}
    }
    match r {
        .err(.read(n)) if n == 1 => {}
        .err(.read(_)) => {}
        .err(.other) => {}
        .ok((0, .none)) => {}
        .ok((_, .some(t))) => { t.release(); }
        .ok((_, .none)) => {}
    }
}

fn leaked(r: Result[?Token, Problem]) {
    match r {
        .ok(.some(t)) => { _ = &t; }
        .ok(.none) => {}
        .err(_) => {}
    }
}

fn borrowed(r: Result[i64, Problem]) {
    match &r {
        .ok(_) => {}
        .err(.read(_)) => {}
        .err(.other) => {}
    }
}
",
    ]
    .concat();
    expect(
        "nested-result-patterns",
        &src,
        &[
            "E1003 `t` is not consumed `t` scope_end=`.ok(.some(t)) => { _ = &t; }` fix=`\n        defer { t.release(); }`",
            "E1003 `r` is not consumed; no consuming function `r` scope_end=`}`",
        ],
    );
}

#[test]
fn intact_tuples_preserve_unknown_and_result_obligations() {
    let src = [
        TOKEN,
        "
enum Problem { bad }
fn empty() {
    let p: (i64, ?Token) = (0, .none);
    _ = &p;
}
fn make() -> (i64, ?Token) { return (1, .some(Token.make(3))); }
fn conditional(flag: bool) {
    let maybe: (i64, ?Token) = if flag { (0, .none) } else { make() };
    _ = &maybe;
}
fn unhandled(r: Result[i64, Problem]) {
    let pair: (?Token, Result[i64, Problem]) = (.none, r);
    _ = &pair;
}
fn nominal(t: Token) {
    let live: (?Token, Token) = (.none, t);
    _ = &live;
}
",
    ]
    .concat();
    expect(
        "intact-tuples",
        &src,
        &[
            "E1003 `maybe` is not consumed; no consuming function `maybe` scope_end=`}`",
            "E1003 `pair` is not consumed; no consuming function `pair` scope_end=`}`",
            "E1003 `live` is not consumed; no consuming function `live` scope_end=`}`",
        ],
    );
}

#[test]
fn only_a_result_obligates_every_variant() {
    let src = "\
linear struct Token { id: i32 }

impl Token {
    fn make(id: i32) -> Token { return Token.{ id: id }; }
    fn release(self: Token) { let Token.{ id: _ } = self; }
}

enum Two { a: Token, b: i64 }

fn borrowed() {
    let e: Two = .b(5);
    match &e {
        .a(_) => {}
        .b(_) => {}
    }
}

fn taken(e: Two) -> i64 {
    match e {
        .a(t) => { t.release(); return 0; }
        .b(n) => { return n; }
    }
}

fn leaked() {
    let e: Two = .a(Token.make(1));
    match &e {
        .a(_) => {}
        .b(_) => {}
    }
}
";
    expect(
        "enum2",
        src,
        &["E1003 `e` is not consumed; no consuming function `e` scope_end=`}`"],
    );
}

#[test]
fn a_consuming_for_of_linear_elements_is_consumed_at_the_normal_exit() {
    let src = "\
linear struct Token { id: i32 }

impl Token {
    fn make(id: i32) -> Token { return Token.{ id: id }; }
    fn release(self: Token) { let Token.{ id: _ } = self; }
}

fn finished() {
    let ts = [2]Token.{ Token.make(1), Token.make(2) };
    for t in ts {
        t.release();
    }
}

fn early() {
    let ts = [2]Token.{ Token.make(1), Token.make(2) };
    for t in ts {
        t.release();
        break;
    }
}
";
    let analysis = analyze_main("linarray", src);
    assert_reached_phase_8(&analysis);
    assert_eq!(
        e10(&analysis),
        Vec::<String>::new(),
        "other diagnostics: {:?}",
        others(&analysis)
    );
    let codes: Vec<&str> = analysis.diagnostics.iter().map(|d| d.code).collect();
    assert!(
        codes.contains(&"E0613"),
        "an early break of a linear consuming for is E0613, got {codes:?}"
    );
}

#[test]
fn an_fnonce_closure_reports_a_leaked_capture() {
    let src = "\
linear struct Token { id: i32 }

impl Token {
    fn make(id: i32) -> Token { return Token.{ id: id }; }
    fn release(self: Token) { let Token.{ id: _ } = self; }
}

fn f() {
    let a = Token.make(1);
    let b = Token.make(2);
    let c = fn [a, b]() { a.release(); };
    c();
}

fn both() {
    let a = Token.make(1);
    let b = Token.make(2);
    let c = fn [a, b]() {
        a.release();
        b.release();
    };
    c();
}
";
    expect(
        "once2",
        src,
        &["E1003 `b` is not consumed; consuming functions: release `b` scope_end=`}`"],
    );
}

#[test]
fn a_second_use_after_reassign_is_its_own_e1001() {
    expect(
        "twice",
        "\
struct Buf { len: i64 }

fn take(b: Buf) -> i64 { return b.len; }

fn f() -> i64 {
    var b = Buf.{ len: 1 };
    let n = take(b);
    let m = b.len;
    b = Buf.{ len: 2 };
    let k = take(b);
    return n + m + k + b.len;
}
",
        &[
            "E1001 was moved `b.len` move=`b`",
            "E1001 was moved `b.len` move=`b`",
        ],
    );
}

#[test]
fn e1003_lists_fallible_close_without_swallowing_its_error() {
    expect(
        "fallible_close",
        "\
import std.fs.Fs;
import std.fs.OpenErr;

fn leak(fs: &Fs, path: []u8) -> void ! OpenErr {
    let f = try fs.open(path);
}
",
        &["E1003 `f` is not consumed; consuming functions: close `f` scope_end=`}`"],
    );
}

#[test]
fn e1003_only_defers_join_for_a_void_result() {
    expect(
        "task_cleanup",
        "\
import std.mem.Box;
import std.mem.Heap;

fn unit() {}
fn number() -> i64 { return 7; }
fn owned(b: Box[i64, Heap]) -> Box[i64, Heap] { return b; }

fn leak(b: Box[i64, Heap]) {
    scope s {
        let a = spawn unit() in s;
        let n = spawn number() in s;
        let h = spawn owned(b) in s;
        a.wait();
        n.wait();
        h.wait();
    }
}
",
        &[
            "E1003 `a` is not consumed `a` fix=`\n        defer { a.join(); }`",
            "E1003 `n` is not consumed; consuming functions: join `n`",
            "E1003 `h` is not consumed; consuming functions: join `h`",
        ],
    );
}

#[test]
fn e1003_only_suggests_methods_whose_impl_bounds_hold() {
    expect(
        "bounded_consumer",
        "\
import std.map.Map;
import std.mem.Heap;

linear struct Token { id: i64 }

fn leak(heap: Heap) {
    let owned = Map[i64, Token, Heap].init(heap);
    let plain = Map[i64, i64, Heap].init(heap);
}
",
        &[
            "E1003 `owned` is not consumed; no consuming function `owned` scope_end=`}`",
            "E1003 `plain` is not consumed `plain` scope_end=`}` fix=`\n    defer { plain.deinit(); }`",
        ],
    );
}

#[test]
fn e1003_only_counts_infallible_methods_for_automatic_defer() {
    let src = format!(
        "{TOKEN}
enum Error {{ failed }}
impl Token {{
    fn commit(self: Token) -> void ! Error {{ self.release(); }}
    fn inspect(self: &Token) -> i32 {{ return self.id; }}
    fn send(self: Token, n: i32) -> void ! Error {{ self.release(); }}
}}
fn parameter(t: Token) {{}}
fn local() {{
    let x = Token.make(1);
}}
"
    );
    expect(
        "mixed_consumers",
        &src,
        &[
            "E1003 `t` is not consumed; consuming functions: release, commit `t` scope_end=`}`",
            "E1003 `x` is not consumed `x` scope_end=`}` fix=`\n    defer { x.release(); }`",
        ],
    );
}

#[test]
fn an_e1003_fix_follows_the_whole_let() {
    let src = "\
linear struct Token { id: i32 }

impl Token {
    fn make(id: i32) -> Token { return Token.{ id: id }; }
    fn release(self: Token) { let Token.{ id: _ } = self; }
}

fn f() -> i32 {
    let t = Token.make(
        1);
    return t.id;
}
";
    let analysis = analyze_main("multiline", src);
    assert_reached_phase_8(&analysis);
    assert_eq!(
        e10(&analysis),
        vec![
            "E1003 `t` is not consumed `t` scope_end=`return t.id;` fix=`\n    defer { t.release(); }`"
                .to_string(),
        ],
        "other diagnostics: {:?}",
        others(&analysis)
    );
    let edit = analysis
        .diagnostics
        .iter()
        .find(|d| d.code == "E1003")
        .and_then(|d| d.fixes.first())
        .and_then(|f| f.edits.first())
        .expect("fix");
    let at = edit.span.start;
    assert_eq!(
        src.as_bytes().get(at - 1).copied(),
        Some(b';'),
        "the defer must follow the let statement, not its first line"
    );
}

#[test]
fn fn_and_fnmut_are_discard_in_sema() {
    expect_clean(
        "fnbound",
        "\
fn g[F: Fn(i64) -> i64](f: F) -> i64 {
    let n = f(1);
    _ = f;
    return n;
}

fn h[F: FnMut(i64) -> i64](f: F) {
    _ = f;
}
",
    );
}

#[test]
fn copy_option_and_copy_array_are_not_consumed() {
    expect_clean(
        "optcopy",
        "\
fn f(o: ?i64) -> i64 {
    match o {
        .some(v) => { return v + (o orelse 0); }
        .none => { return 0; }
    }
}

fn g(o: ?i64) -> i64 {
    let a = o orelse 1;
    let b = o orelse 2;
    return a + b;
}

fn h(xs: [3]i64) -> i64 {
    var s: i64 = 0;
    for x in xs {
        s = s + x;
    }
    return s + xs[0];
}
",
    );
}

#[test]
fn never_call_in_a_catch_block_cannot_join_with_an_uninitialized_value() {
    let analysis = analyze_main(
        "never_catch",
        r#"
fn die() -> never { @panic("failed"); }
fn read() -> i64 ! i64 { return 3; }
fn f() -> i64 {
    let v = read() catch _ => { die(); };
    return v;
}
"#,
    );
    assert_reached_phase_8(&analysis);
    assert!(
        analysis.diagnostics.is_empty(),
        "{:?}",
        analysis.diagnostics
    );
}

#[test]
fn fallthrough_void_handlers_initialize_the_expression_on_both_edges() {
    let analysis = analyze_main(
        "void_handlers",
        "\
enum Error { failed }
fn handle(result: Result[void, Error], value: ?void) {
    _ = result catch _ => {};
    let unit = value orelse {};
    _ = unit;
}
",
    );
    assert_reached_phase_8(&analysis);
    assert!(
        analysis.diagnostics.is_empty(),
        "{:?}",
        analysis.diagnostics
    );
}
