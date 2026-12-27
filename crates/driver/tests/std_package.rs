//! The standard library package at `std/`: it must resolve without a diagnostic, its
//! `Env` must have the fields of spec section 33.1, and its capability types must
//! have no public field (section 4.2).

use ingot_diag::source::Source;
use ingot_diag::timings::Timings;
use ingot_driver::loader;
use ingot_driver::pipeline::{self, UNCHECKED};
use ingot_syntax::ast::{Item, StructDecl, Ty};
use ingot_syntax::lexer::lex;
use ingot_syntax::parser::parse;
use std::path::{Path, PathBuf};

fn std_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../std")
}

fn module(name: &str) -> (Source, ingot_syntax::ast::Module) {
    let path = std_dir().join(name);
    let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    let source = Source::new(name, text);
    let (tokens, lex_diags) = lex(&source);
    let (ast, parse_diags) = parse(&source, tokens);
    assert!(
        lex_diags.is_empty() && parse_diags.is_empty(),
        "{name} must parse"
    );
    (source, ast)
}

fn structs(ast: &ingot_syntax::ast::Module) -> Vec<&StructDecl> {
    ast.items
        .iter()
        .filter_map(|i| match i {
            Item::Struct(s) => Some(s),
            _ => None,
        })
        .collect()
}

#[test]
fn std_resolves_without_a_diagnostic() {
    let analysis = pipeline::analyze_path(&std_dir()).expect("std loads");
    for d in &analysis.diagnostics {
        eprintln!("{}", d.to_human(&analysis.sources));
    }
    assert!(analysis.diagnostics.is_empty());
    // std's bodies are type-checked too (`ingot check std`), through ownership and
    // check removal. Its constants, including the executors' struct values, are
    // evaluated (S5b).
    assert!(
        analysis.not_implemented.is_empty(),
        "{:?}",
        analysis.not_implemented
    );
    assert!(!analysis.not_implemented.contains(&UNCHECKED.to_string()));
    assert_eq!(analysis.files, 26);
}

#[test]
fn std_resolves_for_every_target() {
    for target in ingot_sema::target::TARGETS {
        let options = pipeline::Options {
            target: target.to_string(),
            ..pipeline::Options::default()
        };
        let analysis = pipeline::analyze_path_with(&std_dir(), &options).expect("std loads");
        assert!(
            analysis.accepted(),
            "{target}: {:?} {:?}",
            analysis.diagnostics,
            analysis.not_implemented
        );
    }
    // Only print an updated digest after all target profiles have passed.
    let package = loader::load(&std_dir()).unwrap();
    assert_eq!(
        package.std_digest().unwrap(),
        loader::VERIFIED_STD,
        "Update VERIFIED_STD in crates/driver/src/loader.rs to the verified digest on the left"
    );
}

#[test]
fn env_has_the_fields_of_section_33_1() {
    let (source, ast) = module("main.ingot");
    let env = structs(&ast)
        .into_iter()
        .find(|s| s.name == "Env")
        .expect("std.Env");
    assert!(env.public && env.generics.is_empty());
    let fields: Vec<(&str, &str, bool)> = env
        .fields
        .iter()
        .map(|f| (f.name.as_str(), source.text_of(f.ty.span()), f.public))
        .collect();
    assert_eq!(
        fields,
        vec![
            ("args", "[][]u8", true),
            ("vars", "&Vars", true),
            ("heap", "Heap", true),
            ("vm", "Vm", true),
            ("fs", "&Fs", true),
            ("net", "&Net", true),
            ("clock", "&Clock", true),
            ("rand", "&Rand", true),
            ("stdin", "&Reader", true),
            ("stdout", "&Writer", true),
            ("stderr", "&Writer", true),
            ("gpu", "?gpu.Device", true),
        ]
    );
}

