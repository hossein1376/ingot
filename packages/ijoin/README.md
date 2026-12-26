# Joining byte records in Ingot

[`ijoin`](main.ingot) builds an in-memory index of one stream and matches
a second stream against it. Only the lookup side has to fit in memory.
Input records are processed in order, with no sorting.

## Records and matching

Each LF-delimited record must contain a tab. The first tab separates the
key from the value. Both fields can be empty. Further tabs belong to the
value. A blank line is malformed. A nonempty last record needs no LF.
Matching uses exact bytes, including case, CR, NUL and non-UTF-8 bytes.
There is no header, quoting, trimming or escaping.

For each input record, emit one row per lookup match in lookup order.
If the key occurs `m` times in the input and `n` times in the lookup,
that key yields `m × n` rows. Each row is the key, the input value and
the lookup value separated by tabs and terminated by LF. Left mode
also emits unmatched input rows with an empty last field. The format
does not distinguish that case from a matched empty value. Embedded
tabs pass through, so output values containing tabs cannot always be
separated again.

## Using the library

```ingot
import ijoin.Index;
import ijoin.JoinErr;
import std.io.Reader;
import std.io.Writer;
import std.mem.Heap;

fn match_rows(lookup: &Reader, input: &Reader, output: &Writer, heap: Heap) -> void ! JoinErr {
    let index = try Index[Heap].build(lookup, heap);
    defer { index.deinit(); }
    try index.join(input, output, false);
}
```

The caller owns the streams and handles closing and flushing. `build`
reads the lookup through EOF, copying each distinct key and every value.
It retains the allocator. You can close the lookup file immediately
after building. A failed build releases the partial index and leaves
the output untouched. The compiler [rejects resetting a borrowed
allocator](../../conformance/packages/reject_ijoin_borrow/main.ingot)
before `index.deinit()`.

`join` borrows the index. Pass `true` for a left join. You can use the
index again with another reader, including after a failed join. A
streaming failure can leave an output prefix. Both operations can read
ahead, so the underlying reader need not be positioned at the error.
Before reading, `join` checks whether input and output identify the
same regular file. This prevents a join from reading its own appended
output, including through a hard link or buffered writer.

| `JoinErr` | Meaning |
|---|---|
| `.malformed((side, line))` | A record lacks a tab. Lines start at one on each side. |
| `.read(side)` | The lookup or input reader failed. |
| `.same_file` | The streaming input and output refer to the same regular file. |
| `.overflow(side)` | Another record would exceed the `u64` line counter. |
| `.alloc(reason)` | Allocating the index, an owned field or line scratch failed. |
| `.write(reason)` | The writer rejected output. A buffered writer can also fail later on flush. |

## Storage

Each [`std.map`](../../docs/std/map.md) key owns a list of lookup
values. Borrowed byte queries need no temporary owned key. The index
occupies space proportional to the distinct key bytes, all lookup
values, and the number of rows and keys. Each pass also needs a
[line reader](../../docs/std/plan.md#buffered-line-reading) and scratch
space for long lines. Output goes straight to the supplied writer.
The index never stores the input stream or the expanded result.
The deterministic unseeded hash is intended for trusted input.

## Verification

The [tests](tests.ingot) compare exact binary output and reuse an index
after failures. A tracking allocator forces every resize to move and
then fails each allocation in turn for workloads that grow the map,
duplicate buckets and spill buffers. After a failed build there must
be no live blocks. After a failed join only the index should remain.

```sh
target/release/ingot check --all-targets packages/ijoin
target/release/ingot test packages/ijoin
target/release/ingot test --opt packages/ijoin
```
