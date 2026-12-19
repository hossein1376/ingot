# Linear ownership at exits

Suppose a function owns a flag and an item. On success it frees the flag
and transfers the item to recipient 17. On failure it frees the flag and
returns the item to the caller. Omitting the return can leave every
memory access legal and still lose the item. The linear checker rejects
that function, even for inputs that always succeed.

The checker establishes two claims. Every syntactic exit path accounts
for each input owner once. Every concrete exit has a record of exactly
which allocations were freed and which live owners left the invocation.

## State the exit contract

[LinearExit.v](LinearExit.v) defines a tree of terminal continuations.
`Select` tests a numeric local and chooses one arm. `Leave` names an
outcome, a block of final commands and an ordered list of handoffs.
Here is the terminal tree from [LinearExamples.v](LinearExamples.v).
Local 2 holds the original flag value.

```coq
Select 2
  (Leave Success (One (Destroy 0)) [(1, TransferTo 17)])
  (Leave Failure (Seq (move_to 4 1) (One (Destroy 0))) [(4, Caller)])
```

| Disposition | What happens | Evidence at exit |
|---|---|---|
| Consume | `Destroy x` performs `Free` through the owner | The allocation is absent and stays absent through later machine steps. |
| Return | An owner goes to `Caller` | The packet carries the allocation ID and base address of a live unborrowed word. |
| Transfer | An owner goes to `TransferTo target` | The packet identifies the recipient and carries the same ownership guarantee. |

The sender's registers disappear from a completed report. Two packets
may go to the same recipient if they contain different owners. A local
move inside the function changes where the obligation resides. Ending a
loan restores authority and leaves the ownership obligation intact.

## Trace obligations backward

[Obligations.v](Obligations.v) starts each leaf with one requirement per
outgoing local. It checks for duplicates before tracing backward through
the cleanup and the rest of the function. Let `R` be the local names that
must hold owners after a command.

| Command | Required before | Reject when |
|---|---|---|
| `Destroy x` | Add `x` to `R` | `x` is already required afterward. |
| Move `x` into `d` | Replace the demand for `d` with a demand for `x` | The emptied source `x` is required afterward. |
| Literal, copy, load or borrow into `d` | Keep `R` | The new value in `d` must supply ownership. |
| Store, close or end scope | Keep `R` | The separate access check can still reject the operation. |

At a fork both arms must require the same incoming owner locals, up to
order. For the example, the failure arm traces local 4 back to local 1.
Both arms require exactly locals 0 and 1. A union would hide a missing
obligation on one arm. After processing the entire program, the
requirements must be a permutation of the input positions.

[LinearLoop.v](LinearLoop.v) derives the required header locals from the
exit continuation. Tracing the body backward from that header must restore
the same requirements. The identity of the owner in each local can change.
A swap through a temporary satisfies the equation. Consuming an input
on each trip cannot satisfy it in this fragment, which has no instruction
that creates new owners.

The [automatic loan checker](automatic.md) separately checks moves,
initialization and access. The terminal tree contributes to the backward
live set, so a use in a failure arm can keep a loan alive across the loop.
Each terminal block gets its own inferred endings. All alternatives of
each outgoing local must describe an owner with an empty loan chain.

## Prove every path and every execution

**Syntactic paths.** [LinearPaths.v](LinearPaths.v) selects either arm of
each branch and any finite sequence of loop trips. The choices need no
assumptions about guard values. For a path with commands `cmds` and
outgoing routes `xs`, `every_path_linear` proves

```coq
exists zs, trace_back cmds (map fst xs) = Some zs /\
           Permutation (seq 0 count) zs.
```

The path calculation visits individual commands. Each destruction adds
one demand and each handoff starts with one. Renaming preserves their
multiplicity. The permutation therefore rules out both losing an input
and accounting for one twice. `direct_path_linear` handles acyclic bodies.

**Concrete execution.** [Receipts.v](Receipts.v) projects an inventory
from actual owner handles in the required registers. It records the
allocation ID used at each successful `Destroy`. Inferred loan endings
leave the register inventory unchanged. The compositional invariant is

```text
incoming owner IDs ≡ destroyed IDs ++ remaining owner IDs
```

Here `≡` means permutation, preserving multiplicities. At a loop pause the
remaining owners are in the header locals. At completion the outgoing
packets replace those locals. Returning two copies of one ID in place of
two different IDs would violate the invariant even though the counts
of packets match.

[Linear.v](Linear.v) combines these checks. `linear_sound` proves that
erasure recovers the original program and every finite observation
succeeds from initialized owner inputs. For every completed report,
`every_exit_exactly_once` proves

* Each input allocation ID occurs exactly once across the consumed IDs
  and outgoing packets. No other ID occurs.
* Every consumed allocation is absent from the final world.
* Every returned or transferred allocation has a live, initialized
  one-word frame with no outstanding loans.

The input layout supplies distinct allocation IDs. Other allocations
in the surrounding safe heap incur no obligations for this invocation.
`direct_sound` establishes the corresponding result without a loop.

## Replay and limits

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. The executable examples
include a leak confined to the failure path, a double handoff, swapping
owners across a back edge, returning after a move, and handing off an
owner after its last shared alias dies.

This proof covers owned input words, acyclic branches, an optional
structured loop and terminal success or failure paths. At a pause the
function still owns its remaining resources. The proof makes no termination
claim. The [allocation proof](creation.md) extends the checker to fresh
words and early returns inside the loop. Recipient behavior, partial
moves, general control-flow graphs and correspondence to the Rust
compiler need separate proofs.