#[test]
fn capability_types_have_no_public_field() {
    for (file, names) in [
        ("main.ingot", &["Vars"][..]),
        ("mem.ingot", &["Heap", "Vm"]),
        (
            "fs.ingot",
            &["Fs", "File", "ReadAtFile", "Dir", "DirBase", "WriteFile"],
        ),
        ("net.ingot", &["Net", "TcpListener", "TcpStream"]),
        ("time.ingot", &["Clock", "Instant", "Duration"]),
        ("testing.ingot", &["ManualClock"]),
        ("rand.ingot", &["Rand"]),
        (
            "io.ingot",
            &["Reader", "Writer", "LineReader", "BufferedWriter", "FileId"],
        ),
        ("gpu.ingot", &["Device"]),
    ] {
        let (_, ast) = module(file);
        let found = structs(&ast);
        for name in names {
            let s = found
                .iter()
                .find(|s| s.name == *name)
                .unwrap_or_else(|| panic!("{file} declares {name}"));
            assert!(s.public, "{name} is public");
            assert!(
                s.fields.iter().all(|f| !f.public),
                "{name} must not have a public field"
            );
        }
    }
}

#[test]
fn std_declares_the_types_the_conformance_tests_import() {
    let (_, task) = module("task.ingot");
    let task = structs(&task);
    assert!(
        task.iter()
            .any(|s| s.name == "Scope" && s.generics.is_empty())
    );
    let t = task.iter().find(|s| s.name == "Task").expect("Task");
    assert_eq!(t.generics.len(), 1);

    let (_, sync) = module("sync.ingot");
    let sync = structs(&sync);
    // Section 13.6: the contents of a type with interior mutability are `Owned`.
    // `Atomic` is built on `Cell`, and its own bound is `AtomicValue` (section 15).
    for (name, bound) in [("Atomic", "AtomicValue"), ("Mutex", "Owned")] {
        let s = sync.iter().find(|s| s.name == name).expect(name);
        assert_eq!(s.generics.len(), 1, "{name}[T]");
        assert_eq!(s.generics[0].bounds[0].name(), bound);
    }

    // The executors of section 27.2, `exec.par` among them.
    let (_, exec) = module("exec.ingot");
    for name in ["seq", "simd", "par"] {
        assert!(
            exec.items
                .iter()
                .any(|i| matches!(i, Item::Const(c) if c.name == name && c.public)),
            "exec.{name} is a public const"
        );
    }
}

