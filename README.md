<h1 align="center">
  <img src="assets/logo.jpg" alt="Ingot" width="520">
</h1>

<p align="center">
  <strong>A safe systems language for AI agents to write, tuned for two specific machines.</strong>
</p>

Ingot is designed for an Apple M4 Pro and an AMD Ryzen 7 7800X3D, and nothing else. It
has no garbage collector, no hidden allocation and no implicit behavior. Safe code has
no undefined behavior: memory errors and data races are compile errors, and bugs such as
an out-of-range index or an integer overflow are deterministic traps. Parallelism is
part of the language.

The example below shows the language design. It still needs `std.simd`, file
reading and `chunks`. For runnable examples, see
[the word counter](conformance/programs/arena_list.ingot) and
[the JSON formatter](conformance/programs/json_int_array.ingot).

```ingot
import std.Env;
import std.fs;
import std.mem.Arena;
import std.mem.AllocErr;
import std.simd;
import std.sync.Atomic;

enum AppErr { io: from fs.IoErr, alloc: from AllocErr, usage }

/// Counts newline bytes with native-width vectors: 16 lanes on the M4, 64 on the 7800X3D.
fn count_lines(data: []u8) -> i64 {
    let n = @lanes(simd.U8);
    let nl = @splat(simd.U8, '\n');
    var total: i64 = 0;
    var i: i64 = 0;
    while i + n <= data.len {
        total += @count(@load(simd.U8, data, i) == nl);    // bounds check removed by the loop condition
        i += n;
    }
    return total + @count(@load_tail(simd.U8, data, i) == nl);
}

pub fn main(env: &Env) -> void ! AppErr {
    if env.args.len != 2 { fail .usage; }

    let arena = try Arena.init(env.vm, 1 << 30);
    defer { arena.deinit(); }                              // forgetting this line is a compile error

    let data: []u8 = try fs.read_all(env.fs, env.args[1], &arena);

    let total = Atomic[i64].init(0);
    par for chunk in data.chunks(1 << 20) {                // all cores; `data` is shared read-only
        _ = total.add(count_lines(chunk), .relaxed);
    }
    @format(env.stdout, "{}\n", total.load(.relaxed)) catch _ => {};
}
```

## Design goals

| For the agent writing it | For the machine running it |
|---|---|
| A signature is a complete contract: errors, what the result borrows from, what is consumed | Three targets over two CPUs, every CPU feature assumed, no run-time detection |
| Every check is local to one function body | No GC, no hidden calls, no dynamic dispatch unless written `dyn` |
| Syntax close to Rust, Zig, Go and Swift, new only where it removes a class of mistake | Arenas as the primary memory strategy, allocators with static dispatch |
| JSON diagnostics with fix edits, and no warnings | Vector types up to 512 bits on both CPUs, with comparisons giving lane masks |
| `ingot cost` lists every check, allocation and indirect call that survived | Structured tasks and `par for` on a work-stealing runtime that is linked only when used |
| The same semantics in every build mode | One kernel form that runs as SIMD, across cores, or on the GPU (Metal, Vulkan) |

## Targets

| Target | Machine | Bootstrap compiler |
|---|---|---|
| `aarch64-macos-m4` | Apple M4 Pro, macOS | Check, build, run and test |
| `x86_64-linux-znver4` | AMD Ryzen 7 7800X3D, Linux | Check only |
| `x86_64-windows-znver4` | AMD Ryzen 7 7800X3D, Windows | Check only |

## Status

**The bootstrap compiler has reached R2.** The [roadmap](ROADMAP.md) records the
working baseline before the redesign. The Rust compiler checks types, generics,
interfaces, constants and ownership. Its LLVM 22 back end supports closures, `&dyn`,
error returns, atomics and scoped tasks on the M4.

The runtime uses **one thread**. A join or scope exit runs pending tasks on the
current stack. `par for` runs chunks in order. Parking, channels, `select` at run
time and parallel workers remain open. The standard library includes allocators,
`List`, `Str`, `Cell`, `Atomic`, `Mutex`, `Guard`, `Scope` and `Task`.

