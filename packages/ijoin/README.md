# Joining byte records in Ingot

[`ijoin`](main.ingot) builds an in-memory index of one stream and matches
a second stream against it. Only the lookup side has to fit in memory.
Input records are processed in order, with no sorting.

## Command-line use

Build the [standalone client](../../examples/ijoin/main.ingot) from
the repository root. For example, match orders against a list of
users with two names for the same ID.

```sh
target/release/ingot build examples/ijoin -o target/ijoin
printf '42\tAlice\n17\tBob\n42\tAli\n' > target/users.tsv
printf '17\tKeyboard\n42\tMonitor\n8\tMouse\n' > target/orders.tsv
target/ijoin --left target/users.tsv target/orders.tsv
# 17	Keyboard	Bob
# 42	Monitor	Alice
# 42	Monitor	Ali
# 8	Mouse
```

The syntax is `ijoin [--left] [--] LOOKUP [INPUT|-]`. The final row
above has a tab after `Mouse`. Without `--left` that row is omitted.
Omitting `INPUT` selects stdin. Either operand can be `-` for stdin,
but only once. For example, `ijoin - orders.tsv < users.tsv` reads
the lookup from stdin. Options stop at the first operand. Use `--`
before a lookup path starting with a dash.

| Status | Meaning |
|---:|---|
| 0 | Success, including zero matches |
| 2 | Missing tab or line number overflow |
| 3 | Allocation failed |
| 4 | Invalid arguments |
| 5 | Stdout failure or input and stdout refer to the same regular file |
| 6 | File open, read or close failure |

The CLI checks arguments and finishes the entire lookup, including
closing a named file, before opening the second stream. Failures in
that first stage produce no stdout. During the join a 64 KiB buffer
collects output. After an input error the CLI flushes completed rows.
A write error can leave part of a row. The first error determines the
exit status, including when flushing or closing also fails. Diagnostics
go to stderr. For example, `ijoin: input orders.tsv: missing tab at line 2`
identifies the stream, path and one-based record number.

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
target/release/ingot test examples/ijoin
target/release/ingot test --opt examples/ijoin
```

## Benchmark

Run the [benchmark](../../scripts/bench_ijoin.py) from the repository
root with Python 3.9 or later on macOS.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_ijoin.py --rows 65536 --rounds 7
```

Measured on an Apple M4 Pro running macOS 27.3.1. Each median includes
process startup, building the lookup from a named file, joining from
redirected stdin, writing stdout and cleanup. Files are cached and
output is not synced to disk. Throughput counts lookup plus input bytes.
The script checks status, stderr and exact output against an independent
Python byte join outside each timer. Peak RSS comes from a warm-up.
A separate instrumented build counts nonzero heap allocation requests
and slots inspected, including vacancies and rebuilds.

| Workload | Median ms | MiB/s | Peak KiB | Allocations | Slots inspected |
|---|---:|---:|---:|---:|---:|
| Unique, 95% hits | 8.80 | 236.3 | 3,712 | 24,604 | 140,336 |
| Unique, 5% hits | 5.53 | 376.0 | 3,760 | 24,604 | 199,284 |
| Same 5% with `--left` | 6.86 | 303.0 | 3,744 | 24,604 | 199,284 |
| Four values per key | 13.43 | 200.1 | 4,144 | 49,180 | 176,806 |
| 1,040-byte keys | 45.06 | 364.8 | 14,624 | 24,604 | 52,217 |
| 131,072 distinct lookup keys | 33.14 | 154.6 | 32,864 | 393,252 | 733,889 |
| 90% of queries for one key | 5.91 | 351.6 | 3,744 | 24,604 | 110,858 |
| 128 keys, ordinary distribution | 4.76 | 394.5 | 1,616 | 398 | 86,672 |
| 128 keys, one starting slot | 7.54 | 249.0 | 1,600 | 398 | 4,147,260 |

The default shape here has 8,192 lookup keys of 16 bytes, 65,536 input
records and about 95% hits. The long-key workload uses 8,192 input
records. Every input contains binary fields and lacks the final LF.

The last two runs use equal key lengths, match rates and output sizes.
Forcing every stored key to start at slot 255 of 256 increased slot
inspections by about 48× and elapsed time by 58%. The large index made
roughly three allocations per distinct key, corresponding to the key,
the first value and the list holding it. A useful next experiment is to
store the first value inline and allocate a list only on the second
lookup row for that key.
