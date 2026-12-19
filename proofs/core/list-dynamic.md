# Dynamic list lengths and runtime indices

**A valid index can survive a change of allocation. A reference into
the old buffer cannot.** Conversely, popping the last element keeps
the allocation and can invalidate an index. The checker needs separate
answers to two questions at each access.

1. Does the current loan tree authorize this operation?
2. Is the requested position inside the current list or view?

Consider [`growth_loop`](DynExamples.v). Its cursor is a signed input.
The loop tests the cursor against the current length, borrows that
element, attempts a push, writes at the same index and increments it.
The borrow has no later use, so the scheduler can revoke it before
the push. An alias used on the next trip would prevent the push.

Start with one element, capacity one and cursor zero. The two retained
loans in the example belong to the original element and the argument
of the push. They are independent of the temporary receiver loan.

| Push outcome | Live length | Buffer identity | Index zero | Next test at one |
|---|---:|---:|---|---|
| Growth in place | 2 | 2 | In range | Enter |
| Relocation | 2 | 3 | In range | Enter |
| Allocation failure | 1 | 2 | In range | Exit |

The temporary handle expires in all three cases. Relocation retires
buffer 2 and leaves both retained loans usable. Failure returns the
argument intact. The next iteration after relocation issues a fresh
handle into buffer 3.

## Runtime state and bounds

[`running`](DynStep.v) carries the world, typed vector, receiver book,
local bindings and cursor `i`. The [list representation](list.md)
relates the vector to a sequence `xs`. Its initialized prefix has
`used = length xs` slots, with `used <= room_for`. Spare capacity never
justifies access. A resolved view records the backing allocation,
first slot and slot count. For a nested view the bounds are relative
to that view, even when the cursor is valid for the entire list.

[`legal_bounds`](DynGraph.v) gives the two tests. Comparisons use
mathematical integers before any conversion to a natural slot number.

| Operation | Required inequality |
|---|---|
| Element borrow, owner write, indexed removal | `0 <= i < used` |
| Read or write through a view | `0 <= i < slot_count` |
| Reborrow the half-open range `[i,j)` | `0 <= i <= j <= slot_count` |

An invalid request produces `BoundsTrap` with the original signed
operands and the relevant current length. The guard runs before the
typed operation. A failed permission check or an unavailable local
would instead make evaluation stuck. [`fault_sound`](DynStep.v)
rules out misreporting a missing view as a zero-length bounds failure.
An empty slice at the end is valid and has no readable index.

[`dynamic_slot`](DynAccess.v) proves that a resolved, in-range read
accesses exactly `xs[first_slot + i]`. The slot lies in the live prefix
of the current allocation. For a backed vector, the entire slot fits
and its address is aligned. A valid access without backing storage
requires zero stride.

## What the solver remembers

[`infer_dynamic p`](DynInference.v) takes only the finite graph.
An alternative contains the program point, the ordered permission
summary from the [fixed-length solver](list-inference.md) and one bit.
The bit means

```coq
Definition evidence bit (i : Z) len :=
  bit = true -> (0 <= i < Z.of_nat len)%Z.
```

False means unknown. Concrete windows, lengths, allocation identities,
tags and cursor values stay in the runtime state. The permission pass
models each view with width one and projects scalar and slice operations
to position zero and range `[0,1)`. This lets it reuse the existing
mode, alias, suspension and liveness checks. The projected operations
never read memory. [`lift_indexed`](DynAccess.v) proves that a permitted
operation passing its real guard has a transfer at the actual widths
whose projection agrees with the inferred result. This includes
concrete windows of length zero.

| Edge after a successful step | Evidence for the next point |
|---|---|
| `TestIndex` | True on the in-range edge, unknown on the other |
| `Element` or `StoreAt` | True |
| `AppendOne` | Preserve, including failure and relocation |
| `PopLast` or `RemoveAt` | Forget, including empty pop |
| `LoadIndex` or `NextIndex` | Forget |
| Other view operations or `SkipIndex` | Preserve |

`LoadIndex` reads a new signed operand. `NextIndex` requires evidence
on every incoming alternative. [`successor_safe`](DynMutation.v) proves
that increment cannot overflow since the cursor is in range and the
layout bounds capacity by `2^62`, including zero-sized elements.

Every discovered point projects to a reachable point of the previous
finite solver. The bit at most doubles that bound. `dynamic_terminates`
rules out worklist exhaustion. `dynamic_least` proves minimality among
closed tables for these rules. The analysis follows both test branches
and all listed successors, so conservative rejection is possible.

At a join, `proven_at` requires every alternative to carry the fact.
[`guard_refines`](DynInference.v) proves equality of the optimized
and ordinary fault results on represented states. Only the outer guard
for a full-list scalar access can be skipped. Typed operations keep
their own checks. A successful full-list check gives no permission to
skip a relative guard, as `relative_bounds` demonstrates.

## Preservation across iterations

[`advance_node`](DynPaths.v) first runs [last-use cleanup](list-reborrowing.md)
on the actual bindings. It checks bounds and then executes the operation.
The postcondition of [`perform_sound`](DynSound.v) includes the new
representation, exact loan summary before width erasure, cursor range,
evidence for the selected edge and the operation's effect.

* In-place edits preserve the header and element claims. Reads and
  writes use the existing typed access rules.
* `push_post` accounts for the chosen allocation, retired buffer,
  ordered items and any argument returned on failure. `push_length`
  proves that success adds one and failure leaves the length unchanged.
* `take_progress` covers pop, ordered removal and swap removal.
  Extraction returns the complete item, decreases length by one and
  preserves the reservation. Empty pop leaves the list untouched.

[`dynamic_paths`](DynPaths.v) starts from successful inference, a valid
list with an idle receiver, empty locals and a signed cursor. After
any finite prefix of successful transitions, the current point has
an inferred alternative. For every admissible input the next step
either reports the exact bounds violation or produces a valid result
and establishes the invariant for every possible successor. Every
successful result supports return cleanup. `no_revival` proves that
any handle held before a structural operation fails both lookup and
release after any further finite prefix, even if a later buffer reuses
an address.

[`shrink_to_cursor`](DynExamples.v) constructs a path for arbitrary
starting contents and a nonnegative signed cursor. While the cursor
is in range, the program pops one item and tests again. The exit
length is exactly `min(initial length, cursor)`. This loop terminates.
The general safety theorem allows loops that run forever.

## Scope and replay

The graph models one receiver, one signed 64-bit cursor and a supplied
signed upper endpoint. It assumes complete successors, stable local
names on edges, a fresh receiver identity and no escaping view locals.
It conservatively requires an idle receiver for `TestIndex` as well as
structural changes. Only push needs an input element. It requires
joint ownership of the current contents and that argument.
`empty_uninhabited` runs a test and an empty pop even when the element
type has no inhabitants. The caller receives extracted elements and
failed arguments as events and remains responsible for their disposal.
The environment can propose a placement or decline allocation. Core
checks the proposal. Edits must preserve each element's aggregate
obligations.

These are typed Core proofs. Multiple independent indices and lists,
arithmetic beyond checked increment, calls that retain views, byte-level
slot lowering and the bootstrap compiler remain outside this proof.
Run `sh proofs/core/verify.sh` with Rocq 9.3.1 to replay the proofs,
executable examples and kernel audit.
