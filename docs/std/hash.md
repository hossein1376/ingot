# `std.hash`

[Source and tests](../../std/hash.ingot) · [Interface rules](../01-core.md#44-interfaces-and-implementations)

`Hasher` accumulates a 64-bit value for in-memory table lookups. It has
fixed-size state, allocates nothing and retains no borrow of a key.
`Hasher.init()` computes deterministic, unseeded FNV-1a. [Map](map.md)
uses the same byte encodings with its own unseeded mixing function.
Both are intended for trusted input. Hashes can collide, so a table
must also compare keys for equality. Keep these hashes out of
persistent formats and cryptographic protocols.

## Hashing a key

```ingot
import std.hash.Hasher;

fn digest[T: Hash](key: &T) -> u64 {
    var state = Hasher.init();
    key.hash(&mut state);
    return state.finish();
}
```

Keys that compare equal must contribute the same sequence of bytes to
the same starting state. A custom `impl Hash` should feed the fields
used by equality, in a consistent order. An owned `Str[A]` and its
borrowed `[]u8` view contribute the same bytes. Buffer address, capacity
and allocator do not affect the result.

| Operation | Effect |
|---|---|
| `Hasher.init()` | Return a fresh state with the FNV-1a offset basis. |
| `state.write(bytes)` | Write a `u64` length followed by the contents of a `[]u8`. |
| `state.write_u8(x)` | Write one byte. |
| `state.write_u16(x)`, `state.write_u32(x)`, `state.write_u64(x)` | Write a fixed-width little-endian word. |
| `state.finish()` | Read the current `u64`. The caller can continue writing. |

Each `write` represents one complete byte slice. Writing `"ab"` and
then `"c"` preserves a different field boundary from writing `"a"` and
then `"bc"`. When a line spans multiple reads, assemble the key before
calling `write`. Splitting the same line into different read sizes must
leave its key unchanged.

## Map keys

Feed the supplied state in `Hash.hash`. Use a separate `Hasher.init()`
when you need an FNV-1a digest. A map's internal digest may change
between releases.

The map hashes the first 32 encoded bytes with FNV-1a, including any
length prefixes. From that boundary it mixes eight-byte words and
finalizes the remaining zero to seven bytes with an end marker.
For slices, each complete 16-byte load supplies two consecutive words.
A bytewise feed of the same length and contents gives the same
[state and digest](../../proofs/core/map.md#hash-feeds). The opaque
state currently occupies 24 bytes, up from eight. Each map entry
still caches a single `u64`.

## Built-in encodings

| Key type | Bytes contributed |
|---|---|
| Integers | Little-endian bits at the declared width, including the sign bit. |
| `bool` | One byte, 0 or 1. |
| Payload-free enum | The discriminant at the tag width. |
| Raw pointer | The address as a 64-bit word on the bootstrap target. |
| Borrow | The referenced value, following its `Hash` implementation. |
| Array or slice | A `u64` element count, then each element in order. |
| Tuple | Its fields in order, excluding padding. |
| Optional | One byte for the variant, 0 for `.none` or 1 for `.some`, then the present payload. |

Floats have no built-in `Hash`. Structs and payload-bearing enums
require an explicit implementation. A generated composite hash invokes
the element's implementation, including methods from other packages.
The [external client test](../../crates/driver/tests/hash.rs) checks
the byte encodings against an independent computation in both native
pipelines.
