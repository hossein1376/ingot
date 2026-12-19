# Aggregate ownership and retained loans

A recipient holds an item with a borrowed view. Move the item out of a
pair, then destroy the pair. **The view must still work through the moved
item.** Destroy that item and the view must expire. The source of the
borrow belongs to its original owner throughout.

This gives us two separate questions at each step. Which place contains
the value now? Which allocations and loan tags does that value carry?
The first can change without any operation on the memory machine.

## From a call to a field

[AggregateCapture.v](AggregateCapture.v) starts with a completed
[mixed call](borrowed-calls.md). The first convention groups everything
delivered to one recipient on this call into one indivisible `bundle`.
An owner packet identifies an allocation and its address. A retained
view records its source allocation, address, loan tag and mode.

| Disposition | Field receiving the view |
|---|---|
| `Retain h` | `into_field (TransferTo h)` |
| `ReturnLoan` | `into_field Caller` |
| `Release` | None |

`capture_view` identifies the receiver for each formal position.
`capture_word` does the same for each outgoing packet. `capture_partition`
proves that grouping preserves the complete list of escaping obligations
up to permutation. `capture_ready` allows any layout containing exactly
those bundles. It derives the memory invariant from the call proof.
A paused call has no such handoff.

The receiver label records the original delivery. The current place
determines where the value lives after a move. Code may operate only
on values in its custody. `framed_aggregate_sound` lets us check a program
on just its own tree and keep another tree outside its input. The two
trees must be jointly valid at entry. The result and the untouched tree
are jointly valid at exit, and every outside slot is identical.

## Places and partial consumption

[AggregatePlaces.v](AggregatePlaces.v) defines the shape recursively.

```coq
Inductive aggregate (A : Type) :=
| Hole
| Field (item : A)
| Product (first second : aggregate A)
| Variant (tag : nat) (payload : aggregate A).
```

A path starts at the root. Each step selects the left field, the right
field or the payload of a particular active tag. `Hole` means absent.
Even a field with no obligations is present until moved or destroyed.

* `MoveField p q` requires a complete source and a disjoint hole.
  `move_subtree` proves that the source becomes a hole and every nested
  projection at the destination equals its old value under the source.
  Unrelated paths are unchanged. `move_keeps_world` proves equality of
  the entire memory state, including every loan chain.
* `DestroyAt p` takes the remaining leaves of a present subtree in
  left-to-right order and leaves a hole. A partial product can be
  destroyed. A hole cannot be destroyed a second time.
* `ExitFields why out` hands off one complete subtree or nothing.
  Every field outside that result must already have been consumed.
  A partial value cannot escape as a complete one.

[AggregateCheck.v](AggregateCheck.v) erases each bundle to `tt`, keeping
the occupied places and active tags. `check_edit_exact` proves that
checking an edit on this shape gives exactly the shape of the concrete
edit, including rejection. `OnResult` checks both continuations.

## Memory and exit guarantees

[AggregateMemory.v](AggregateMemory.v) flattens the present leaves into
obligations for accounting. Each `OwnWord` must be a live, unborrowed
owner. Each `HoldView` must be the current leaf of its loan chain.
`valid_aggregate` also requires a safe world and distinct allocation
IDs across all obligations. The same numeric loan tag can occur on
different allocations.

Cleanup revokes each view by its actual tag, then frees the owned words
of that bundle. `cleanup_sound` proves these operations succeed and
preserve every slot outside their footprint. `partial_destruction`
proves that every loan in the selected subtree is released and that
a loan in a disjoint field remains current at the same path, even
before the next instruction.

[AggregateExit.v](AggregateExit.v) proves the main statement.

```coq
Theorem aggregate_sound p w x :
  check_fields (skeleton x) p = true -> valid_aggregate w x ->
  forall choices, exists r, run_fields choices w x p = Some r /\ field_balance w x r.
```

The evaluator takes an arbitrary sequence of branch outcomes.
Induction over the program composes each edit's permutation of whole
bundles and concatenates its destruction trace. Replaying that trace
from the initial world yields exactly the reported final world.

* `lifetime_of_field` follows a loan from an initial path. Exactly one
  case holds. The original bundle is destroyed and its loan released,
  or the bundle is returned with the same live loan.
* `consumed_view` proves that release restores the immediate parent
  and the old tag stays unusable in every later machine state.
  `surviving_view` proves the returned loan can still read its word
  and blocks deallocation.
* `every_origin_once` counts each initial allocation ID exactly once
  across destroyed and returned obligations. `account_fields` counts
  only owned words in the allocation ledger. Releasing a view cannot
  discharge ownership of its source. `mixed_aggregate_sound` composes
  this ledger with allocation and consumption during the original call.

## Trace and limits

[AggregateExamples.v](AggregateExamples.v) reuses `submit`. On success
holder 7 gets item 0 with a shared view of word 1. The caller gets a
new receipt 2. The joint example moves the pair, extracts the tagged
item and destroys the residual pair. This frees only receipt 2.

| Next action | Item 0 | Word 1 | Receipt 2 |
|---|---|---|---|
| Return the extracted item | Live | Same view reads 77, owner cannot free | Freed |
| Destroy the item on later failure | Freed | Old view unusable, owner reads 77 | Freed |

A separate proof runs only the caller's cleanup while holder 7 keeps
the item. Other cases destroy the item first, return both obligations
to the caller on allocation failure and distinguish equal loan tags.
Negative cases include a wrong tag, an overwrite, a second destruction,
a partial return and a failure branch that forgets a sibling.
Run `sh proofs/core/verify.sh` with Rocq 9.3.1 to replay the proofs.

This fragment uses finite trees, known active tags, whole words and
explicit cleanup. It assumes authorized custody and type-correct
layouts. It cannot represent shared aliases of one loan, an owner
stored alongside a loan into itself, or separate lifetimes for several
deliveries grouped into one field. The [list proof](list.md) relates
logical fields to typed slots through append, growth and failure.
[Removal and destruction](list-removal.md) reuse the field checker
for each callback. Loop inference for these trees, arbitrary destructor
code, layout validation and compiler correspondence remain open.
