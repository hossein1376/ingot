# Verifying compiler changes

Use the [specification](../README.md) to decide expected behavior.
Start from a concrete program that exercises the rule and a second
case that should invalidate it. Extend the [Rocq model](../../proofs/core/README.md)
when a compiler change needs a new safety argument or an example exposes
a missing distinction.

## What the evidence covers

[Level 2](core.md#what-a-guarantee-covers) relates particular typed bodies
to stated contracts. The proofs rely on the [export boundary](../../proofs/core/replay.md#assumptions-and-limits)
and the modeled library operations. General checker soundness, source
elaboration, unsafe library bodies and native execution remain separate
obligations.

| Change | Evidence to reuse | Boundary to watch |
|---|---|---|
| Bounds-check removal | [Guarded reads](../../proofs/core/replay.md) and [typed graph export](core-export.md) | A structurally valid graph can still return a different value or trap. Validate each deletion against the actual graph. |
| Generic property bounds | [Associated type substitution and compiler comparison](../../proofs/core/projection-bounds.md) | Check declaration identity, implementation selection and normalization independently. A bound on an iterator cannot authorize sending its items. |
| Moves, origins or loans | [Loan model](../../proofs/core/automatic.md) and [receiver reservations](../../proofs/core/borrowing/reservation/README.md#current-comparison) | The compiler comparison covers seven acyclic callers. [Loop tests](../../crates/driver/tests/ownership_loans.rs) exercise back edges separately. |
| Resource transfer and retention | [Owned calls](../../proofs/core/calls.md), [borrowed calls](../../proofs/core/borrowed-calls.md) and [aggregates](../../proofs/core/aggregates.md) | Check each exit, including failed insertion, returned arguments and deferred cleanup. |
| Collection operations | [Dynamic list bounds](../../proofs/core/list-dynamic.md) and [slice operations](../../proofs/core/slice-operations.md) | Relate live slots and loans to raw slice construction, relocation and allocator behavior. |
| Task execution | [Queue ownership, I/O and cancellation](../../proofs/core/scheduler.md), [kernel worker barriers](../../proofs/core/kernel-pool.md) | Identify who may wake, retire and reuse each record and when borrowed buffers become available again. |
| Parallel chunk callbacks | [Shared captures and exclusive writes](../../proofs/core/kernel-pool.md#shared-reads-beside-mutable-chunks) | Check concrete callback effects, capture lifetime and disjointness at each call. Compare the reported route with native dispatch and test reuse after join. |
| Paired iterators | [Remaining pairs and worker access](../../proofs/core/kernel-pool.md#zipping-remaining-items) | Check the shorter remaining count and each source's own chunk boundaries. Test [disjoint regions of one allocation](../../conformance/concurrency/zip_disjoint.ingot) and [overlapping borrows](../../conformance/concurrency/zip_borrow.ingot). |
| Numbered iterators | [Ordinal arithmetic and nested plans](../../proofs/core/kernel-pool.md#numbering-remaining-items) | Check each base against its own remaining count. Exercise [independent offsets](../../conformance/concurrency/enumerate.ingot), [the final legal index](../../conformance/concurrency/zip_linear.ingot) and [retained loans](../../conformance/concurrency/enumerate_borrow.ingot). |
| Fallible traversal | [Admission and error publication](../../proofs/core/kernel-pool.md#fallible-traversal) | Interleave claims, losing errors and payload writes. Check that callbacks finish before return, skipped items stay unconstructed and a fresh batch starts open. Exercise [linear cleanup](../../conformance/concurrency/try_each_linear.ingot) and [error bounds](../../conformance/concurrency/try_each_bounds.ingot). |

## Check a compiler change

From the repository root, compare freshly exported graphs with the
committed snapshots. These tests run without Rocq.

```sh
unset INGOT_BLESS
cargo test --release --locked -p ingot-driver --test core_export --test borrow_export
```

For a change to the modeled rule or exported evidence, also run the
[guarded-read replay](../../proofs/core/replay.md#replay-and-identity) or
[borrow replay](../../proofs/core/borrowing/replay.md). Review graph
differences before regenerating snapshots. Record the source program,
contract, assumptions, operation, source span and verdict. Distinguish an
unsupported graph from a rejected operation.

### Bounds checks

The [driver](../../crates/driver/src/pipeline.rs) retains both `cfgs` and
`removed_cfgs`. Compare the actual successors, storage, slice identity,
signed index, check site and error edges. Preserve the Boolean temporary
in the combined guard when exporting. Replacing it with nested branches
would erase the distinction under review.

| Source | Lowered control flow | T01 before → after phase 10 |
|---|---|---|
| [Combined](../../proofs/core/read_at.ingot) | Two branches join before the final test | 1 → 1 |
| [Split](../../proofs/core/read_split.ingot) | Each comparison branches directly | 1 → 0 |

Both pairs implement the same contract. For a negative control, remove
one guard, change `>=` to `>`, substitute a different slice or insert a
call that invalidates the bound. Replaying old evidence on a changed body
must fail. Keep an unproved optional check. Missing a [required removal](../05-tooling.md#31-cost-reports-and-guaranteed-check-removal)
is a conformance issue.

### Borrow decisions

Compare the operation, affected place, origin set and live holders at
the same program points. Track reservation and activation separately.
In [`push_between`](../../proofs/core/borrowing/reservation/push_between.ingot)
a shared reader supplies the final argument before exclusive activation.
In [`push_through`](../../proofs/core/borrowing/reservation/push_through.ingot)
the reader remains live at activation and blocks the call. Storage
duration alone cannot distinguish the two. Use the [comparison](../../proofs/core/borrowing/reservation/README.md#current-comparison)
and [loop regression](../../conformance/borrows/reservation_loop_growth.ingot)
when changing [§12](../02-memory.md#12-borrows).

## When to change the language

| Finding | Action |
|---|---|
| Compiler disagrees with a clear safety or acceptance rule | Prioritize the soundness risk, minimize the case, add a regression and fix the compiler. |
| A proof rejects a permitted program because the model is restricted | Extend the translation or model. Keep the restriction visible in the coverage report. |
| A rule is ambiguous, or we want to change which programs compile, their effects, traps or guaranteed costs | Write contrasting programs and choose their intended outcomes. Update the relevant specification section and conformance cases before changing behavior. Record the rationale and prove the chosen rule. |
| An optimization is optional and preserves the existing observations | Validate the transformation and update implementation tests. Extend §31 only if every pipeline should guarantee the removal. |

For a proposed language change, first try to express the distinction
with existing rules. For example, contrast a failed `push_or_return`
that returns an item with a call allowed to retain a loan on failure.
For changes to raw pointer provenance, check §15's direct-use rule and
the [runtime's](../../std/sys/rt.ingot) integer round trips against the
allocation model. An inconclusive safety check cannot authorize an access.
