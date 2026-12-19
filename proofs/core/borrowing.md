# Borrow checking one owned word

The [loan machine](loans.md) accepts or denies an operation given an
allocation ID and a loan ID. How does a program get the right IDs, and
when can it safely end a loan? This experiment answers both questions for
an executable Core fragment. Run `sh proofs/core/verify.sh` from the repository
root with Rocq 9.3.1 and its standard library.

## The claim

A function begins with local 0 owning one initialized, aligned `i64`. It may
move that owner, borrow and reborrow the word, copy shared views, load, store
and branch on an integer. Every exit names the owner to consume. The input
word, address, allocation ID and surrounding safe heap may vary.

The checker produces a schedule with a count of loans to end before each
instruction, test or exit. The theorem in [Bodies.v](Bodies.v) quantifies
over **every body this checker accepts**.

```coq
Theorem checker_sound b q :
  check b = Some q ->
  erase q = b /\
  forall w k a, frame w k a 1%nat [] ->
  exists t, evaluate k w (entry_values k a) q = Some t /\
            steps w t /\ safe t /\ slots t k = None.
```

* Erasing the end counts recovers the exact input body. The checker cannot
  make a rejected operation safe by deleting it or changing its operands.
* Evaluation succeeds. An unavailable local, a denied read, a failed loan
  ending, an unauthorized store or an invalid free would produce `None`.
* The final world is reachable by legal memory steps, remains safe and no
  longer contains the owned allocation. The syntax is finite, so the
  theorem also establishes termination for this fragment.

`initialize_frame` constructs the entry state by reserving eight bytes at
any legal aligned placement and storing an arbitrary signed 64-bit value.
There is no assumption that the program's subsequent operations succeed.

## Two views of a local

[CoreValues.v](CoreValues.v) defines a place as `Local x` or `Through x`.
The former denotes the register holding a value. The latter denotes the
word reached by the handle in that register.

| Static shape | Concrete value | Origins |
|---|---|---|
| `Scalar` | `Number z` with `i64 z` | Empty |
| `View []` | `Handle k a 0`, the owner | Empty |
| `View p` with nonempty path | `Handle k a (key p)` | All loan IDs on `p`, newest first |

The checker uses local names, shapes and a symbolic chain of (ID, mode)
pairs. A fresh counter begins at one. No source instruction can specify a
loan ID, an allocation ID or an address. A literal equal to an address is
still a number. The evaluator takes the handle from a register. A new loan's
ID comes from the allocation's actual counter. The two counters agree by
induction over successful operations.

The relation `matches` has three parts.

1. [Frames.v](Frames.v) relates the symbolic chain to one allocation in the
   world. Its loan table contains the corresponding child, parent and owner
   entries. Its bytes encode some `i64` whose value the checker need never know.
2. Every tracked view is a suffix of that chain. An exclusive path has at
   most one tracked holder. `exclusive_unique` also proves uniqueness by
   concrete tag, including the owner's tag zero.
3. Every tracked local has a concrete value of the right shape.
   `origin_coverage` looks up the actual loan in the heap and proves its ID
   followed by its ancestors equals the static origins followed by zero.
   This gives exact origin coverage for this fragment.

A dead register may retain old bits. The checker forgets its binding, so
access requires a new definition. The owner stays tracked until it is
moved or consumed, even when the program omits any further use of it.

## Instruction rules

[Checker.v](Checker.v) defines the static transfer `check_op` separately
from `eval_op`. The checker never calls the memory machine. A binding
requires an unoccupied destination after dead bindings have been forgotten.

| Instruction | Static condition and transfer |
|---|---|
| `Literal d z` | Check the signed range and give `d` scalar shape. |
| `Move d (Local x)` | Require an available, usable value. Transfer its shape and origins to `d` and clear `x`. Moving through a dereference is excluded. |
| `Copy d (Local x)` | Copy a scalar or shared view. Both holders of a shared view keep the same origins. |
| `Copy d (Through x)` | Load a word through a shared view or the current exclusive leaf. The result is a scalar. |
| `Borrow d m (Through x)` | Require the current leaf. A shared parent may only lend shared. Extend the chain and the child's origins with the next ID. |
| `Assign (Through y) x` | Require a scalar source and the current exclusive leaf as destination. |
| `Finish x` | Require the owner in `x` and no remaining loans. Free at the address carried by the handle. |

`instruction_sound` proves progress and preservation together. For every
matching input, a successful static transfer implies a successful evaluation
and a successor that matches the new static context. The proof uses
`frame_read`, `frame_store` and `frame_lend` to establish authorization
before applying the memory machine's preservation results.

## When a loan ends

[Liveness.v](Liveness.v) computes the locals needed before each point.

```text
needed(Finish x)     = {x}
needed(Do i rest)    = uses(i) ∪ (needed(rest) − defines(i))
needed(IfZero x l r) = {x} ∪ needed(l) ∪ needed(r)
live(G, b)           = union of origins(G[x]) for x in needed(b)
```

`needed_exact` proves agreement with an independent path definition of
use before redefinition. Both syntactic successors count, even when a
constant would decide the branch. A child carries all its ancestor IDs,
so it keeps the parent alive even if no later instruction names the parent.

The checker removes dead loans from the newest end of the chain.
`trim_exact` proves that the remaining IDs are exactly the live origins.
`prepare_sound` proves the evaluator can execute the indicated number of
actual `EndLoan` operations and still match the retained context.
The proof then checks each successor independently. Each arm can end loans
at different points.

### An alias changes the last use

The following is Core pseudocode for `good_alias` in
[CheckerExamples.v](CheckerExamples.v).

```text
1 = borrow shared through 0
2 = copy local 1
3 = literal 5
4 = load through 2
    end one loan              # inserted by the checker
    store local 3 through 0
    finish 0
```

The loan survives the last use of local 1 because local 2 carries it.
Swapping the load and store gives `bad_alias`, which the checker rejects.
The negative control `missing_end_faults` keeps the original instruction
order and delays the inferred end until exit. The independent evaluator
then fails at the store. Other examples cover moved owners, suspended
parents, shared upgrades, invalid handles and branch-specific endings.

## Scope and next proof

This is a soundness result for the Rocq checker. It covers a restricted
form of [Ingot's checker invariants](../../docs/impl/checker.md), including
origin coverage, exclusive use, move restrictions and consumption of one
owner. It does not prove completeness. The loan machine admits sibling
loans, while this checker creates only nested reborrows and shared copies.

The body is a finite tree. There are no joins, loops, calls, partial moves,
stored references, indexed places, raw pointers, tasks or exceptions.
The earlier [slice theorem](README.md) uses the same memory model in a
separate evaluator. No part of this result verifies the Rust checker,
source lowering or native code.

The [multi-allocation checker](joins.md) covers a join where a local can
hold a borrow of either of two allocations. Its merged state covers both
possibilities and blocks a read if either path moved the value. That
fragment uses explicit loan endings. The [automatic checker](automatic.md)
extends last-use inference to multiple roots, joins and a structured loop.
