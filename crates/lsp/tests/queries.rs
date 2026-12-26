mod common;

use common::*;
use ingot_lsp::Json;

const LIB: &str = r#"/// A ticket.
pub struct Ticket {
    /// The seat.
    pub seat: i64,
}

/// Adds one.
pub fn helper(value: i64) -> i64 {
    return value + 1;
}

impl Ticket {
    /// Twice the seat.
    pub fn twice(self: &Ticket) -> i64 {
        return self.seat + self.seat;
    }
}
"#;

const MAIN: &str = r#"import app.lib;
import std.Env;

/// Adds two.
fn add(a: i64, b: i64) -> i64 {
    return a + b;
}

fn env(value: &Env) -> i64 {
    return 0;
}

fn run(t: lib.Ticket) -> i64 {
    let x = t.seat;
    let y = lib.helper(x);
    return add(x, y) + t.twice();
}
"#;

fn position(text: &str, needle: &str, delta: usize) -> Json {
    let offset = text.find(needle).unwrap_or_else(|| panic!("{needle}")) + delta;
    let line = text[..offset].matches('\n').count();
    let start = text[..offset].rfind('\n').map(|i| i + 1).unwrap_or(0);
    obj(vec![("line", n(line)), ("character", n(offset - start))])
}

fn position_utf16(text: &str, needle: &str, delta: usize) -> Json {
    let offset = text.find(needle).unwrap_or_else(|| panic!("{needle}")) + delta;
    let line = text[..offset].matches('\n').count();
    let start = text[..offset].rfind('\n').map(|i| i + 1).unwrap_or(0);
    obj(vec![
        ("line", n(line)),
        ("character", n(text[start..offset].encode_utf16().count())),
    ])
}

fn location(client: &mut Client, uri: &str, text: &str, needle: &str, delta: usize) -> Json {
    let id = client.request(
        "textDocument/definition",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(uri))])),
            ("position", position(text, needle, delta)),
        ]),
    );
    let response = client.response(id);
    assert!(response.get("error").is_none(), "{response:?}");
    response.get("result").cloned().unwrap()
}

fn fixture() -> (std::path::PathBuf, std::path::PathBuf, String, String) {
    let dir = package(
        "queries",
        "name = \"app\"\n",
        &[("lib.ingot", LIB), ("main.ingot", MAIN)],
    );
    let lib = uri(&dir.join("lib.ingot"));
    let main = uri(&dir.join("main.ingot"));
    let main_path = dir.join("main.ingot");
    (dir, main_path, lib, main)
}

#[test]
fn definition_same_file_other_file_and_std() {
    let (_dir, _main_path, lib, main) = fixture();
    let mut client = Client::spawn(&[]);
    client.initialize(true);
    client.open(&main, MAIN);
    client.published(&main);

    let same = location(&mut client, &main, MAIN, "add(x, y)", 0);
    let same = match same {
        Json::Array(items) => items,
        other => panic!("expected locations, got {other:?}"),
    };
    assert_eq!(same.len(), 1, "{same:?}");
    assert_eq!(
        same[0].get("uri").and_then(Json::as_str),
        Some(main.as_str())
    );
    assert_eq!(
        same[0]
            .get("range")
            .and_then(|range| range.get("start"))
            .and_then(|point| point.get("line"))
            .and_then(Json::as_i64),
        Some(4)
    );

    // A field in a file that is not open.
    let other = location(&mut client, &main, MAIN, "t.seat", 2);
    let other = match other {
        Json::Array(items) => items,
        other => panic!("expected locations, got {other:?}"),
    };
    assert_eq!(
        other[0].get("uri").and_then(Json::as_str),
        Some(lib.as_str())
    );
    assert_eq!(
        other[0]
            .get("range")
            .and_then(|range| range.get("start"))
            .and_then(|point| point.get("line"))
            .and_then(Json::as_i64),
        Some(3)
    );

    let std_file = ingot_driver::loader::std_root()
        .map(|root| uri(&ingot_driver::files::normalize(&root).join("main.ingot")))
        .unwrap();
    let std_item = location(&mut client, &main, MAIN, "&Env", 1);
    let std_item = match std_item {
        Json::Array(items) => items,
        other => panic!("expected locations, got {other:?}"),
    };
    assert_eq!(
        std_item[0].get("uri").and_then(Json::as_str),
        Some(std_file.as_str())
    );

    // Nothing at a whitespace position.
    let id = client.request(
        "textDocument/definition",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&main))])),
            ("position", position(MAIN, "\n\n", 1)),
        ]),
    );
    let response = client.response(id);
    assert_eq!(response.get("result"), Some(&Json::Null), "{response:?}");
}

