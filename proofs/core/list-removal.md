# Removing elements and destroying a list

Remove an item that holds a view, then destroy the remaining list.
**The removed item's view must still work.** Conversely, the caller
can destroy the returned item immediately and the list must remain
usable. These are two separate consequences of transferring a value
with all its fields.

The model follows [`std/list.ingot`](../../std/list.ingot) and reuses
the [list representation invariant](list.md). The live prefix contains
the logical sequence in order. The capacity beyond it contains only
vacant slots. Each element carries the obligations of its complete
[aggregate](aggregates.md). The backing allocation belongs to the list.

## Moving out of a slot

[ListTakeSlots.v](ListTakeSlots.v) implements the moves over the actual
typed slots. `take_slot` walks to a live slot, takes its value and gives
the suffix to the code that closes the gap. `slide_left` moves one live
neighbor at a time into the vacancy. `SwapLast` takes the last live
slot and puts that value into the gap. If the selected slot was already
last, it stays empty and there is no second load.

For example, given four live elements and two vacant slots, the methods
produce the following results. Each row starts with the same list.

| Operation on `[A, B, C, D, _, _]` | Caller gets | Slots after the call |
|---|---|---|
| `pop()` | `D` | `[A, B, C, _, _, _]` |
| `remove(1)` | `B` | `[A, C, D, _, _, _]` |
| `swap_remove(1)` | `B` | `[A, D, C, _, _, _]` |
| `swap_remove(3)` | `D` | `[A, B, C, _, _, _]` |

`take_slot_exact` proves these rules for every prefix and suffix.
[ListRemoval.v](ListRemoval.v) lifts that result to the header and
representation invariant. For instance, with the element projection
`describe` fixed, the ordered removal theorem states

```coq
Theorem remove_sound w f l pre x post :
  list_rep describe w f l (pre ++ x::post) ->
  exists y, list_remove l (Z.of_nat (length pre)) = Some (Taken x y) /\
    removal_post w f l (pre ++ x::post) x y (pre ++ post).
```

The indexed methods check the signed index before converting to a
natural number. `bad_index` proves that an out-of-bounds access produces
the T01 trap with the original index and length. `pop_empty` returns
the unchanged empty list. An outer `None` indicates a stuck operation,
such as finding a hole in the live prefix. The proofs exclude this on
represented inputs.

## Who holds each obligation?

`removal_post` keeps the same memory world, reservation and capacity.
The new sequence and the returned value together form a permutation
of the old sequence. They satisfy the joint precondition for pushing
the item again. [ListTransfer.v](ListTransfer.v) derives four results.

* `removal_multiplicity` preserves the number of occurrences of every
  value across both outputs, including repeated values.
* `removal_exactly_once` counts every original resource and loan source
  exactly once. `removal_funded` records that no allocation was freed.
* `removal_loan` locates each original view in the returned item or a
  live slot of the remaining list. It stays current and blocks freeing
  its source. The other output has no claim on that source.
* `removed_independent` proves that consuming the returned item leaves
  the list invariant and all its memory slots intact.

## The callback contract

`deinit_with` moves each element into a callback. The callback decides
what to consume and what to transfer. [ListDrain.v](ListDrain.v)
models a stateful callback with ordinary state and a separate report
for linear effects. The report is proof evidence. It records destroyed
fields and live fields passed onward to a recipient. The callback's
source-level return type remains `void`.

`handles_item` requires normal completion on every valid complete
argument and a proof of `field_balance` for that invocation. This
accounts for each bundle and requires the resulting world to equal
the replay of the reported cleanup. `checked_callback` discharges
this obligation for plans accepted by the aggregate checker.

The loop invariant splits the buffer at the next invocation. The
visited prefix consists of vacancies. The unvisited suffix still
contains its original values and live claims. The proof proceeds by
induction over that suffix.

1. Move the next value out and call the consumer with the current
   world and callback state.
2. Separate its destroyed claims from its transfers and the remaining
   items. Replaying the cleanup preserves the latter two groups.
3. Pass the resulting world and state to the next invocation.
   Concatenate the reports in call order.
4. Once every slot is vacant, retire the reservation. A list without
   a backing allocation has no block to free.

## What survives destruction?

[ListDeinit.v](ListDeinit.v) proves `deinit_with_sound`. The event
arguments equal the input sequence in order. The reservation remains
intact after each callback. The final allocation ledger charges only
the buffer and the words consumed by the callbacks.

[ListDisposal.v](ListDisposal.v) ties each original position to its
actual invocation. `deinit_loan_at` follows a view at a nested field
path through that invocation, later callbacks and the final free.
Destroying the field restores the parent and permanently invalidates
the old tag. Transferring it preserves read access and continues to
block freeing its source. `deinit_exactly_once` rules out missing,
duplicated or invented identities.

`deinit_after_removal` proves that a removed item stays valid alongside
all callback transfers after destroying the residual list.
[ListConsumers.v](ListConsumers.v) specializes the rule to a callback
that destroys every argument. `deinit_destroy` then proves that every
element loan is released and every owned allocation stays absent.

## Replay and scope

Run `sh proofs/core/verify.sh` with Rocq 9.3.1.
[ListRemovalExamples.v](ListRemovalExamples.v) exercises relocation
followed by removal, a callback that alternates between destruction
and transfer, an owner with a companion loan, equal zero-sized values,
an allocated empty list, signed traps and invalid slot layouts.

The [list borrowing proof](list-borrowing.md) checks exclusive access
before admitting a removal or starting destruction. The underlying
operations here assume that access, distinct allocation IDs for the
obligations and a correct mapping from elements to aggregate fields.
Callback state carries ordinary data. Every linear output must
appear in the report. Arbitrary effects on captured resources,
reentrancy, traps or divergence inside callbacks, native byte moves
and correspondence to compiled Ingot code remain outside the proof.