The compiler supports workspaces, path and pinned Git dependencies, formatting,
diagnostics with fixes, cost and API reports, queries and an LSP adapter. See
[COMPILER.md](COMPILER.md#steps) for the milestones and [LSP.md](LSP.md) for
editor coverage.

The M4 runtime supports synchronous standard input, output and error.
`env.stdin.read(&mut buf[..])` returns `i64 ! std.io.ReadErr`. The
[reader](docs/std/plan.md#standard-input) can fill part of the buffer.
With a nonempty buffer, zero means end of input.
`env.stdout.write_all(bytes)` and `@format(env.stdout, "{}\n", n)` both
return `void ! std.io.WriteErr`. Native `@format` and `@debug` support
literal text, escaped braces, byte slices and decimal integers with
plain `{}` placeholders. See [writer semantics](docs/std/plan.md#standard-output-and-formatting).

On the M4, **770 of 774 [conformance cases](conformance/README.md) pass**.
The four remaining cases cover SIMD code generation and kernel dispatch.

## Trying it

```sh
cargo build --release --bin ingot
```

```sh
target/release/ingot check --all-targets conformance/programs/arena_list.ingot
```

```sh
target/release/ingot cost conformance/cost/call_borrow_keeps_second_check.ingot
```

```sh
target/release/ingot build conformance/types/aggregate_arguments.ingot -o target/aggregate_arguments
```

Run a [growing list](conformance/borrows/reservation_loop_growth.ingot) that
reads two elements while preparing each push and checks the result at runtime.

```sh
target/release/ingot build conformance/borrows/reservation_loop_growth.ingot -o target/fibonacci
target/fibonacci
```

The [JSON formatter](conformance/programs/json_int_array.ingot) takes one
JSON value and writes compact JSON followed by a newline. Pass `-` to
read standard input through EOF, or pass the JSON itself as one argument.
With no arguments, the formatter silently runs its self-tests.

```sh
target/release/ingot build conformance/programs/json_int_array.ingot -o target/jsonfmt
printf '%s\n' '{ "value": [1.2500, true] }' | target/jsonfmt -
# {"value":[1.25,true]}
target/jsonfmt '{ "value": 1.2500, "enabled": true }'
# {"value":1.25,"enabled":true}
target/jsonfmt '["hello", ["雪", "\uD83D\uDE03"], 42]'
# ["hello",["雪","😃"],42]
target/jsonfmt '{"value":1e}'
# jsonfmt: syntax error at byte 11
```

For a file, use `target/jsonfmt - < input.json`. The formatter buffers the
whole document in memory. Empty input and a second value are syntax errors.
Objects and arrays share a nesting limit of 64 levels, counting the outer
container. Diagnostics on standard error use zero-based byte offsets.
The formatter finishes reading, parsing and serializing before writing
to standard output. A write failure may leave a partial line.

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 1 | Syntax error or excessive nesting |
| 2 | Numeric overflow |
| 3 | Allocation failure |
| 4 | Extra arguments |
| 5 | Standard output failure |
| 6 | Standard input failure |

In Ingot, `parse_value(src, allocator)` returns an owned `Value` tree.
The scalar variants are `.null`, `.boolean(bool)`, `.int(i64)`,
`.float(JsonFloat)` and `.string(JsonString)`. An `.array` holds a list
of children. An `.object` holds a list of `Member` values in input order,
including duplicate keys. Each member owns a `JsonString` key and a
`Value`. Use `member.key.bytes()` to borrow the decoded UTF-8 bytes.
You can reuse the input immediately and release the entire tree with
`tree.deinit()`.

Plain integers must fit `i64`. A fraction or exponent selects `f64`, so
`1` is an integer and both `1.0` and `1e0` are floats. Conversion rounds
to nearest with ties to even. Tiny magnitudes can round to signed zero.
Use `value.as_f64()` to read a `JsonFloat`. To build one, use
`JsonFloat.from_f64(x)`, which returns `.none` for NaN and infinities.

`parse_nested` requires an array at the root and allows any supported
value inside it. The flat `parse` function accepts only arrays of integers.
All three report zero-based byte offsets for syntax and range errors.

`stringify(&tree, allocator)` borrows the tree and returns an owned
`Str` containing compact JSON. The output allocator can differ from the
tree's allocator. The following example releases the tree before reading
the output. The enclosing function can propagate `ParseErr`.

```ingot
let tree = try parse_value("{ \"data\": [-0, -0.0, 1e0, 2.50, \"\\u96ea\"] }", heap);
errdefer { tree.deinit(); }
let text = try stringify(&tree, heap);
tree.deinit();
@assert(text.eq("{\"data\":[0,-0.0,1.0,2.5,\"雪\"]}"));
text.deinit();
```

```sh
target/release/ingot test std
```

```sh
target/release/ingot fmt --check std
```

```sh
target/release/ingot conformance
```

`check` prints diagnostics (add `--json` for the machine form), `cost` lists the
checks that survived check removal, `build` writes an executable, `test` builds and
runs the `test` blocks, `fmt` puts source in the canonical layout, and `conformance`
runs the whole suite. Native builds and tests need Homebrew's `llvm@22`
(`brew install llvm@22`). The five known failures make `conformance` exit 1.
Run `scripts/verify.sh` to check formatting, Clippy, the workspace tests, the
exact set of passing cases and deterministic diagnostics.

For editors, `cargo build --release --bin ingot-lsp` builds the language server, and
[editors/](editors/README.md) has the Tree-sitter grammar and a Zed extension.

## Repository layout

| Path | What it holds |
|---|---|
| [docs/](docs/README.md) | The specification: the definition of the language |
| [docs/impl/](docs/impl/README.md) | How to implement it: glossary, error and trap catalog, compiler pipeline, ownership checker, tools |
| [docs/std/](docs/std/) | Standard library design drafts, under review |
| [conformance/](conformance/README.md) | The programs every implementation must agree on |
| `crates/` | The compiler: `syntax`, `sema`, `cfg` (CFG, ownership, check removal), `codegen` (LLVM IR), `diag`, `driver` (the `ingot` command) and `lsp` |
| [std/](std/) | Runtime, memory, containers, synchronization, tasks and declarations for the remaining [library modules](docs/std/plan.md) |
| [editors/](editors/README.md) | Tree-sitter grammar and Zed extension |
| [COMPILER.md](COMPILER.md) | How this compiler is built, its rules and its step plan |
| [LSP.md](LSP.md) | The language server and its current limitations |
| [ROADMAP.md](ROADMAP.md) | The longer-term plan; [docs/later.md](docs/later.md) has what waits until after v1 |

## Reading the specification

To write Ingot, read [docs/primer.md](docs/primer.md): a few hundred lines that cover
what differs from the languages a model already knows.

Start with [docs/README.md](docs/README.md). It maps the goals to the design, gives the
whole design on one page and records the decisions that shaped it.

To implement the language, read [docs/impl/](docs/impl/README.md) next: the glossary,
the catalog of every error code and trap, the compiler pipeline, and the ownership
checker written out as algorithms.

## History

An earlier prototype compiler for a smaller language of the same name was removed from
the tree when the specification in `docs/` became the definition of Ingot. It is in git
history at commit `ab090de`. A first MVP of the current compiler is tagged
`mvp-reference`; its lexer, parser, diagnostics and fix engine were kept, and the rest
was rebuilt from the specification.

## License

Licensed under either of

* Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <https://www.apache.org/licenses/LICENSE-2.0>)
* MIT license ([LICENSE-MIT](LICENSE-MIT) or <https://opensource.org/licenses/MIT>)

at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for
inclusion in the work by you, as defined in the Apache-2.0 license, shall be dual
licensed as above, without any additional terms or conditions.