#[test]
fn hover_shows_signatures_docs_and_local_types() {
    let (_dir, _main_path, _lib, main) = fixture();
    let mut client = Client::spawn(&[]);
    client.initialize(true);
    client.open(&main, MAIN);
    client.published(&main);

    let id = client.request(
        "textDocument/hover",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&main))])),
            ("position", position(MAIN, "fn add", 3)),
        ]),
    );
    let response = client.response(id);
    let value = response
        .get("result")
        .and_then(|result| result.get("contents"))
        .and_then(|contents| contents.get("value"))
        .and_then(Json::as_str)
        .unwrap_or_else(|| panic!("no hover: {response:?}"));
    assert!(value.contains("fn add(a: i64, b: i64) -> i64"), "{value}");
    assert!(value.contains("Adds two."), "{value}");

    let id = client.request(
        "textDocument/hover",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&main))])),
            ("position", position(MAIN, "lib.helper(x)", 11)),
        ]),
    );
    let response = client.response(id);
    let value = response
        .get("result")
        .and_then(|result| result.get("contents"))
        .and_then(|contents| contents.get("value"))
        .and_then(Json::as_str)
        .unwrap_or_else(|| panic!("no hover: {response:?}"));
    assert!(value.contains("x: i64"), "{value}");

    let id = client.request(
        "textDocument/hover",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&main))])),
            ("position", position(MAIN, "\n\n", 1)),
        ]),
    );
    let response = client.response(id);
    assert_eq!(response.get("result"), Some(&Json::Null), "{response:?}");
}

#[test]
fn document_symbols_have_names_kinds_and_containers() {
    let (_dir, _main_path, lib, main) = fixture();
    let mut client = Client::spawn(&[]);
    client.initialize(false);
    client.open(&lib, LIB);
    client.open(&main, MAIN);
    client.published(&main);

    let id = client.request(
        "textDocument/documentSymbol",
        obj(vec![("textDocument", obj(vec![("uri", s(&main))]))]),
    );
    let response = client.response(id);
    let symbols = match response.get("result") {
        Some(Json::Array(items)) => items,
        other => panic!("expected symbols, got {other:?}"),
    };
    assert!(symbols.iter().any(|symbol| {
        symbol.get("name").and_then(Json::as_str) == Some("add")
            && symbol.get("kind").and_then(Json::as_i64) == Some(12)
    }));

    let id = client.request(
        "textDocument/documentSymbol",
        obj(vec![("textDocument", obj(vec![("uri", s(&lib))]))]),
    );
    let response = client.response(id);
    let symbols = match response.get("result") {
        Some(Json::Array(items)) => items,
        other => panic!("expected symbols, got {other:?}"),
    };
    let ticket = symbols
        .iter()
        .find(|symbol| symbol.get("name").and_then(Json::as_str) == Some("Ticket"))
        .expect("Ticket");
    assert_eq!(ticket.get("kind").and_then(Json::as_i64), Some(23));
    let field = symbols
        .iter()
        .find(|symbol| symbol.get("name").and_then(Json::as_str) == Some("seat"))
        .expect("seat");
    assert_eq!(field.get("kind").and_then(Json::as_i64), Some(8));
    assert_eq!(
        field.get("containerName").and_then(Json::as_str),
        Some("app.lib.Ticket")
    );
    let method = symbols
        .iter()
        .find(|symbol| symbol.get("name").and_then(Json::as_str) == Some("twice"))
        .expect("twice");
    assert_eq!(method.get("kind").and_then(Json::as_i64), Some(6));
}

#[test]
fn workspace_symbols_search_every_open_package() {
    let (_dir, _main_path, _lib, main) = fixture();
    let mut client = Client::spawn(&[]);
    client.initialize(false);
    client.open(&main, MAIN);
    client.published(&main);

    let id = client.request("workspace/symbol", obj(vec![("query", s("Ticket"))]));
    let response = client.response(id);
    let symbols = match response.get("result") {
        Some(Json::Array(items)) => items,
        other => panic!("expected symbols, got {other:?}"),
    };
    assert!(
        symbols
            .iter()
            .any(|symbol| { symbol.get("name").and_then(Json::as_str) == Some("Ticket") }),
        "{symbols:?}"
    );
    assert!(symbols.iter().any(|symbol| {
        symbol.get("name").and_then(Json::as_str) == Some("twice")
            && symbol.get("kind").and_then(Json::as_i64) == Some(6)
    }));
}

