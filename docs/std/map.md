# `std.map`

[Source and tests](../../std/map.ingot) · [Hashing keys](hash.md) · [Owning lists](list.md) · [Rocq model](../../proofs/core/map.md)

`Map[K: Hash + Eq, V, A: Allocator]` owns each inserted pair until it
transfers or consumes it. Both `K` and `V` can be linear. The map also
retains any loans in those values. For example, a `[]u8` key keeps the
underlying bytes borrowed. Copy a reusable input buffer into `Str[A]`
before storing it. See the [nested bucket example](../../conformance/programs/map_owners.ingot).

| Operation | Contract |
|---|---|
| `Map[K, V, A].init(a)` | Empty map, no allocation. |
| `len()`, `is_empty()` | Count distinct keys or test for zero in constant time. |
| `reserve(extra)` | Make room for this many additional distinct keys or return `AllocErr`. Nonpositive requests do nothing. |
| `get(&key)`, `get_mut(&key)` | Return `?&V` or `?&mut V` borrowed from the map. The query can die immediately. |
| `get_bytes(bytes)`, `get_bytes_mut(bytes)` | Look up a `Str[B]` key with a `[]u8` query. Both methods borrow only the map in the result. |
| `get_or_insert_bytes(bytes, initial)` | Borrow the existing value or insert a copy of the key and the initial value. Returns `&mut V ! AllocErr from self`. |
| `entry(i)` | Borrow `(&K, &V)` in insertion order. Requires `0 <= i < len()`. |
| `insert_or_return(key, value)` | Move both inputs on success. On failure return `InsertFail[K, V]` with `key`, `value` and `error`. |
| `replace(&key, value)` | Return `.ok(old)` if present, preserving the original key and position. A miss returns `.err(value)`. |
| `remove(&key)` | Transfer the stored `(K, V)` and keep survivors in order, or return `.none` on a miss. |
| `deinit_with(f)` | Pass each live pair by value to `f: FnMut(K, V)` in insertion order and release both backing lists. |
| `deinit()` | Release the lists when both types implement `Discard`. |

`insert_or_return` checks for a duplicate before growing. On `.duplicate` the
map still holds the original key and value. On `.alloc(reason)` the
caller also recovers both arguments and the map remains usable. The
caller must dispose of or reuse any returned linear values. The
[borrow checker](../../conformance/borrows/map_views.ingot) rejects
growth and destruction while a borrowed value is still in use.

Lookup, replacement and removal need no new map storage. In particular,
the byte query uses the same length-prefixed hash as the owned key and
checks the bytes on a digest match. No method hands out a mutable
reference to a stored key.

## Counting by borrowed bytes

`get_or_insert_bytes` is available on `Map[Str[A], V, A]` for
`V: Owned + Copy`. The map uses its own allocator for new keys.
On a hit it ignores `initial` and allocates nothing. On a miss it copies
the bytes, appends the new pair and returns a mutable reference to the
stored value. The query buffer can be reused immediately. If copying
or reservation fails, the map releases any temporary key and keeps the
original entries in order.

For example, [`linefreq`](../../packages/linefreq/main.ingot) calls
`try self.counts.get_or_insert_bytes(key, 0)` and increments the returned
count after checking for overflow. Each call hashes the query once and
performs one key lookup. On a miss the map uses the same digest to
find a vacancy after reservation. This scan reads only slot indices
and works even when reservation rebuilt the index.

## Representation and growth

One dense `List` stores each key, value and cached hash. A second list
stores only dense indices or `-1` for vacancies. Once allocated it has
a power-of-two length of at least eight and stays at most half full.
Start at the low hash bits, probe successive slots with wraparound,
and stop at the first vacancy or equal key. A hash match always needs
an equality check. Each live index occurs once, reachable from its
home slot without crossing a vacancy.

Growth prepares a fresh index from cached hashes before reserving
dense storage. If the dense reservation fails, the map frees the
temporary index. After a successful reservation the remaining steps
cannot fail. Old entries retain their order. Allocators such as
`FixedBuf` may still consume space on a failed attempt because their
`free` does not reclaim bytes.

Keys must have stable equality and hash while stored. Equal keys must
feed the same bytes to the [map hasher](hash.md#map-keys), including
any length prefixes. The digest is deterministic and unseeded. Use
trusted inputs. Lookup is expected constant time after
hashing with well-distributed digests. A cluster can force a linear
scan and repeated collisions can make a rebuild quadratic.

Removing a key shifts the dense suffix, clears the slots and rebuilds
the index from cached hashes. This keeps traversal deterministic and
avoids tombstones. A successful removal costs a scan of the slot
capacity plus the rebuild. Reinserting a removed key appends it.
