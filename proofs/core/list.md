# Ownership and retained loans in `List.push_or_return`

Suppose a full list holds an item with a shared loan. A caller pushes
another item with an exclusive loan. Growth may change the address of
every element. **The first loan must still travel with the first item.**
The second loan goes to the list on success and back to the caller in
`AllocFail.value` on failure. Neither operation releases a loan.

This is a Rocq model of the append path in
[`std/list.ingot`](../../std/list.ingot). It follows `make_room(1)`,
`grow_to`, the forward moves in `move_all`, the final store and the
length increment. The [library contract](../../docs/std/list.md) and
[allocator interface](../../docs/std/mem.md) supply the intended behavior.

## Representation invariant

For a fixed element type `A`, the function `describe : A -> aggregate bundle`
identifies the ownership and loan fields in each value. The examples
use the identity projection for aggregates. The slot array stores the
entire value of type `A`, so the proof also preserves data outside the
projection. The logical sequence `xs` appears only in the specification.
The evaluator works on the header and slots.

[ListGrowth.v](ListGrowth.v) defines `represents w f l xs`. For a list
of length `n` and capacity `cap` it requires all of the following.

* The header records `n = length xs` and `n <= cap <= max_elems f`.
* The slots are exactly `map Some xs ++ repeat None (cap - n)`.
  A live element with no obligations still occupies a slot.
* A nonempty byte reservation has a live allocation ID, an aligned base,
  the requested extent and its initial owner-only ledger. A zero-byte
  reservation has no allocation ID. The model omits the unused dangling
  address in this case.

[ListPush.v](ListPush.v) adds the resource conditions in `list_rep`.
Every element is a complete [aggregate](aggregates.md). Each owned
word is deliverable and each borrowed view is a current loan leaf.
Allocation IDs are distinct across those obligations and disjoint from
the reservation. `prepare_push` checks the same conditions jointly with
the incoming item. This excludes passing an owner or loan twice.

## How the reservation grows

[ListLayout.v](ListLayout.v) uses mathematical integers for byte counts.
For a full list the target is `max(4, 2 * cap, cap + 1)`. `growth_guard`
proves that rejecting a target above the element limit agrees with the
three guarded size checks in the source. The limit is
`2^62 / max(1, stride)`. `capacity_bytes` bounds both the count and
the byte size. `slot_in_block` proves that an in-range slot is aligned
and ends inside its reservation.

| Path | Effect on slots | Effect on the backing allocation |
|---|---|---|
| Spare capacity | Write the first empty slot | No change |
| First allocation | Start with vacant slots | Reserve a fresh ID |
| In-place growth | Extend the empty suffix | Keep the ID and base |
| Relocation | Move the live prefix in order, leaving the source empty | Reserve a fresh ID, then free the old block |
| Zero-sized elements | Track each logical position | Allocate and free no bytes |
| Size rejection or allocation failure | Keep all slots | Keep the original block |

[ListBuffer.v](ListBuffer.v) checks each proposed interval against the
live heap. For in-place growth only the old interval is excluded from
that check. The [machine](Machine.v) permits `extend_step` only on a
blank reservation with the initial ledger. `extend_safe` and
`steps_history` show that this preserves memory safety and cannot
revive a dead identity or expired loan.

A proposed fresh block must fit **while the old block is still live**.
[ListSlots.v](ListSlots.v) defines `move_slots` only for live sources
and empty destinations. `move_prefix` proves by induction that moving
any prefix empties exactly those source slots, preserves their order
at the destination and leaves the tails alone. `relocate_exact` uses
that proof to discharge the empty-source check before freeing the old
block. No element destructor runs. `store_last_exact` then proves
the append and permits the length increment.

## Outcomes and accounting

The main theorem in [ListPush.v](ListPush.v) quantifies over allocator
proposals, including refusal. Inside the section with `describe` fixed,
its statement is

```coq
Theorem push_or_return_sound offer w f l xs x :
  push_input w f l xs x -> exists r,
    push_or_return offer w f l x = Some r /\ push_post offer w f l xs x r.
```

An outer `None` indicates a stuck operation. The proof excludes it on
valid inputs. A typed error is a completed result. `refusal_exact`
characterizes both errors. Invalid placement proposals count as refusal.

| Outcome | Sequence in the list | Caller receives | Existing loans | Incoming loans |
|---|---|---|---|---|
| Success | `xs ++ [x]` | No item | Retained at the same indices | Retained at index `length xs` |
| `BadRequest` or `OutOfMemory` | `xs` | The exact `x` and the error | Retained at the same indices | Returned with `x` |

[ListLoans.v](ListLoans.v) proves `push_at_index` and `push_retained`.
For a view selected by element index and nested field path, the latter
identifies the actual slot or error value that carries it. It proves
the [loan contract](borrowed-calls.md) for that route, continued read
access and exclusion of free. The memory slot of every element
obligation is unchanged, including its data, tag, mode and ancestry.

[ListOwnership.v](ListOwnership.v) proves three complementary facts.

* `push_funded` balances the backing store and owned words against
  the [allocation ledger](creation.md). Only a replaced buffer is
  retired. A borrowed source never counts as an owned word.
* `push_exactly_once` counts every input identity and every fresh ID
  once across retired buffers, live storage, stored items and the
  returned item. No other ID appears.
* `rejected_item_separate` proves equality of the old header, slots and
  machine world on failure. The returned item shares no obligation
  with the list. `cleanup_rejected` proves that consuming it separately
  preserves the original list invariant and every list allocation.

## Replay and assumptions

Run `sh proofs/core/verify.sh` with Rocq 9.3.1.
[ListExamples.v](ListExamples.v) exercises both growth paths, a fifth
push, failure followed by cleanup, zero-sized elements, equal numeric
loan tags on distinct allocations and an item delivered by `submit`.
It also rejects overlapping and misaligned proposals, a borrowed
buffer, a duplicated argument and invalid slot moves.

The model assumes exclusive custody of the list, a correct resource
projection and a fixed element layout. Typed slots carry the element
contents. The underlying byte reservation records extent and authority
and stays blank in the byte model. Connecting those slots to actual
element encodings, raw loads and stores requires a refinement proof.
The allocator is represented by its resize decision and a proposed
address. Its private bookkeeping, any loans held by the allocator
itself and the compiler's lowering of the library body are outside
the theorem. The [removal and destruction proof](list-removal.md)
uses the same invariant for `pop`, `remove`, `swap_remove` and
`deinit_with`. The [borrowing proof](list-borrowing.md) checks the
receiver permission for growth while callers hold list views. Shared
aliases among the elements' retained loans, raw pointers into the
buffer and middle insertion remain open.
