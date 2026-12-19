# Multiple allocations and control-flow joins

Suppose a branch borrows either `a` or `b` into `r`. Both allocations may
issue loan 1. After the branch, reading through `r` is safe. Writing directly
to `b` while the borrow is live fails on the path that borrowed `b`.
The checker must remember both possibilities when it checks the common code.

This experiment uses any finite number of separate, initialized `i64`
allocations. It reuses the [loan machine](loans.md), the [one-word
frame](Frames.v) and the [instruction evaluator](Checker.v). Replay the
proofs with `sh proofs/core/verify.sh` from the repository root.

## Check the continuation once

[JoinFlow.v](JoinFlow.v) represents the example as a sequence. The left
part contains the branch and the right part is the shared continuation.

```text
                load a into condition
                   /            \
           r = borrow a     r = borrow b
                   \            /
                 merge facts for r
                         |
                   load through r
```

For `Seq (Fork x yes no) rest`, analyze both arms from the same input.
If either fails, reject the branch. Otherwise merge the two outputs and
analyze `rest` once. At execution time the evaluator tests the concrete
word, takes just one arm and passes its actual registers and world to
`rest`. It never merges concrete pointers or heaps.

## What crosses an edge

[JoinFacts.v](JoinFacts.v) maps each local to a finite set of alternatives.
Each is `Unavailable`, `Integer` or `Points i p n s`. In the last case,

* `i` is the symbolic root of an input allocation. The execution layout
  assigns distinct roots to distinct slots and supplies each base address.
* `p` is the holder's path of loan IDs and modes. The empty path is the owner.
* `n` and `s` are that allocation's next loan number and active chain. A
  holder's path must be a suffix of the chain on the actual execution.

Each alternative keeps these facts together. A write cannot take an
exclusive mode from one alternative and apply it to a shared reference
from the other. The actual handle contains just one slot, address and
loan ID in the semantic machine.

The join is pointwise set union with duplicates removed. `merge_left` and
`merge_right` prove inclusion of both predecessors. `merge_least` proves
that any summary including both also includes the merge. All three claims
use set membership, so enumeration order is irrelevant.

### Origins

Each non-owner ID on the path contributes a pair `(root, loan ID)`.
An owner has no borrow origins, yet its `Points` fact still identifies the
allocation. The theorem `merged_origins` gives the exact union law

```text
origins(merge(L, R), x) = origins(L, x) ∪ origins(R, x)
```

In the example the result is `{(a, 1), (b, 1)}`. A shared reborrow adds
`(a, 2)` and `(b, 2)` while retaining the possible parents.
`actual_origins` resolves the real handle in the heap and proves that
every non-owner ID on its live path occurs with its root in the static set.

### Moves

The checker projects each set of alternatives onto two bits. Can this
local contain a value? Can it be unavailable? The two bits combine by
logical OR at a join. `merged_moves` proves the equivalent table.

| Left / right | Bottom | Moved | Init | Maybe |
|---|---|---|---|---|
| **Bottom** | Bottom | Moved | Init | Maybe |
| **Moved** | Moved | Moved | Maybe | Maybe |
| **Init** | Init | Maybe | Init | Maybe |
| **Maybe** | Maybe | Maybe | Maybe | Maybe |

`Bottom` has no alternatives and cannot describe a concrete local.
`Moved` includes uninitialized and invalidated bindings. A move transfers
all alternatives to the destination and sets the source to unavailable.
Old bits in a forgotten register grant no authority.

`transfer_states` proves that every accepted operand is `Init` and every
new binding targets a `Moved` local. This version rejects both a read
and a new binding at `Maybe`. A branch that moves an owner out and back
can still merge as `Init`. An assignment through a handle is a memory
write, so it requires an initialized handle with effective exclusive access.

## Updating aliases

[JoinCheck.v](JoinCheck.v) requires every candidate for the selected
operand to authorize the operation. It permits a store through a reference
with two possible roots if both alternatives grant exclusive access.
One shared possibility rules it out.

[JoinEffects.v](JoinEffects.v) updates every potential alias on a borrow
or loan ending. For each possible source, update the facts for the same
root and keep the others unchanged. Union the possible outcomes.
`unique_profile` proves that two actual holders of one allocation agree
on its current chain and counter. `untouched_frame` proves that an edit
on another allocation preserves the frame. These facts justify the update
on whichever path executed.

This fragment takes explicit lifetime operations. `Close` ends the loan
held by a leaf reference and invalidates its aliases. `EndScope` ends all
remaining loans under a specified owner, innermost first. The number of
endings can differ on the two incoming paths. `Destroy` requires the owner
with an empty loan chain. These are Core operations for the proof. They
introduce no new Ingot syntax or native runtime metadata requirements.

## Authorization theorem

From [JoinFlow.v](JoinFlow.v),

```coq
Theorem after_join_sound L R p H :
  analyze (merge L R) p = Some H ->
  forall D w r, models D L w r \/ models D R w r ->
  exists t v, run_flow w r p = Some (t,v) /\ steps w t /\ models D H t v.
```

`models` requires a safe world and a matching alternative for each local.
From either incoming state, `weaken` preserves those witnesses in the
merged summary. `transfer_sound` proves that an accepted command succeeds
in the independent evaluator, takes permitted memory steps and preserves
the relation. `flow_sound` composes that result for arbitrary finite
sequences and nested branches. Consequently the theorem applies to the
entire suffix. `operation_after_join` specializes it to one operation.
`multi_sound` establishes the result starting from owner inputs.

## Checks and limits

[JoinExamples.v](JoinExamples.v) constructs a safe two-allocation input.
The left path reads zero from the first word. The right path reads 77 from
the second. Both executions free both allocations. In `omitted_predecessor`,
checking only the left arm would allow a write to the second word. The
merged analysis rejects it and the independent evaluator confirms the
access fails on the right path.

The join preserves alternatives within each local and can lose correlations
between locals. This can reject a safe program, especially after an operation
with more than one potential target. The proof establishes soundness.
It makes no completeness or performance claim.

The [loop checker](loops.md) uses this acyclic language for a loop body
and its exit continuation. It gives live loans finite names and checks the
back edge against an inferred invariant. The [automatic checker](automatic.md)
uses backward liveness to insert loan endings on each incoming edge. These
checkers accept open fragments, so success does not imply that every input
is freed at exit. The [linear checker](linear.md) adds a separate proof
that each input is destroyed, returned or transferred exactly once.
Partial moves and validation of the Rust checker remain open.
