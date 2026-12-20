# Counting byte strings in Ingot

[`Table[A]`](main.ingot) counts occurrences of exact byte strings. It accepts
empty keys, embedded zeros and arbitrary non-UTF-8 bytes. The caller decides
where lines end and which bytes belong to the key.

## Using the package

For a program under `examples/`, add the dependency to its `ingot.toml`.

```toml
[deps]
linefreq = { path = "../../packages/linefreq" }
```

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

```sh
target/release/ingot check --all-targets packages/linefreq
target/release/ingot test packages/linefreq
target/release/ingot test --opt packages/linefreq
```
