# Scalar map probing and ownership

The [map](../../std/map.ingot) keeps each complete entry in a dense
[List](list.md). A second list holds only dense indices and vacancies.
The [library contract](../../docs/std/map.md) allows two keys to compare
equal even if they own different storage. The model distinguishes the
whole entry `E` from its semantic key `key : E -> K`.

## Hash feeds

[HashStream.v](HashStream.v) models [std.hash](../../std/hash.ingot).
`write_word_exact` checks raw words, including integer and tuple fields
and slice lengths. Public mode and words fitting in the remaining FNV
prefix use the direct FNV loop. After the prefix, an eight-byte word with
no pending bytes enters the block mixer directly. Other words use byte steps.

`write_exact` proves that a bulk write produces the same entire state as
feeding the eight length bytes and payload one byte at a time. For map
keys the first 32 bytes use FNV. A bulk write finishes any pending prefix
or word before processing two consecutive eight-byte words per load.
`feeds_exact` and `map_valid` cover arbitrary sequences of scalar and slice
writes, including a tail of zero to seven bytes. `public_fnv` proves the
public initializer stays in FNV mode throughout.

`split_write` allows splitting a payload after feeding its full length once.
Two slice writes each supply a length. `equal_feeds` gives equal digests
from equal encoded streams, the premise needed by `borrowed_search` and
`borrowed_insert_exact`. Both `Str.hash` and the byte-slice runtime helper
call `write` on the same bytes for equal keys. The proof assumes that
encoding agreement, valid loads and identical little-endian decoding for
scalar and vector words. Mixing and tail finalization are arbitrary
deterministic functions. Hash quality and machine lowering are outside scope.

## Searching and rebuilding

[MapIndex.v](MapIndex.v) represents a vacant slot by `None`. The
`indexed` invariant requires every dense position to have a slot.
Every occupied slot must lie in bounds, name a live entry and be the
exact slot reached by probing for that entry's key. A deterministic
probe therefore precludes duplicate positions and duplicate keys.

`cycle` proves that one wraparound visits every slot exactly once.
If a scan found no vacancy, every slot would have to appear in the
list of probe results for the dense entries. `first_open` rules this
out when there are fewer entries than slots. `lookup_hit` and
`MapInsert.lookup_miss` cover present keys, absent keys and the
unallocated table. Filling the first vacancy preserves every previous
hit. `rehash` applies that step in dense order, even if all hashes
collide.

## Reservation and insertion

[MapInsert.v](MapInsert.v) models the two allocation outcomes separately.
`reserve_exact` checks the half-full limit and builds a fresh index
when necessary. A failed dense reservation discards that tentative
index and leaves both capacities and the old table unchanged.
`reserve_dense` applies [ListSlots.v](ListSlots.v) to both extension
and relocation. Both preserve the entire dense prefix, and relocation
leaves every source slot vacant.

`duplicate` returns the incoming entry for every allocation plan.
`insert_exact` proves that a fresh insertion either returns the entry
unchanged on reservation failure or fills the first unused dense slot.
It reuses the initial probe only when the index stays unchanged.
`reserve_width` connects the implementation's width check to the model.
A successful reservation for one entry changes width exactly when the
old index was half full. Otherwise all slots stay unchanged.
`owners_exact` projects any list of owner IDs from each key/value pair.
The stored entries followed by the returned entry, if any, preserve
the full input inventory in order and hence preserve uniqueness.

## Reading and updating entries

[MapUpdate.v](MapUpdate.v) separates the stored key from the value.
`entry_at` locates both fields in the same live dense slot for every
in-bounds index. `borrowed_search` proves that a query by byte slice
stops at the same slot as a query by owned string, assuming the
digests agree and the borrowed comparison recognizes exactly the same
semantic key.

`get_or_insert_bytes` returns the existing value on a hit, without copying
the key or storing the initial value. On a miss, the owned copy must have
the query's semantic key and digest. `borrowed_insert` then proves the key
is absent and `insert_absent(entry, -1)` agrees with ordinary insertion.
It scans for a vacancy using that digest after reservation, even when the
index did not grow. `borrowed_insert_exact` transfers `insert_exact` and
rules out a duplicate failure. Equality of the results also lets
`owners_exact` apply to the copied entry.

Copy failure precedes reservation. Reservation failure returns the
complete entry with the map unchanged. The wrapper releases the temporary
key and can discard the initial value because it is `Copy`. The proof
assumes the string copy and cleanup contracts, and exclusive access keeps
the map unchanged between lookup and insertion.

On a hit, `remove_exact` returns the stored pair and uses the
[List shift proof](ListTakeSlots.v) to preserve survivor order.
Rebuilding from vacant slots at the original width makes every
survivor reachable at its new dense index. Both capacities stay fixed.
A miss leaves the map unchanged.

`replace_exact` returns the old value on a hit or the unused argument
on a miss. The actual keys, table and every probe result stay identical.
`remove_owners` and `replace_owners` preserve the joint inventory of
the caller and map up to permutation, including uniqueness when the
original inventory has no duplicate owners.

## Boundary

The model assumes stable, lawful equality and cached hashes. It uses
natural numbers for capacities and treats nonpositive requests as zero.
It assumes the source's size guards, power-of-two masks and signed slot
encoding implement these bounds and cyclic positions. A plan abstracts
size rejection and allocation failure, with a successful dense reservation
providing space for the subsequent store. The proof concerns the map's
contents and capacities. It assumes the allocator and List contracts for
block lifetime and cleanup. It does not require allocator usage to roll
back or verify compiler lowering, returned loans or destruction callbacks.