#[test]
fn capability_constructors_are_package_private() {
    // `sync.ingot` has the first real bodies (`Cell` and `Atomic`, P1b), and `mem.ingot`
    // is a real module since R1b (allocators, arenas, `Box`, the bulk operations), so
    // neither is in this list: their bodies are what the `test` blocks of `std` check.
    // `task.ingot` has real bodies since R2b (`Scope`, `Task.join`), checked the same way.
    // Only std may construct capabilities and wrap or close raw descriptors.
    // Clients open paths through Fs and close the File, WriteFile or Dir. `testing.ingot`
    // lets tests step the manual clock, while only the runtime can construct it.
    for file in [
        "main.ingot",
        "fs.ingot",
        "net.ingot",
        "time.ingot",
        "rand.ingot",
        "io.ingot",
        "gpu.ingot",
        "testing.ingot",
        "exec.ingot",
    ] {
        let (_, ast) = module(file);
        let mut bodies = Vec::new();
        for item in &ast.items {
            if let Item::Fn(f) = item {
                bodies.push((None, f));
            }
            if let Item::Impl(imp) = item {
                let owner = match &imp.target {
                    Ty::Path(p) => Some(p.name()),
                    _ => None,
                };
                for member in &imp.members {
                    if let Item::Fn(f) = member {
                        bodies.push((owner, f));
                    }
                }
            }
        }
        let allowed = |(owner, f): (Option<&str>, &ingot_syntax::ast::FnDecl)| {
            let internal = f.mods.pkg && !f.mods.public;
            if file == "fs.ingot" {
                match (owner, f.name.as_str()) {
                    (Some("Fs"), "init" | "rooted") => internal,
                    (
                        Some("Fs"),
                        "open" | "metadata" | "open_node" | "open_read_at" | "create_new"
                        | "open_write" | "create" | "append",
                    )
                    | (Some("File"), "read" | "reader" | "close")
                    | (
                        Some("ReadAtFile"),
                        "size" | "regular_file" | "read_at" | "read_at_sync" | "close",
                    )
                    | (Some("WriteFile"), "writer" | "truncate_regular" | "close")
                    | (Some("Dir"), "base" | "next" | "metadata" | "open_node" | "close")
                    | (Some("DirBase"), "open_node") => f.mods.public,
                    _ => !f.mods.pkg && !f.mods.public,
                }
            } else if file == "net.ingot" {
                match (owner, f.name.as_str()) {
                    (Some("Net"), "init") => internal,
                    (Some("Net"), "listen" | "connect")
                    | (Some("Ipv4Addr"), "loopback" | "parse")
                    | (Some("TcpListener"), "local_addr" | "try_accept" | "accept" | "close")
                    | (Some("TcpStream"), "try_read" | "try_write" | "read" | "write" | "close") => {
                        f.mods.public
                    }
                    _ => !f.mods.pkg && !f.mods.public,
                }
            } else if file == "io.ingot" {
                // Buffered wrappers borrow an existing stream. Only the
                // runtime can create the underlying reader or writer.
                match (owner, f.name.as_str()) {
                    (Some("Reader" | "Writer"), "init" | "close")
                    | (Some("Reader"), "from_fd")
                    | (Some("Writer"), "diagnostic" | "truncate_regular" | "render_field")
                    | (Some("WriteErr"), "format_status") => internal,
                    (None, "copy")
                    | (Some("Reader"), "read" | "regular_file")
                    | (Some("Writer"), "write_all" | "same_file" | "is_regular_file")
                    | (
                        Some("BufferedWriter"),
                        "init" | "writer" | "flush" | "finish" | "discard",
                    )
                    | (Some("LineReader"), "init" | "next" | "deinit") => f.mods.public,
                    _ => !f.mods.pkg && !f.mods.public,
                }
            } else if file == "time.ingot" {
                match (owner, f.name.as_str()) {
                    (Some("Clock"), "init") => internal,
                    (Some("Clock"), "monotonic" | "after" | "after_ms") => f.mods.public,
                    (Some("Clock"), _) => !f.mods.public && !f.mods.pkg,
                    _ => true,
                }
            } else if file == "testing.ingot" {
                (f.name == "init" && internal)
                    || (owner == Some("ManualClock") && f.name == "step" && f.mods.public)
                    || (f.name == "unit" && !f.mods.pkg && !f.mods.public && f.params.is_empty())
            } else {
                f.name == "init" && internal && f.params.is_empty()
            }
        };
        assert!(
            bodies.into_iter().all(allowed),
            "{file}: unexpected capability method or visibility"
        );
    }
}

#[test]
fn implicit_std_checks_even_unused_bodies_after_source_or_manifest_edits() {
    let app = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/ir/small.ingot");
    let root = loader::std_root().unwrap();
    for (file, addition, expected) in [
        ("ingot.toml", "\n", vec![]),
        (
            "main.ingot",
            "\nfn dead[T]() -> i64 { if false { return 7 / 0; } return 2; }\n",
            vec![],
        ),
        (
            "main.ingot",
            "\nfn broken[T]() -> i64 { return 7 / 0; }\n",
            vec!["E0806"],
        ),
        (
            "main.ingot",
            "\nfn bad() -> i64 { return false; }\n",
            vec!["E0401"],
        ),
    ] {
        let path = root.join(file);
        let mut options = pipeline::Options {
            roots: ingot_cfg::instances::Roots::Build,
            ..Default::default()
        };
        options
            .load
            .overlays
            .insert(&path, std::fs::read_to_string(&path).unwrap() + addition);
        let mut timings = Timings::new(true);
        let analysis = pipeline::analyze_path_timed(&app, &options, &mut timings).unwrap();
        assert_eq!(
            analysis
                .diagnostics
                .iter()
                .map(|d| d.code)
                .collect::<Vec<_>>(),
            expected,
            "{file}: {:?}",
            analysis.diagnostics
        );
        let counts = timings.std_bodies().unwrap();
        assert_eq!(counts.lowered, counts.removal);
        // The type error prevents lowering that one body.
        assert_eq!(
            counts.lowered + usize::from(expected.contains(&"E0401")),
            counts.typed
        );
    }
}
