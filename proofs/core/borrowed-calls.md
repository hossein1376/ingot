# Borrowing across calls

Suppose a function takes a shared view of a word and an exclusive view
of a second word. Success keeps the shared view for holder 7 and gives
the exclusive view back to the caller. Failure gives the shared view
back and releases the exclusive loan. The caller needs to know **which
view** it receives. Counting one returned reference on both paths would
allow a write through the wrong argument.

[LoanCallExamples.v](LoanCallExamples.v) checks this contract.

```coq
Definition save_sig := LoanContract [Shared;Exclusive]
  (Some [Retain 7;ReturnLoan]) (Some [ReturnLoan;Release]).
```

The lists follow parameter order. Each permitted outcome specifies one
action per argument. `None` forbids an outcome. `Some []` describes a
permitted exit for a function with no borrowed arguments.

| Action | Who receives the view | Effect on the concrete loan chain |
|---|---|---|
| `Release` | Nobody | Revoke the leaf and expose its immediate parent. |
| `ReturnLoan` | Caller | Keep the same leaf, address, mode and ancestry. |
| `Retain h` | Holder `h` | Keep the same leaf and ancestry. Only `h` receives this view. |

Returning a view keeps its loan alive. An exclusive parent remains
suspended until the child is released. A shared parent remains readable.
A failure may leave writes or retentions in place if its contract allows
them.

## Connect the contract to memory

[LoanContracts.v](LoanContracts.v) represents each borrowed argument
with an allocation ID, base address, loan tag and mode. The tag is
local to its allocation. In the example both arguments have tag 1.
Their different allocation IDs prevent confusing them.

`ready_views` requires a safe world, distinct argument allocations and a
current leaf for each view. For a view `v`, counter `n` and ancestor
chain `p`, the entry frame is

```coq
frame w (source_id v) (view_base v) n ((loan_id v, view_mode v) :: p)
```

`fulfills w t v d` relates the entry frame to the final frame. A release
leaves exactly `p`. An escape leaves exactly the original chain. This
fragment fixes the next-loan counter inside the borrowed body. A shared
view also preserves the bytes. The release case establishes the machine's
`invalid` predicate for the specific allocation and tag. `released_forever`
proves that every subsequent legal execution rejects reads and operations
through that tag, including after another loan is issued.

`loan_balance` pairs the arguments and actions with `Forall2`. It also
requires legal machine steps, an unchanged allocation counter and
unchanged slots outside the arguments. `checks_loans c f` quantifies
over all ready lists matching the parameter modes. The execution must
produce a report satisfying this balance and exactly the declared
actions for its actual outcome.

[LoanParents.v](LoanParents.v) proves that calling with a fresh child
uses the machine's next tag and advances its counter. The parent may
itself be a loan. `parent_permission` identifies the exact parent grant
after the call. Releasing a reborrow restores the immediate parent and
can still leave the owner suspended. `escape_access` proves that an
escaping view can still read the word and that the machine rejects
every attempt to free its storage in that state.

## Check bodies and compose calls

[LoanBodies.v](LoanBodies.v) provides three instructions. `Decide`
reads a borrowed word and branches on zero. `WriteView` stores a signed
word through an exclusive argument. `FinishViews` specifies the outcome
and executes the dispositions. The checker verifies argument indices,
permissions and the exact action lists on both branches. The evaluator
uses the actual handles for memory operations.

* `every_loan_path` covers every syntactic terminal, independent of
  which inputs would select it.
* `checked_loan_body` proves safe execution and contract satisfaction
  for every accepted body and valid invocation.
* [LoanRouting.v](LoanRouting.v) proves `loan_exit_exact`. For each
  argument position, the declared action holds in the resulting heap.
  The exact original handle occurs in a receiver's arguments if and only
  if that action designates the receiver. `receiver_can_release` proves
  that the receiver can close those loans from the reported world
  while preserving other receivers' slots.

[LoanLinks.v](LoanLinks.v) composes independently checked borrowing
procedures with an outcome-specific continuation.

```coq
loan_linkable outer sub branches = true ->
checks_loans sub callee ->
(forall why ds, effects sub why = Some ds ->
  checks_loans (branches why) (next why)) ->
checks_loans outer (call_with_loans callee next).
```

The linker checks that each continuation's parameters match the
returned views in order and mode. It substitutes the continuation's
actions into the original `ReturnLoan` positions. Releases and earlier
retentions keep their positions. It checks the resulting list against
the outer contract for **every** allowed pair of outcomes. The proof
uses the continuation's frame condition to protect every loan it did
not receive.

In the running example, the success continuation writes 88 through
the returned exclusive loan, releases it and fails. The failure
continuation releases the returned shared loan and succeeds.

| First outcome | Continuation receives | Final outcome | Actions in original order |
|---|---|---|---|
| Success | Second argument, exclusive | Failure | `[Retain 7; Release]` |
| Failure | First argument, shared | Success | `[Release; Release]` |

The first row leaves the write visible to the second owner. Holder 7
can still read the first word. Its owner cannot free it until the
holder lets go. The linker rejects an outer failure contract that
claims both loans were released.

## Combine borrowing and ownership

[BorrowedCalls.v](BorrowedCalls.v) connects the borrowing rules to the
[ownership proof](calls.md) in two ways.

**Scoped call.** A wrapper lends one word from its owner. `check_scope`
requires every permitted outcome to release that child.
`scoped_call_sound` proves the wrapper implements the existing ownership
interface and returns the original unborrowed owner. The word can have
changed through an exclusive loan, including on failure.

**Mixed call.** A checked ownership procedure receives moved owners.
Separate borrowed views stay live across its execution. An explicit
policy routes those views when the procedure finishes. `check_mixed`
compares that policy with the public loan contract on each possible
outcome. A pause preserves every borrowed slot and selects no outcome.

The `mixed_call_sound` proof uses the ownership procedure's frame
condition and fresh allocation IDs. A borrowed allocation cannot appear
among the outgoing owners. Releasing a companion loan cannot invalidate
an outgoing packet. The combined report preserves exact accounting for
owners and the action required for each borrowed argument.

The `submit_with_companion` example uses the existing `submit` proof.
Success transfers the item to 7, returns a new receipt and retains the
shared loan for 7. Allocation failure returns the item and the loan.
The [aggregate proof](aggregates.md) puts the item and the companion
in one field for their recipient. It checks later moves and destruction
of that field. The [list representation invariant](list.md) connects
such fields to their indices before and after a push.

## Replay and limits

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. The regression examples
cover equal tags on different allocations, a reborrow, cleanup by the
designated holder, a write before failure, mixed calls and rejection of
swapped origins, wrong holders, mode upgrades and unauthorized escapes.

The model uses one whole-word leaf per distinct allocation. Even a
shared view carries one obligation at this boundary. Borrowed bodies are
finite decision trees. The ownership part of a mixed call can contain
a loop, but it has no access to the companion views. The outer
environment must supply authorized handles and respect receiver identity.
The machine enforces loan validity and permissions. The call semantics
enforces who receives each handle. Holder names do not authenticate
external code or guarantee eventual release. Aliasing formals, recursion,
calls inside loops and correspondence with the Rust compiler remain open.
