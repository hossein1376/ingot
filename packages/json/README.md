# JSON for Ingot

The [library](main.ingot) parses byte slices into owned values and serializes
borrowed trees. It depends only on the Ingot standard library. The separate
[formatter](../../examples/jsonfmt/main.ingot) handles process arguments,
standard streams and exit codes.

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

From the repository root, run the [seven suites](tests.ingot) under
both native compilation pipelines.

```sh
target/release/ingot test packages/json
target/release/ingot test --opt packages/json
```
