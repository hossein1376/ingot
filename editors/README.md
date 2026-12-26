# Editor support

- `tree-sitter-ingot/`: the Tree-sitter grammar, written from `docs/grammar.md`
  (tools.md §7). Imported with its history from its former standalone repository.
- `zed/`: the Zed extension (highlighting, brackets, outline, indentation, and the
  `ingot-lsp` language server from `crates/lsp`).

## Status

The [language server](../LSP.md#status) handles diagnostics, quick fixes,
navigation, references, highlights, symbols, completion, rename and formatting.
Zed builds its grammar from the local
repository and revision pinned in [extension.toml](zed/extension.toml).

The [grammar tests](tree-sitter-ingot/README.md#regenerating-the-parser)
check contextual keywords, multiline builtin calls, associated type bounds
and syntax highlighting.

When [the language grammar](../docs/grammar.md) changes, update the
[Tree-sitter grammar](tree-sitter-ingot/grammar.js), its tests and the generated
parser. Then point Zed's pinned revision at the grammar commit.
