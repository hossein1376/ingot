# Counting byte strings in Ingot

[`count_lines`](main.ingot) counts LF-delimited byte strings from a reader.
Use `Table[A]` directly for other record boundaries. Both accept empty keys,
embedded zeros and arbitrary non-UTF-8 bytes.

## Command-line use

Build the [standalone client](../../examples/linefreq/main.ingot) from the
repository root. Its package is named `linefreq_cli` so it can import the
`linefreq` library. The output flag names the executable `linefreq`.

```sh
target/release/ingot build examples/linefreq -o target/linefreq
printf 'dog\ncat\ndog' | target/linefreq
# 2	dog
# 1	cat
```

Both `linefreq` and `linefreq -` read standard input. To read a file, use
`target/linefreq - < input.txt`. Arguments are checked before reading.

After EOF the program writes one row per distinct line in first-seen order.
Each row is the decimal count, a single tab, the original key bytes and LF.
Split on the first tab when reading the output. Tabs inside a key, CR,
NUL and non-UTF-8 bytes pass through unchanged. Empty input writes nothing.

The CLI shares one [`BufferedWriter`](../../docs/std/plan.md#buffered-output)
across all rows. Its 64 KiB scratch buffer lives on the stack. Keys can
exceed the buffer size. The CLI calls `finish()` after the last row to
write any remaining bytes.

| Status | Meaning |
|---|---|
| 0 | Success |
| 2 | A count would exceed the `u64` maximum |
| 3 | Allocation failed |
| 4 | Invalid arguments |
| 5 | Standard output failed during a write or the final flush |
| 6 | Standard input failed |

Errors before the output loop leave stdout empty. A write error can leave
a partial row. The CLI discards pending bytes without retrying a prefix
that may already have been written. Diagnostics go to stderr when
available. A failed diagnostic write preserves the original status.

## Using the package

For a program under `examples/`, add the dependency to its `ingot.toml`.

```toml
[deps]
linefreq = { path = "../../packages/linefreq" }
```

## Streaming lines

```ingot
import linefreq.StreamErr;
import linefreq.count_lines;
import std.Env;
import std.io.BufferedWriter;
import std.io.WriteErr;

enum Err {
    input: from StreamErr,
    write: from WriteErr,
}

pub fn main(env: &Env) -> void ! Err {
    let counts = try count_lines(env.stdin, env.heap);
    defer { counts.deinit(); }
    var scratch: [65536]u8 = @zero;
    let buffer = BufferedWriter.init(env.stdout, &mut scratch[..]);
    {
        errdefer { buffer.discard(); }
        let writer = buffer.writer();
        for i in 0..counts.len() {
            let (line, n) = counts.entry(i);
            try @format(writer, "{}\t{}\n", n, line);
        }
    }
    try buffer.finish();
}
```

Each LF ends one line. At EOF a nonempty remainder counts once. All other
bytes belong to the key, including the CR in a CRLF pair.

| Input bytes | Keys and counts in first-seen order |
|---|---|
| `""` | No entries |
| `"\n\n"` | `""` × 2 |
| `"dog\ncat\ndog"` | `"dog"` × 2, `"cat"` × 1 |
| `"x\r\nx\n"` | `"x\r"` × 1, `"x"` × 1 |

The reader fills an 8 KiB buffer. The scanner handles an immediate LF
directly, then searches complete vectors for the first LF and checks
the short tail byte by byte. Each load stays within the returned bytes.
A complete line goes straight to the table. A suffix without
an LF goes into a reusable scratch list until the next LF or EOF. Peak
storage depends on the distinct keys and longest split line. Repeated
occurrences of an existing key need no new table space.
See the [long-key profile and benchmarks](../../benchmarks/README.md#long-byte-keys)
for the cost of hashing and copying across key lengths.

On success, the caller owns the table and must release it with `deinit`.
The table retains its allocator. It can outlive the reader. On failure,
`count_lines` releases the scratch list and the partial table. It returns
`StreamErr.read(e)` for a read failure or `StreamErr.count(e)` for an
allocation failure or count overflow. Bytes already read remain consumed.

## Counting individual keys

The input buffer can be reused as soon as `increment` returns.

```ingot
import linefreq.CountErr;
import linefreq.Table;
import std.Env;
import std.mem.Heap;
import std.mem.eq;

pub fn main(env: &Env) -> void ! CountErr {
    var counts = Table[Heap].init(env.heap);
    defer { counts.deinit(); }
    var buf = [3]u8.{ 99, 97, 116 };
    _ = try counts.increment(&buf[..]);
    buf[0] = 98;
    _ = try counts.increment(&buf[..]);
    _ = try counts.increment("cat");
    @assert(counts.len() == 2 && counts.count("bat") == 1);
    let (line, n) = counts.entry(0);
    @assert(eq(line, "cat") && n == 2);
}
```

| Call | Contract |
|---|---|
| `Table[A].init(a)` | Create an empty table without allocating. |
| `len()` | Return the number of distinct keys as an `i64`. |
| `count(key)` | Borrow a `[]u8` and return its `u64` count, or zero if absent. |
| `increment(key)` | Return the new count or a `CountErr`. A hit allocates nothing. A miss stores an owned copy. |
| `entry(i)` | For `i` in `0..len()`, borrow the key and copy the count in first-seen order. |
| `deinit()` | Consume the table and release all keys and both backing lists. |

Finish using any key borrowed via `entry` before mutating or consuming
the table. The [rejection cases](../../conformance/packages/reject_linefreq_borrow/main.ingot)
exercise both restrictions across the package boundary.

## Storage and failure

The table wraps [`Map[Str[A], u64, A]`](../../docs/std/map.md).
The map checks borrowed bytes against owned keys and preserves first-seen
order. The [unseeded hash](../../docs/std/hash.md) is intended for trusted
inputs. On a hit, `increment` updates the count without allocating.
A count at the `u64` maximum stays there and another increment returns
`CountErr.overflow`.

On a miss, [`get_or_insert_bytes(key, 0)`](../../docs/std/map.md#counting-by-borrowed-bytes)
copies the input and initializes the count to zero. The map releases the
copy if insertion fails. On `CountErr.alloc(e)` all prior keys, counts and
positions are intact. A bump allocator can still retain space until reset.

## Lookup cost

An [execution profile](../../docs/impl/tools.md#execution-profiles) can
separate work on hits and misses. Generate 32,768 newline-terminated
keys by writing `i % n` as eight lowercase hexadecimal digits for
`i` from 0 through 32,767. Sum `function` counts across specializations.

| Distinct keys (`n`) | `digest` calls | `probe_by` calls | Index rebuilds | Heap requests |
|---:|---:|---:|---:|---:|
| 64 | 32,768 | 32,768 | 5 | 75 |
| 32,768 | 32,768 | 32,768 | 14 | 32,797 |

Each line takes one hash and one key lookup. At `6bd6036`, inserting
a new key repeated both operations. The all-distinct input took
65,536 hashes and 65,536 key lookups. Reusing the hash leaves heap
traffic and rebuilds unchanged. Placement still scans slot indices
for a vacancy on a miss.

For 16,384 distinct 1,024-byte keys, hash reuse reduced the median
time inside `count_lines` from 50.32 ms at `6bd6036` to 33.81 ms at
`4291b96` on an Apple M4 Pro. That measurement excludes output.

## Buffered output benchmark

The [comparison script](../../scripts/bench_linefreq.py) feeds two
optimized, unprofiled builds the same cached files. It checks status,
stderr and exact output against Python's `Counter` outside the timer.
These Apple M4 Pro medians include startup and output to a fresh regular
file. After one warm-up per build, 18 rounds alternate which runs first.
Short keys are 16 arbitrary bytes. Both builds reuse the query hash.

| Input | Lines | Direct (`4291b96`) | 64 KiB buffer | Write attempts, direct → buffered |
|---|---:|---:|---:|---:|
| 64 repeated keys | 262,144 | 9.76 ms | 9.35 ms | 256 → 1 |
| Distinct | 16,384 | 83.17 ms | 4.22 ms | 65,536 → 5 |
| Mixed | 131,072 | 87.69 ms | 8.83 ms | 65,524 → 5 |
| Distinct, 1,024 bytes each | 16,384 | 127.12 ms | 42.54 ms | 65,536 → 257 |

Separate execution profiles count iterations of the direct write loop in
[`Writer.submit`](../../std/io.ingot). Direct formatting sends the count,
tab, nonempty key and newline separately. The buffer combines these
fragments across rows. The repeated-key workload has only 64 output
rows, so it benefits little. Heap requests and requested bytes stayed
the same on all four inputs.

```sh
python3 scripts/bench_linefreq.py /path/to/previous/linefreq target/linefreq --rounds 18
```

## Verification

The [tests](tests.ingot) inject failures into the index, key and entry
allocations, retry each insertion and count live blocks through destruction.
A [separate client](../../conformance/programs/linefreq_client/main.ingot)
forces wraparound while growing the index with a borrowed allocator.
The [stream client](../../crates/driver/tests/data/linefreq_stream/main.ingot)
uses a 128 KiB allocator for a stream over 2 MiB. The [driver tests](../../crates/driver/tests/cli.rs)
exercise redirected files, read errors, exhausted storage and broken
pipes both while filling the buffer and at the final flush.

```sh
target/release/ingot check --all-targets packages/linefreq
target/release/ingot test packages/linefreq
target/release/ingot test --opt packages/linefreq
```
