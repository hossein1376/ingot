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

| Status | Meaning |
|---|---|
| 0 | Success |
| 2 | A count would exceed the `u64` maximum |
| 3 | Allocation failed |
| 4 | Invalid arguments |
| 5 | Standard output failed |
| 6 | Standard input failed |

Errors before the output loop leave stdout empty. A write error stops
output immediately and can leave a partial row. Diagnostics go to stderr
when available. A failed diagnostic write preserves the original status.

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
import std.io.WriteErr;

enum Err {
    input: from StreamErr,
    write: from WriteErr,
}

pub fn main(env: &Env) -> void ! Err {
    let counts = try count_lines(env.stdin, env.heap);
    defer { counts.deinit(); }
    for i in 0..counts.len() {
        let (line, n) = counts.entry(i);
        try @format(env.stdout, "{}\t{}\n", n, line);
    }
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

The reader fills an 8 KiB buffer. Each read processes only the bytes it
returned. A complete line goes straight to the table. A suffix without
an LF goes into a reusable scratch list until the next LF or EOF. Peak
storage depends on the distinct keys and longest split line. Repeated
occurrences of an existing key need no new table space.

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

On a miss, `increment` copies the input. Failed insertion returns the key
to the table, which releases it. On `CountErr.alloc(e)` all prior keys,
counts and positions are intact. A bump allocator can still retain space
until reset.

## Lookup cost

An [execution profile](../../docs/impl/tools.md#execution-profiles) can
separate work on hits and misses. Generate 32,768 newline-terminated
keys by writing `i % n` as eight lowercase hexadecimal digits for
`i` from 0 through 32,767. Sum `function` counts across specializations.

| Distinct keys (`n`) | `Table.increment` | `digest` | `Map.probe_by` | `reindex` |
|---:|---:|---:|---:|---:|
| 64 | 32,768 | 32,832 | 32,832 | 5 |
| 32,768 | 32,768 | 65,536 | 65,536 | 14 |

Every line goes through `get_bytes_mut`. On a miss,
`insert_or_return` hashes and probes again with the newly owned key.
This second lookup occurs even when the map has room to grow.

## Map migration benchmark

The [comparison script](../../scripts/bench_linefreq.py) takes paths to
two optimized CLI builds. It feeds both the same cached files, checks
each output against Python's `Counter` in first-seen order and checks
status and stderr outside the timer. Each median includes process startup
and output to a fresh regular file. After one warm-up per build, six
rounds alternate which executable runs first.

On an Apple M4 Pro, the specialized table at `25d4443` and the shared
map gave these results. All short keys are 16 arbitrary bytes.

| Input | Lines | Specialized | Shared map |
|---|---:|---:|---:|
| 64 repeated keys | 262,144 | 9.56 ms | 9.70 ms |
| Distinct | 16,384 | 79.97 ms | 80.51 ms |
| Mixed | 131,072 | 84.23 ms | 84.38 ms |
| Distinct, 1,024 bytes each | 16,384 | 123.77 ms | 139.07 ms |

On a miss the shared version hashes the borrowed query and then hashes
the owned key again for insertion. The long-key case took about 12%
longer here. A single-probe insertion API could avoid that second scan.

```sh
python3 scripts/bench_linefreq.py /path/to/previous/linefreq target/linefreq
```

## Verification

The [tests](tests.ingot) inject failures into the index, key and entry
allocations, retry each insertion and count live blocks through destruction.
A [separate client](../../conformance/programs/linefreq_client/main.ingot)
forces wraparound while growing the index with a borrowed allocator.
The [stream client](../../crates/driver/tests/data/linefreq_stream/main.ingot)
uses a 128 KiB allocator for a stream over 2 MiB. The [driver tests](../../crates/driver/tests/cli.rs)
exercise pipes, redirected files, read errors and exhausted storage.

```sh
target/release/ingot check --all-targets packages/linefreq
target/release/ingot test packages/linefreq
target/release/ingot test --opt packages/linefreq
```
