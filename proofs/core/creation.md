# Dynamic allocation and linear ownership

A loop frees the item in local 1 and allocates its replacement. The next
trip may use the same local, the same address and the same source line.
Each success still creates a distinct resource. If the third attempt
fails, the function must account for both earlier successes as well as
its inputs.

The [linear checker](linear.md) already accounts for input words. The
new invariant adds every successful allocation since entry. Here `≡`
means permutation of lists, preserving multiplicity.

```text
At a loop test
  inputs ++ created ≡ destroyed ++ owners in the required locals

At any success or failure exit
  inputs ++ created ≡ destroyed ++ returned or transferred owners
```

Every entry is a concrete allocation ID. The proof also checks that
destroyed IDs stay absent and outgoing packets contain live, initialized
words with no outstanding loans.

## Define the allocation step

[Creation.v](Creation.v) takes an arbitrary proposal function
`allocator := world -> option Z`. An offer may be absent. For an address
`a`, the executable `fits_word` checks positive address, eight-byte
alignment, `a + 8 <= 2^64` and disjointness from every live allocation.
Scanning IDs below `fresh w` suffices because the machine's safety
invariant puts every live ID below that bound. `fits_word_spec` proves
equivalence to the machine's space and alignment conditions.

[Regions.v](Regions.v) gives `TryNew d z yes no` two continuations. The
checker requires a signed 64-bit initializer and an in-scope destination
that is empty or moved on every incoming path.

| Attempt | Machine effect | Control flow |
|---|---|---|
| Valid proposal | Reserve eight bytes under ID `fresh w`, store `z` through owner loan 0, install the owner in `d` | Run `yes` |
| Absent or invalid proposal | Keep the world, registers and counter unchanged | Run `no` |

For safe worlds and valid initializers, `issue_success`, `issue_reads_back`
and `issue_failure` prove the cases. A successful reservation advances
the counter by one, preserves every other slot and reads back the exact
initializer. Only the initialized handle becomes visible to the body.
A failed attempt can recover, continue the loop or leave the function.
The failure of the attempt and the outcome of the function are separate.

## Check both continuations

Work backward from destruction and outgoing packets. If the failure arm
requires the owner locals `R`, the success arm must require exactly
`d :: R` up to permutation. Both lists must be duplicate-free. The
incoming requirements are `R`. Thus a missing use of the new owner,
two uses of it and a failure arm that forgets an existing owner all
prevent certification. [Funding.v](Funding.v) proves that installing the
fresh handle supplies exactly this difference in the concrete inventory.

`Continue` runs a block and reaches the loop test. `Stop` selects a
terminal cleanup and handoff, including from inside the body. `ThenDo`
sequences commands and `Either` branches on a number. Only arms that
reach the test contribute facts there. A terminal region must leave on
every arm. The guard's zero continuation determines the required header
locals. A trip checked with those demands at its end must need the same
locals at its start. Entry must trace the header obligations back to
the input positions.

The automatic loan checker keeps uses from both arms, removing `d` from
the incoming live set of the success arm alone. `future_fixed` and
`future_least` in [Dynamic.v](Dynamic.v) prove the least loop solution.
The existing [finite solver](loops.md) checks forward facts at the test.
The checker schedules the body and exit again at the converged header.

## Reuse a root safely

[Rebinding.v](Rebinding.v) searches the finite pool for a root absent
from every alternative of every tracked local. A possible alias on one
incoming edge suffices to block reuse. If no root is available, the
checker declines certification. This happens before execution and
cannot be handled by the allocation failure arm.

The proof relates each root to a concrete ID and base address through an
injective layout. At success, `rebound` swaps the unused root's old ID
with the fresh ID in the layout and records the offered address. Every
surviving concrete frame has an older ID and a different root.
`bind_fresh_sound` therefore preserves all represented handles and
loans. The next visit may use a different layout witness. The finite
header never needs to enumerate all past allocations.

## Prove exact accounting

**Every syntactic path.** [CreationPaths.v](CreationPaths.v) chooses
either arm of each branch and allocation, with any finite number of
trips. A successful attempt contributes a `Birth d` event each time it
executes. Failure contributes none. The backward calculation `settle`
checks that the suffix requires `d` exactly once before removing that
demand. Other commands use the original linear rules. For an accepted
program and any exit path with events `events` and routes `xs`,
`every_creation_path` proves

```coq
exists zs, settle events (map fst xs) = Some zs /\
           Permutation (seq 0 count) zs.
```

This check is independent of the guard values or allocator that might
realize the path. `constructor_path` covers acyclic bodies.

**Every concrete execution.** In the sequential machine only reservation
advances the counter. [Funding.v](Funding.v) also proves counter
preservation for ordinary commands, inserted loan endings and exit
cleanup. For worlds `w` and `t`, the complete creation history is

```coq
Definition created w t := seq (fresh w) (fresh t - fresh w).
```

A freed allocation remains in that interval. `created_split` divides it
at any intermediate world. `funded_compose` uses this fact to combine
two balances. All input IDs precede the interval, which contains no
duplicates. Consequently `funded_exact` gives both exact membership
and a count of one per ID. Unrelated words in the initial heap cannot
appear in the report.

`dynamic_sound` proves erasure, safe execution and this balance for
every finite observation from ready inputs. Induction on the visit
budget composes one trip with the next or stops immediately at an
early exit. For any completed report `rep`, `every_creation_once` gives

```coq
forall id, fresh w <= id < fresh (final_world rep) ->
  count_occ Nat.eq_dec (dispositions rep) id = 1.
```

`dispositions` concatenates the IDs of successful destroys and the IDs
in outgoing packets. `constructor_sound` gives the acyclic result,
including constructors with no input owners.

## Replay and scope

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. Some executable cases in
[CreationExamples.v](CreationExamples.v) start with IDs 0 and 1.

| Case | Consumed IDs | Remaining owners |
|---|---|---|
| Four trips with a borrowed scratch word at address 48 | 2, 3, 4, 5 | 0 and 1 at the next test |
| Allocation fails after three such trips | 2, 3, 4 | 0 and 1 returned on failure |
| Five replacements at address 32 | 1, 2, 3, 4, 5 | 0 and 6 at the next test |
| One replacement followed by a zero test | 1, 0 | 2 transferred to recipient 7 |

The fragment covers initialized single words and one optional structured
loop. The proposal function depends on the current world. It has no
private allocator state or side effects. Scanning all past IDs specifies
a check, with no performance claim. Pausing does not promise eventual
exit. The [call proof](calls.md) uses these bodies as independently
checked functions. Variable-sized allocations, nested loops, external
recipient behavior and the compiler's translation still need proofs.
