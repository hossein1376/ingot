# JSON for Ingot

The [library](main.ingot) parses byte slices into owned values and serializes
borrowed trees. It depends only on the Ingot standard library. The separate
[formatter](../../examples/jsonfmt/main.ingot) handles process arguments,
standard streams and exit codes. The [cross-language comparison](../../benchmarks/README.md#json-parsing-and-decimal-fields)
measures parsing and traversing a tree alongside simdjson, serde_json and Go's
`encoding/json`.

## Command-line use

From the repository root, build `jsonfmt` to read one JSON value and
write compact JSON followed by a newline. It reads standard input through
EOF by default or with `-`. You can also pass the JSON as one argument.

```sh
target/release/ingot build examples/jsonfmt -o target/jsonfmt
printf '%s\n' '{ "value": [1.2500, true] }' | target/jsonfmt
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

See the [client with separate allocators](../../conformance/programs/json_client/main.ingot)
for an example of embedding the library.

## Using the package

Add a path dependency to the caller's `ingot.toml`. Paths are relative to
that manifest. For an application in `examples/client/` the manifest is

```toml
name = "client"

[deps]
json = { path = "../../packages/json" }
```

In `examples/client/main.ingot`, import the package and supply an allocator.
This example releases the tree on either outcome of `stringify`.

```ingot
import json;
import std.Env;

pub fn main(env: &Env) -> void ! json.ParseErr {
    let src = "{ \"data\": [-0, -0.0, 1e0, 2.50, \"\\u96ea\"] }";
    let tree = try json.parse_value(src, env.heap);
    errdefer { tree.deinit(); }
    let text = try json.stringify(&tree, env.heap);
    tree.deinit();
    @assert(text.eq("{\"data\":[0,-0.0,1.0,2.5,\"雪\"]}"));
    text.deinit();
}
```

## Ownership and failure

| Call | Accepted input | Owned result |
|---|---|---|
| `json.parse_value(src, a)` | One JSON value | `Value[A]` |
| `json.parse_nested(src, a)` | One array of JSON values | `Value[A]` |
| `json.parse(src, a)` | One flat array of signed integers | `List[i64, A]` |
| `json.stringify(&tree, b)` | A borrowed JSON tree | `Str[B]` |

Parsing retains the allocator and copies decoded strings. You can reuse
the input immediately. Each parser consumes a complete document, allows
surrounding JSON whitespace and reports `ParseErr.syntax(i)` or
`ParseErr.range(i)` at a zero-based byte offset. At unexpected EOF the
offset is the input length. Allocation errors use `ParseErr.alloc(e)`.
On failure the parser releases any partial tree.

The serializer returns compact JSON without a trailing newline. Its
allocator can differ from the tree's. An `AllocErr` releases the partial
output and leaves the tree available to retry. Release each successful
result once with `.deinit()`. The [conformance client](../../conformance/programs/json_client/main.ingot)
demonstrates moving out a subtree, retrying serialization and reusing
the tree's storage before reading the output.

## Values

- Scalars are `.null`, `.boolean(bool)`, `.int(i64)`, `.float(JsonFloat)`
  and `.string(JsonString[A])`.
- An `.array` owns a list of children. An `.object` owns a list of
  `Member[A]` values, each with a key and value. The list preserves order
  and duplicate keys. Parsed arrays and objects share a limit of
  `json.max_depth` (64) levels, including the outer container.
- `JsonString[A].from_bytes(a, bytes)` validates and copies UTF-8.
  `member.key.bytes()` borrows decoded bytes, including any embedded zeros.
- A plain integer must fit `i64`. A fraction or exponent selects finite
  binary64. Conversion rounds to nearest with ties to even and preserves
  signed zero. `JsonFloat.from_f64(x)` returns `.none` for NaN and infinities.
  Read a checked value with `.as_f64()`.

## Tests

From the repository root, run the [package tests](tests.ingot) under
both native compilation pipelines.

```sh
target/release/ingot test packages/json
target/release/ingot test --opt packages/json
```
