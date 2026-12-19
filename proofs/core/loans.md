# Deriving access from loans

The [slice proof](README.md) assumes that a caller has a readable interval.
Where does that permission come from, and when does it disappear? The
[sequential machine](Machine.v) answers those questions for a set of
allocations, nested loans and aligned `i64` accesses. Replay all the proofs
with `sh proofs/core/verify.sh` from the repository root.

## One allocation, two kinds of identity

An allocation ID identifies a storage lifetime. Each allocation has a tree of
loans with its own fresh counter. The pair `(allocation ID, loan ID)` identifies
the authority presented by a reference. Both counters grow monotonically.
An offset changes only the address. Numeric address reuse cannot restore
either an old allocation or a loan on it.

In [Loans.v](Loans.v) each loan records its ID, its ancestors from parent to
root, and a grant `[lo, hi)` with mode `Shared` or `Exclusive`. The root is
the owner, ID zero, with the whole allocation exclusive. The tree is stored
as a list so that lookup, ancestry and overlap checks are executable.

The invariant `sound_book` requires a unique loan per ID, IDs below the next
counter, older ancestors, a live parent with the recorded path and sufficient
authority, nonempty intervals inside the allocation and compatible loans
on separate branches. Compatibility means disjoint intervals or two shared
loans. Ancestor IDs strictly decrease, so a parent chain cannot cycle.

**Effective access** is computed afresh by `effective`. A missing ID has no
grant. Shared loans stay readable while reborrowed. An exclusive loan
supplies its grant only while it has no descendants. The theorem
`effective_coherent` proves that the resulting grants satisfy the original
[block invariant](Storage.v). Its proof handles the subtle case of an
exclusive descendant. Every ancestor of that descendant must also be
exclusive and therefore suspended.

This first model suspends the entire exclusive parent even when a child
borrows just one word. To use another part, issue a disjoint sibling.
Preserving several directly usable intervals for one parent would require
a richer grant representation.

## Transitions

The allocator chooses a positive, nonoverlapping interval that fits in the
address space. `reserve` fills it with uninitialized cells. Only a transition
with a proof of `space` counts as a successful allocation. For an existing
allocation, `perform w k u op` returns the successor world or `None` if the
operation is denied. A denial signals an unmet safety obligation. In
particular it cannot implement a typed failure or a T01 bounds trap.

The [list model](list.md) also uses `extend_step`. This enlarges a
reservation in place only if the enlarged interval fits alongside
every other live allocation. The byte layer must still be blank with
its initial owner-only ledger. The ID and address stay fixed. This
restriction prevents a resize from erasing a loan or resetting the
counter of an allocation that issued one. The list separately proves
preservation of its typed slots.

| Operation | Required evidence or check | Effect |
|---|---|---|
| `Lend g` | The parent exists, the requested interval fits, the mode does not increase authority and all non-ancestors are compatible | Issue the next loan ID with the parent added to its path |
| `EndLoan` | The ID denotes a live, non-owner leaf | Remove just that leaf and keep the counter unchanged |
| `Store a v` | The effective grant is exclusive and covers all eight aligned bytes, the extent is in bounds and `v` fits `i64` | Replace exactly eight cells with the little-endian encoding of `v` |
| `Free a` | The ID is the owner, the address equals the allocation base and no other loan lives | Remove the complete allocation and its tree without recycling the allocation ID |

Ending a loan requires its children to end first. Siblings may end in either
order. The last child's removal restores its exclusive parent's permission.
The bytes retain any writes made by the child.

**Why check suspended loans?** Suppose an exclusive child holds the first
word and lends it shared to a grandchild. A second shared loan directly
from the root would agree with the visible reader. When the grandchild
ends, the exclusive child would resume in conflict with that second reader.
`fits` checks the reserved intervals of all non-ancestors and rejects the
second loan. The example `suspended_ancestor_still_protected` exercises this.

## What Rocq proves

`safe` requires fresh allocation IDs, bounded and disjoint storage, and a
sound loan tree on every live allocation. `snapshot` projects each allocation
to its bytes and effective grants for use by the existing slice evaluator.

```coq
Theorem steps_safe w w' : safe w -> steps w w' -> safe w'.
Proof. intros H R. induction R; eauto using reserve_safe, perform_safe, extend_safe. Qed.

Corollary reachable_well_formed w :
  steps vacant w -> well_formed (snapshot w).
Proof. intro H. apply snapshot_safe. exact (steps_safe _ _ vacant_safe H). Qed.
```

The induction uses local preservation proofs. Delegation checks the new
loan against all existing loans. Removing a leaf cannot orphan a descendant.
An authorized [write](Mutation.v) keeps the allocation's extent and tree.
Freeing removes a slot, so the remaining blocks stay disjoint. These facts
also hold at every intermediate state of a successful trace.

| Theorems | Additional guarantee |
|---|---|
| `can_delegate`, `issued_grant` | Every valid subgrant of an effective grant can be issued, and the child receives exactly that grant. |
| `exclusive_suspended`, `parent_resumes` | Lending suspends an exclusive parent. Ending its last descendant restores the grant. |
| `read_authority`, `store_authority`, `store_reads_back` | A successful read has a live grant and eight initialized bytes. A store requires an exclusive leaf and reading it back gives the written value. |
| `revoked_forever`, `free_forever` | No subsequent sequence of allocations, loans, stores, revocations or frees can restore a revoked ID or refill a retired slot. |
| `invalid_no_read`, `invalid_no_operation` | A dead allocation or expired loan can authorize neither a read nor any state change. |

### Connecting back to `read_at`

[LoanViews.v](LoanViews.v) proves three results using the original
`represents` predicate. The first result constructs a successor world,
so success of the reborrow is itself part of the conclusion.

1. `borrow_subslice` starts with a view of `prefix ++ xs ++ suffix`. For
   nonempty `xs` it can issue a shared child covering exactly those bytes
   and establish a view of `xs` under the new loan. An empty slice already
   needs no backing storage.
2. `store_updates_view` proves that writing `v` through the same loan at the
   position of `old` changes the logical list from `prefix ++ old :: suffix`
   to `prefix ++ v :: suffix`. The existing `read_at_refines` theorem now
   applies to the updated list.
3. `store_preserves_view` and `read_at_after_store` prove that a represented
   view through another loan or allocation keeps its contents and result.
   The same holds for a disjoint view through the writer's own loan.
   Merely keeping an allocation live is insufficient once writes are legal.

[LoanExamples.v](LoanExamples.v) starts at an empty heap, initializes two
words to 24 and 42, splits them into exclusive siblings, then reborrows the
first word through two shared loans. Writing −7 to the second word leaves
both readers observing 24. Once they end, the first sibling writes 99.
The owner gets back `[99, -7]`. A fresh shared loan reads −7 through
`read_at`. After free and reuse, the same address yields 77 through the new
allocation and fails through the original one.

## Proof boundary

The theorems cover successful transitions and characterize denied accesses.
They assume that the executing value presents its actual allocation and loan
IDs. The IDs are logical names, and a Rocq client can construct a number or
call a low-level helper directly. Only the `steps` relation defines allowed
histories. The [borrow checker proof](borrowing.md) discharges the handle
and authorization obligations for a single owned word, nested reborrows
and finite branches.

The machine covers positive-size allocations and plain sequential `i64`
storage. General control-flow analysis, two-phase activation, implicit raw
pointer invalidation, ownership of stored pointers, destructors, interior
mutability, concurrency and native code remain outside this result. See the
[design record](../../docs/impl/core.md) for the next obligations.
