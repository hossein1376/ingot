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

One list owns the entries in insertion order. Each holds a `Str[A]`, its
cached [hash](../../docs/std/hash.md) and a count. A second list holds
entry indexes. A lookup starts at the low bits of the hash and probes one
slot at a time, wrapping at the end. A matching hash requires equal bytes.
There is no deletion, so an empty slot proves absence. The index starts
at eight slots and doubles before an insertion would fill more than half.
The unseeded hash is intended for trusted inputs.

Growth builds a replacement index from cached hashes. It copies no key
bytes. Only after the new entry is appended does the table replace the
old index. On `CountErr.alloc(e)` it releases any temporary storage and
leaves the old keys, counts and order intact. A bump allocator can still
retain space until reset. A count at the `u64` maximum stays there and
another increment returns `CountErr.overflow`.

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
