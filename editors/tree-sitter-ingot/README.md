# tree-sitter-ingot

Tree-sitter grammar for the [Ingot](https://github.com/hossein1376/ingot) language.
The grammar follows [the language grammar](../../docs/grammar.md) for syntax
highlighting and accepts a superset in ambiguous cases. Use the compiler for
diagnostics. See [editor status](../README.md#status-before-the-redesign) for
the known parsing gaps.

## Layout

- `grammar.js` — grammar source
- `src/parser.c` — generated parser (committed; Zed compiles this directly)
- `queries/` — editor queries: `highlights.scm`, `brackets.scm`, `outline.scm`, `indents.scm`
- `package.json`, `tree-sitter.json` — tree-sitter CLI metadata

## Regenerating the parser

Run these commands in `editors/tree-sitter-ingot/`.

```sh
npm ci
npx tree-sitter generate
npx tree-sitter test
find ../../conformance ../../std -name '*.ingot' ! -exec grep -qE '//~ E0[12][0-9][0-9]' {} \; -print0 \
  | xargs -0 npx tree-sitter parse --quiet --stat
```

The last check skips cases that deliberately contain lexical or syntax errors.
It currently reports nine failures outside the grammar's own test corpus.

## Zed

See [the Zed extension](../zed/README.md) for installation and grammar updates.
