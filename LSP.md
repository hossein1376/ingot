# The language server

The [language server](crates/lsp/) adapts the [tool protocol](docs/impl/tools.md)
to LSP over standard input and output. Build it from the repository root
with `cargo build --release --locked --bin ingot-lsp`. The
[compiler working rules](COMPILER.md#working-rules) apply here too.

## Status

Opening or editing an Ingot file runs the compiler's checks
with unsaved text, including ownership diagnostics. The adapter supports quick
fixes, go to definition, hover, document and workspace symbols, completion,
find references, document highlights, rename and document formatting.
See [editor support](editors/README.md) for the separate Tree-sitter grammar
and Zed extension.

In a bound such as `T.Item: Send`, selecting `T` goes to the parameter
that declares it. Selecting `Item` goes to the declaring interface, even
when inherited. References and rename distinguish the two names and link
the member to its implementing aliases. Built-in interfaces such as
`Iter` have no source file to open.

Reference search covers the containing workspace. Rename edits only the
declaring package and requires it to check successfully. Module names and
import aliases have no rename support yet. Borrow queries and inlay hints
remain open. `query def` returns at most one result and lacks `--name`.

## Architecture

```
editor ──LSP (JSON-RPC, stdio)──▶ ingot-lsp ──serve lines, in-process──▶ serve::Server ──▶ pipeline
```

* **`ingot serve`** (driver, `serve.rs`): the request loop of tools.md §6. The engine is
  `Server::handle(&mut self, request_line: &str) -> Vec<String>`; `ingot serve` is a
  stdin loop around it. It holds overlays and shares the CLI implementations of
  `check` and `query`. The [server tests](crates/driver/tests/serve.rs) compare
  their responses with the one-shot commands.
* **`ingot-lsp`** (crate `crates/lsp`, binary `ingot-lsp`): translates LSP to serve
  requests and serve lines back to LSP. It links the driver and calls `Server` in
  process, but sees only JSON lines, so the boundary is the serve protocol as tools.md
  §7 requires.
* **JSON** (`ingot-diag`, `json.rs`): a small value type, parser and writer. Serve needs
  a reader for its requests anyway; the LSP adapter reuses it. No dependencies.

## Steps

| Step | Content | Done when |
|---|---|---|
| L1 | JSON, loader overlays including `std`, error responses and `ingot serve` with `check`, `overlay`, `cancel` and `shutdown` | The server and the CLI agree on `check` across the conformance suite |
| L2 | `ingot-lsp` framing, lifecycle, document sync, `publishDiagnostics`, code actions, position encodings and editor wiring | LSP transcript tests exercise the binary and diagnostics appear in the editor |
| L3 | `ingot query def`, `query type`, `query symbols` (one-shot and serve); signatures and `///` doc comments cut from the source; LSP definition, hover, document and workspace symbols | query tests over fixture packages; hover and jump work in the editor |
| L4 | `ingot query complete` (one-shot and serve), working on incomplete code; LSP completion | completion tests for each context of tools.md §5, including `t.` with nothing after the dot; completion works in the editor |
| L5 | References, highlights, rename and document formatting | [LSP transcripts](crates/lsp/tests/queries.rs) cover unsaved buffers, unopened files, workspace members and UTF-8 and UTF-16 positions |
| L6 | Incremental text sync and [incremental checking](docs/impl/pipeline.md#incremental-editor-checks) | [Edit transcripts](crates/lsp/tests/diagnostics.rs) exercise ranged changes. [Driver tests](crates/driver/src/pipeline/incremental/tests.rs) verify reuse and compare results with fresh checks |

## Decisions inside the steps

**Settled with the user (2026-11-14).** No dependencies, as for the compiler. Zed is
the only editor wired up. Its extension is `editors/zed/` and the grammar
`editors/tree-sitter-ingot/`, both in this repository (moved in from untracked folders
on 2026-11-14). Sections 1 and 6 of [tools.md](docs/impl/tools.md) cover error
lines, `exit` in serve summaries, request paths, cancellation and end of input.

**Which package is checked.** The package of the file: the nearest `ingot.toml` at or
above it, else the file alone (tools.md §1). Editing `std/*.ingot` checks `std` itself.
Diagnostics are published for every file of that package, and an empty list is sent
for a file that had diagnostics and no longer does.

**Document sync.** The server advertises incremental sync (`change: 2`) and
also accepts whole-document replacements. It applies each `didChange` in order.
Every range refers to the text produced by the preceding change. If any range
is invalid or splits a character, the entire notification is ignored.

**Change handling.** The main loop drains the messages queued by the reader
thread and sends one final overlay per touched file. Closing a document clears
its overlay and restores the disk version. The server checks each open package
once per batch of edits so changes to dependencies and `std` reach their users.
Packages with unchanged inputs reuse their last analysis.

**Positions.** The adapter offers `utf-8` in `positionEncodings` (LSP 3.17); otherwise
it converts each position between UTF-16 units and byte columns of that line.

**Severity.** Every diagnostic is an error unless the catalog says otherwise.
The adapter logs `not_implemented` reasons through `window/logMessage`.
A compiler failure (exit status 2 or a panic caught with `catch_unwind`) is shown
once with `window/showMessage` and the server keeps running.

**Code actions.** The fixes of the last published diagnostics whose span meets the
requested range, each as a `quickfix` with a `WorkspaceEdit`.

**Queries.** After the batch's checks, editor queries share the checked
package and overlays. Completion retries on incomplete syntax and rename
previews use separate analyses for speculative text.

**Go to definition** returns one `Location` per `definition` line, at its `span` (the
name). No line gives `null`.

**Hover** asks `query def` and `query type` at the position. The content is Markdown: the
`signature` in an `ingot` code block (for a parameter or local: `name: type` from the
type answer), then the `doc`, then `type: T` when the position is an expression whose
type is not already the signature's subject. Its range is the `type_at` span, else the
token's. Nothing found gives `null`.

**Document symbols** come from `query symbols` on the document's file, as a flat list of
`SymbolInformation` with `containerName` = the path without its last segment. (Zed's
outline panel uses the grammar's `outline.scm`; LSP symbols serve the symbol search.)

**Completion (L4)** comes from `query complete` at the cursor, answered after the
batch's changes like the other queries. `completionProvider` has `triggerCharacters:
[".", "@"]`. Each line becomes a `CompletionItem`: `label` = `name`, `detail` = `signature`
(or `of` for a local), `documentation` = `doc` as Markdown, `kind` by `item`: `fn` 3
(2 after a `.` on a value), `field` 5, `variant` 20, `struct` 22, `enum` 13, `interface`
8, `type` 25, `generic` 25, `const` 21, `static` 6, `local` and `param` 6, `module` 9,
`builtin` 7, `builtin_fn` 3, `keyword` 14. The list is complete (`isIncomplete: false`);
the client filters further as the user types.

**Workspace symbols** run `query symbols --match TEXT` on each package that has an open
document, in package order, and concatenate the results.

**References and highlights (L5).** Both use `query refs` with the latest overlays.
References respect `includeDeclaration`. Highlights stay in the current document.
Definitions, assignments and exclusive borrows are writes, imports and type
uses are text, and other occurrences are reads.

**Rename.** `prepareRename` checks that the selection names an editable binding.
`rename` returns one `WorkspaceEdit` grouped by document URI. The compiler
checks the proposed changes together, including edits to unopened files.
The client owns the decision to apply them.

**Formatting.** `textDocument/formatting` uses the same verified formatter as
`ingot fmt --stdin`. It returns a single whole-document edit for changed text
and no edits for already formatted text or a lexical or syntax error.