#[test]
fn a_query_uses_the_unsaved_overlay() {
    let dir = package(
        "overlay-query",
        "name = \"app\"\n",
        &[("main.ingot", "fn f() -> i64 { return 0; }\n")],
    );
    let file = uri(&dir.join("main.ingot"));
    let changed = "fn f() -> i64 { return g(); }\nfn g() -> i64 { return 1; }\n";
    let mut client = Client::spawn(&[]);
    client.initialize(true);
    client.open(&file, "fn f() -> i64 { return 0; }\n");
    client.published(&file);
    client.change(&file, changed);
    let position = position(changed, "g()", 0);
    let id = client.request(
        "textDocument/definition",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&file))])),
            ("position", position),
        ]),
    );
    let response = client.response(id);
    let locations = match response.get("result") {
        Some(Json::Array(items)) => items,
        other => panic!("expected locations, got {other:?}"),
    };
    assert_eq!(
        locations[0]
            .get("range")
            .and_then(|range| range.get("start"))
            .and_then(|point| point.get("line"))
            .and_then(Json::as_i64),
        Some(1)
    );
}

#[test]
fn a_utf16_position_after_a_multi_byte_character_is_converted() {
    let text = "fn g(s: []u8, n: i64) -> i64 { return n; }\nfn f() -> i64 {\n    let n = 1;\n    return g(\"😀\", n);\n}\n";
    let dir = package("utf16-query", "name = \"app\"\n", &[("main.ingot", text)]);
    let file = uri(&dir.join("main.ingot"));
    let mut client = Client::spawn(&[]);
    client.initialize(false);
    client.open(&file, text);
    client.published(&file);
    let id = client.request(
        "textDocument/definition",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&file))])),
            ("position", position_utf16(text, "n);", 0)),
        ]),
    );
    let response = client.response(id);
    let locations = match response.get("result") {
        Some(Json::Array(items)) => items,
        other => panic!("expected locations, got {other:?}"),
    };
    let start = locations[0]
        .get("range")
        .and_then(|range| range.get("start"))
        .unwrap();
    assert_eq!(start.get("line").and_then(Json::as_i64), Some(2));
    assert_eq!(start.get("character").and_then(Json::as_i64), Some(8));
}

#[test]
fn formatting_uses_the_unsaved_document_and_negotiated_positions() {
    for utf8 in [true, false] {
        let (_, path, _, main) = fixture();
        let mut client = Client::spawn(&[]);
        let init = client.initialize(utf8);
        assert_eq!(
            init.get("capabilities")
                .unwrap()
                .get("documentFormattingProvider"),
            Some(&Json::Bool(true))
        );
        let text = "fn demo(){@debug(\"🍏\");}";
        client.open(&main, text);
        let request = |client: &mut Client| {
            let id = client.request(
                "textDocument/formatting",
                obj(vec![
                    ("textDocument", obj(vec![("uri", s(&main))])),
                    (
                        "options",
                        obj(vec![("insertSpaces", Json::Bool(true)), ("tabSize", n(4))]),
                    ),
                ]),
            );
            let response = client.response(id);
            response
                .get("result")
                .cloned()
                .unwrap_or_else(|| panic!("{response:?}"))
        };
        let Json::Array(edits) = request(&mut client) else {
            panic!("expected edits");
        };
        assert_eq!(edits.len(), 1);
        let end = if utf8 {
            text.len()
        } else {
            text.encode_utf16().count()
        };
        assert_eq!(
            edits[0]
                .get("range")
                .unwrap()
                .get("end")
                .unwrap()
                .get("character"),
            Some(&n(end))
        );
        let formatted = edits[0].get("newText").and_then(Json::as_str).unwrap();
        assert_eq!(formatted, "fn demo() {\n    @debug(\"🍏\");\n}\n");
        for next in [formatted, "fn unfinished("] {
            client.change(&main, next);
            assert_eq!(request(&mut client), Json::Array(vec![]));
        }
        assert_eq!(std::fs::read_to_string(path).unwrap(), MAIN);
    }
}

