# Editor support

- `tree-sitter-ingot/`: the Tree-sitter grammar, written from `docs/grammar.md`
  (tools.md §7). Imported with its history from its former standalone repository.
- `zed/`: the Zed extension (highlighting, brackets, outline, indentation, and the
  `ingot-lsp` language server from `crates/lsp`).

## Status

The [language server](../LSP.md#status) handles diagnostics, quick fixes,
navigation, symbols and completion. Zed builds its grammar from the local
repository and revision pinned in [extension.toml](zed/extension.toml).

The grammar needs coverage for two cases.

- Accept the trailing comma that `ingot fmt` adds to multiline builtin calls
  (eight files, including [std.mem](../std/mem.ingot)).
- Parse `spawn(scope)` as a call to an ordinary function in the
  [contextual keyword test](../conformance/syntax/scope_spawn_names.ingot).

When [the language grammar](../docs/grammar.md) changes, update the
[Tree-sitter grammar](tree-sitter-ingot/grammar.js), its tests and the generated
parser. Then point Zed's pinned revision at the grammar commit.
