# `isort`

The [library](main.ingot) collects byte lines from one or more streams
and sorts them together in memory. A line ends at LF or at the end of
its input. Empty input contributes no rows, a lone LF contributes one
empty row, and a trailing LF adds no extra row. CR, zero bytes and
invalid UTF-8 are data. Every output row ends in LF.

## Using the library

From a package under `examples/`, add a path dependency.

```toml
[deps]
isort = { path = "../../packages/isort" }
```

```ingot
import isort.Lines;
import std.Env;
import std.mem.Heap;

pub fn main(env: &Env) -> u8 {
    var lines = Lines[Heap].init(env.heap);
    defer { lines.deinit(); }
    lines.read(env.stdin) catch _ => { return 6; };
    // Ascending order, one copy of each distinct line.
    lines.write_sorted(env.stdout, false, true) catch _ => { return 5; };
    return 0;
}
```

- `read(input)` appends one stream through EOF. It copies each line
  before advancing the [line reader](../../docs/std/plan.md#buffered-line-reading).
  Close a file as soon as `read` returns. A missing final LF never joins
  its last line to the next file's first line.
- `len()` counts all stored lines, including duplicates. If `read` fails
  with `LineErr.read` or `LineErr.alloc`, the collection still owns every
  successfully appended line. The reader may have read ahead. Retrying
  from the current position can lose data.
- `write_sorted(output, reverse, unique)` sorts by [unsigned byte order](../../docs/std/str.md#decisions).
  A shorter prefix comes first. Reverse walks the order backwards.
  Unique emits one row from each run of byte-identical lines. Neither
  flag removes any rows, so the caller can write the same collection
  again. A `WriteErr` can leave a prefix in the output. The caller
  finishes any buffered writer.
- `deinit()` releases each owned string and the list storage, including
  after a partial read or write. Readers and writers belong to the caller.

For `n` rows with `b` bytes of content, the heap holds O(b + n) data.
[Sorting](../../docs/std/plan.md#sorting) takes O(n log n) comparisons
and constant extra space. A comparison can scan the entire common prefix.
The collection keeps duplicates in memory even when writing unique rows.

```sh
target/release/ingot test packages/isort
target/release/ingot test --opt packages/isort
```