#[test]
fn references_and_rename_use_overlay_positions_and_unopened_files() {
    for utf8 in [true, false] {
        let (dir, path, lib, main) = fixture();
        let mut client = Client::spawn(&[]);
        client.initialize(utf8);
        let text = "import app.lib;\nfn run(n: i64) -> i64 { @debug(\"🍏\"); return lib.helper(n) + lib.helper(n); }\n";
        let pos = if utf8 { position } else { position_utf16 };
        client.open(&main, text);
        let mut request = |method, extra| {
            let mut params = vec![
                ("textDocument", obj(vec![("uri", s(&main))])),
                ("position", pos(text, "helper", 2)),
            ];
            params.extend(extra);
            let id = client.request(method, obj(params));
            client.response(id)
        };
        for include in [true, false] {
            let response = request(
                "textDocument/references",
                vec![(
                    "context",
                    obj(vec![("includeDeclaration", Json::Bool(include))]),
                )],
            );
            let Some(Json::Array(result)) = response.get("result") else {
                panic!("{response:?}")
            };
            assert_eq!(result.len(), 2 + usize::from(include), "{response:?}");
            assert_eq!(
                result.iter().any(|r| r.get("uri") == Some(&s(&lib))),
                include
            );
            assert_eq!(
                result
                    .iter()
                    .filter(|r| r.get("uri") == Some(&s(&main)))
                    .count(),
                2
            );
        }
        let highlights = request("textDocument/documentHighlight", vec![]);
        let Some(Json::Array(result)) = highlights.get("result") else {
            panic!("{highlights:?}")
        };
        assert_eq!(result.len(), 2);
        assert_eq!(result[0].get("kind"), Some(&n(2)));
        let range = obj(vec![
            ("start", pos(text, "helper", 0)),
            ("end", pos(text, "helper", 6)),
        ]);
        let prepare = request("textDocument/prepareRename", vec![]);
        assert_eq!(prepare.get("result"), Some(&range), "{prepare:?}");
        let rename = request("textDocument/rename", vec![("newName", s("increment"))]);
        let changes = rename
            .get("result")
            .and_then(|r| r.get("changes"))
            .unwrap_or_else(|| panic!("{rename:?}"));
        for (uri, len) in [(&lib, 1), (&main, 2)] {
            let Some(Json::Array(edits)) = changes.get(uri) else {
                panic!("{changes:?}")
            };
            assert_eq!(edits.len(), len);
            assert!(
                edits
                    .iter()
                    .all(|e| e.get("newText") == Some(&s("increment")))
            );
            if uri == &main {
                assert_eq!(edits[0].get("range"), Some(&range));
            }
        }
        let invalid = request("textDocument/rename", vec![("newName", s("fn"))]);
        assert!(invalid.get("error").is_some(), "{invalid:?}");
        assert_eq!(std::fs::read_to_string(path).unwrap(), MAIN);
        assert_eq!(std::fs::read_to_string(dir.join("lib.ingot")).unwrap(), LIB);
    }
}

#[test]
fn workspace_references_map_member_files_to_their_uris() {
    let text = "pub fn work(value: i64) -> i64 { return value; }\n";
    let dir = package(
        "members",
        "[workspace]\nmembers = [\"tools/*\"]\n",
        &[
            ("tools/lib/ingot.toml", "name = \"lib\"\n"),
            ("tools/lib/main.ingot", text),
            (
                "tools/app/ingot.toml",
                "name = \"app\"\n[deps]\nlib = { path = \"../lib\" }\n",
            ),
            (
                "tools/app/main.ingot",
                "import lib.work;\nfn f(value: i64) -> i64 { return work(value); }\n",
            ),
        ],
    );
    let lib = uri(&dir.join("tools/lib/main.ingot"));
    let app = uri(&dir.join("tools/app/main.ingot"));
    let mut client = Client::spawn(&[]);
    client.initialize(true);
    client.open(&lib, text);
    let id = client.request(
        "textDocument/references",
        obj(vec![
            ("textDocument", obj(vec![("uri", s(&lib))])),
            ("position", position(text, "work", 1)),
            (
                "context",
                obj(vec![("includeDeclaration", Json::Bool(true))]),
            ),
        ]),
    );
    let response = client.response(id);
    let Some(Json::Array(result)) = response.get("result") else {
        panic!("{response:?}")
    };
    assert_eq!(result.len(), 3, "{response:?}");
    assert_eq!(result[0].get("uri"), Some(&s(&app)));
    assert_eq!(result[2].get("uri"), Some(&s(&lib)));
}

