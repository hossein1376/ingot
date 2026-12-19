# Ownership contracts across calls

A caller owns an item and a second word it wants to keep. It moves the
item into `submit`, which tries to allocate a receipt. On success,
`submit` transfers the item to recipient 7 and returns the receipt. On
failure it gives the item back. The caller can check both continuations
using the public contract of `submit`.

[CallExamples.v](CallExamples.v) proves two guarantees for this program.

* The ownership checker establishes that every input and every new
  allocation is consumed or handed off exactly once at exit.
* A separate postcondition establishes that failure returns **the same
  item** and preserves the whole input world. A function that destroys
  an item and returns a replacement could satisfy the first guarantee.

## Declare the boundary

[Contracts.v](Contracts.v) defines a calling convention for owned words.
`Contract n ok err` takes `n` owners and specifies the ordered destinations
on success and failure. Each destination is either `Caller` or
`TransferTo target`. An outcome declared `None` is forbidden. An outcome
declared `Some []` is permitted and has no outgoing owners.

```coq
Definition submit_sig :=
  Contract 1 (Some [Caller; TransferTo 7]) (Some [Caller]).
```

A valid invocation starts in a safe world. It supplies the declared
number of distinct, initialized owner handles with no outstanding loans.
A completed report gives the outcome, final world, consumed IDs and
outgoing packets. A packet includes the receiver, allocation ID and
base address. Ownership moves across the boundary. The receiver starts
with its own registers. At the outermost entry the environment must
supply the right to move each argument. Inside a composition the proof
derives this right from the preceding handoff and saved owners.

`implements c f` quantifies over every valid invocation, allocator
proposal function and finite loop observation budget. The procedure must
produce an answer satisfying `respects`. Three obligations matter.

| Obligation | What the implementation proves |
|---|---|
| `bill` | The machine takes legal steps. Consumed IDs stay absent. Input IDs plus all IDs created during execution form a permutation of consumed and remaining IDs. |
| `separate` | Every slot older than the entry allocation counter and outside the argument IDs has exactly its original contents, including the loan ledger. |
| `results` | Every completed exit has its declared destinations in order. Every packet carries a live, initialized, unborrowed owner. |

`Waiting` records a finite observation of a suspended computation.
It carries the current world, destruction history and remaining IDs.
`Finished` carries a success or failure report. An evaluator result of
`None` means execution got stuck. The implementation theorem rules this
out on valid inputs.

## Check a function independently

[Procedures.v](Procedures.v) checks acyclic functions with
`check_straight` and functions containing a structured loop with
`check_procedure`. Both use the [allocation checker](creation.md) and
inspect the destinations of every exit, including early exits. The
theorems `straight_checked` and `procedure_checked` derive `implements`
from successful checks. Two additional facts make reuse possible.

**Loan history survives a call.** A returned owner may have issued and
ended loans. [CallInputs.v](CallInputs.v) constructs an injective layout
from the received packets and recovers each real next-loan counter from
the heap. `arguments_ready` shows that the existing finite entry facts
represent these owners. The abstract empty chain has the same shape for
all counters. The machine keeps the original counter, so issuing another
loan never revives an old tag.

**The caller can retain other owners.** Exact accounting alone would
allow a callee to overwrite an unrelated word without changing any
counts. [Isolation.v](Isolation.v) proves that an old ID absent from
the initial registers cannot become a handle in the callee. Instructions
can propagate handles and allocation can supply a fresh ID. Neither can
manufacture that old ID. The proof covers inserted loan endings,
allocation, loop visits and terminal cleanup. The caller can therefore
rely on the original bytes and permissions of the owners it kept.
The allocator may inspect the current world when proposing addresses,
so this guarantee concerns preservation and makes no secrecy claim.

## Check a call and its continuations

[Calls.v](Calls.v) represents a call as `invoke n f next`. The first
`n` owners move to `f`. The caller keeps the suffix. The callee's
outcome chooses exactly one continuation, which can itself make a call.

For each possible outcome of the callee, `linkable` checks two equations.
The second holds for each possible outcome of that continuation.

```text
continuation arity = number of Caller packets + number of saved owners
outer destinations = continuation destinations ++ callee's external destinations
```

The outer signature must also provide enough inputs for the call.
`invoke_sound` gives the composition rule.

```coq
linkable outer sub branches = true ->
implements sub f ->
handlers sub branches next ->
implements outer (invoke (arity sub) f next).
```

`handlers` requires an implementation proof for every continuation the
callee's contract permits. The linker compares signatures. The theorem
also requires the component proofs, so an unchecked declaration cannot
justify a call. Any implementation meeting the same contract can be
substituted in this rule.

[CallFrames.v](CallFrames.v) proves the ownership argument. Let `A` be
the arguments, `K` the saved owners, `R` the returns and `T` the external
transfers. The two components establish the following balances, where
`≡` denotes permutation.

```text
A ++ created₁      ≡ destroyed₁ ++ R ++ T
R ++ K ++ created₂ ≡ destroyed₂ ++ outgoing₂
```

The callee's frame condition preserves `K`. The first balance and
freshness prove that `R ++ K` contains distinct live owners, so it is
a valid argument list for the continuation. The continuation's frame
condition then preserves `T`. Combining the two balances gives

```text
A ++ K ++ created₁ ++ created₂
  ≡ destroyed₁ ++ destroyed₂ ++ outgoing₂ ++ T
```

The internal returns disappear from the outer accounting. The two
creation intervals are consecutive. `call_exit_once` proves exact
multiplicity for each ID, including allocations that never crossed the
call boundary. The order of the final packet list is a reporting
convention. Transfers already made survive a later failure.

When the callee pauses, the caller's saved owners remain pending and
neither continuation runs. If the continuation pauses, pending IDs
include the earlier external transfers. `observation_once` covers
both cases. Each invoked body receives the same observation budget.

## Prove which owner comes back

[CallRules.v](CallRules.v) defines a postcondition as a relation from the
entry world, actual input packets and final report to a proposition.
`specifies c f P` adds that relation to the basic implementation proof.
`call_rule` composes the callee's relation with the selected continuation's
relation using the actual intermediate world and packets. `weaken_post`
allows the caller to expose a simpler public guarantee.

For `client_exact`, the caller keeps the second owner across the call.
The proof uses `submit_exact` and `handle_exact` independently.

| Outcome | Callee | Caller continuation | Final report |
|---|---|---|---|
| Success | Return a fresh receipt and transfer the item to 7 | Destroy the saved owner and return the receipt | Saved owner consumed, receipt returned, original item transferred |
| Failure | Return the item and preserve the world | Return both owners | Both original IDs and addresses returned, world unchanged |

Rollback is specific to this example. In `failure_after_transfer`, an
outer function destroys the receipt and fails after a successful call.
The item remains transferred to 7.

## Replay and limits

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. The examples also check
a looping callee that fails after three allocations, repeated borrowing
across calls, missing failure arguments, incorrect recipients and an
attempt to use a transferred owner again.

The model covers finite compositions of synchronous calls with
whole-word owner arguments. Calls connect checked bodies through
continuations. They cannot yet occur as instructions inside a loop.
The proof makes no termination claim. The [borrowing rule](borrowed-calls.md)
adds borrowed arguments and checks the destination of each escaping
loan. Recursion, partial moves, arbitrary external recipient execution,
foreign implementations and correspondence with the Rust compiler remain open.