#[test]
fn associated_types_follow_unsaved_changes_to_the_bound() {
    let lib = "pub interface Numbers { type Item; type Taken; }
pub interface Alphabet {
    /// The letter.
    type Item;
    type Taken;
}
";
    let main = "import app.lib;
struct Row {}
impl lib.Numbers for Row { type Item = i32; type Taken = i64; }
fn run[T.Item: Send, T: lib.Numbers](value: &T.Item) {}
";
    let dir = package(
        "associated",
        "name = \"app\"\n",
        &[("lib.ingot", lib), ("main.ingot", "")],
    );
    let library = uri(&dir.join("lib.ingot"));
    let path = dir.join("main.ingot");
    let doc = uri(&path);
    let mut client = Client::spawn(&[]);
    client.initialize(true);
    client.open(&doc, main);
    let changed = main.replace("T: lib.Numbers", "T: lib.Alphabet");
    for (source, target) in [(main, "Item;"), (changed.as_str(), "Item;\n")] {
        if source == changed {
            let range = obj(vec![
                ("start", position(main, "T: lib.Numbers", 7)),
                ("end", position(main, "T: lib.Numbers", 14)),
            ]);
            client.notify(
                "textDocument/didChange",
                obj(vec![
                    (
                        "textDocument",
                        obj(vec![("uri", s(&doc)), ("version", n(2))]),
                    ),
                    (
                        "contentChanges",
                        arr(vec![obj(vec![("range", range), ("text", s("Alphabet"))])]),
                    ),
                ]),
            );
        }
        let Json::Array(locations) = location(&mut client, &doc, source, "T.Item", 2) else {
            panic!("definition missing")
        };
        assert_eq!(locations.len(), 1);
        assert_eq!(locations[0].get("uri"), Some(&s(&library)));
        assert_eq!(
            locations[0].get("range").and_then(|r| r.get("start")),
            Some(&position(lib, target, 0))
        );
    }
    let mut request = |method, delta, extra| {
        let mut params = vec![
            ("textDocument", obj(vec![("uri", s(&doc))])),
            ("position", position(&changed, "T.Item", delta)),
        ];
        params.extend(extra);
        let id = client.request(method, obj(params));
        client.response(id)
    };
    let response = request("textDocument/hover", 2, vec![]);
    let hover = response
        .get("result")
        .and_then(|r| r.get("contents"))
        .and_then(|r| r.get("value"))
        .and_then(Json::as_str)
        .unwrap();
    assert!(
        hover.contains("type Item") && hover.contains("The letter."),
        "{hover}"
    );
    let response = request("textDocument/documentHighlight", 2, vec![]);
    let Some(Json::Array(highlights)) = response.get("result") else {
        panic!("{response:?}")
    };
    assert_eq!(highlights.len(), 2);
    for (h, needle) in highlights.iter().zip(["T.Item", "T.Item)"]) {
        assert_eq!(
            h.get("range").and_then(|r| r.get("start")),
            Some(&position(&changed, needle, 2))
        );
    }
    let response = request(
        "textDocument/references",
        2,
        vec![(
            "context",
            obj(vec![("includeDeclaration", Json::Bool(true))]),
        )],
    );
    let Some(Json::Array(references)) = response.get("result") else {
        panic!("{response:?}")
    };
    assert_eq!(references.len(), 3);
    for (delta, name, count) in [(0, "Input", 3), (2, "Element", 2)] {
        let response = request("textDocument/prepareRename", delta, vec![]);
        let first = response.get("result").unwrap();
        assert_eq!(
            first.get("start"),
            Some(&position(&changed, "T.Item", delta))
        );
        assert_eq!(
            first.get("end"),
            Some(&position(
                &changed,
                "T.Item",
                if delta == 0 { 1 } else { 6 }
            ))
        );
        let response = request("textDocument/rename", delta, vec![("newName", s(name))]);
        let changes = response
            .get("result")
            .and_then(|r| r.get("changes"))
            .unwrap_or_else(|| panic!("{response:?}"));
        let Some(Json::Array(edits)) = changes.get(&doc) else {
            panic!("{changes:?}")
        };
        assert_eq!(edits.len(), count);
        assert_eq!(edits[0].get("range"), Some(first));
        assert!(edits.iter().all(|e| e.get("newText") == Some(&s(name))));
        if delta == 0 {
            assert!(changes.get(&library).is_none());
        } else {
            let Some(Json::Array(edits)) = changes.get(&library) else {
                panic!("{changes:?}")
            };
            assert_eq!(edits.len(), 1);
            assert_eq!(
                edits[0].get("range").and_then(|r| r.get("start")),
                Some(&position(lib, "Item;\n", 0))
            );
        }
    }
    let response = request("textDocument/rename", 2, vec![("newName", s("Taken"))]);
    assert!(response.get("error").is_some(), "{response:?}");
    assert_eq!(std::fs::read_to_string(path).unwrap(), "");
    assert_eq!(std::fs::read_to_string(dir.join("lib.ingot")).unwrap(), lib);
}
