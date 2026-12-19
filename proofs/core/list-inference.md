# Inferring invariants for nested list loans

Consider a loop over a list of length three.

```text
v = items_mut()
repeat
    v = exclusive slice of v[0..3]
    choose repeat or exit
exit
    write v[2]
```

Each trip gives `v` a fresh tag. Its previous loan remains in the book
as a suspended ancestor. Tracking the complete path at the loop header
would produce a new state forever. **One binding with exclusive access
and length three suffices at this header.** The concrete execution keeps
every ancestor and checks each revocation.

[ViewInferenceExamples.v](ViewInferenceExamples.v) proves
`arbitrary_nesting` for every number of trips. Change the slice to
`[0..1]` and put the read of index two at the top of the loop. The
initial read succeeds. The solver checks the header again with length
one and rejects the second read.

## What the solver computes

[ViewInference.v](ViewInference.v) defines `infer_views len p`. Its
inputs are the list length and a graph of [view operations](ListDemand.v).
It starts at node zero with an unborrowed receiver and no view locals.
It computes [backward liveness](list-reborrowing.md) once, then runs a
forward worklist. Each point pairs a node number with an alternative
describing the incoming bindings before that node's cleanup.

An alternative in [ListFacts.v](ListFacts.v) has two parts.

* An ordered list records each bound local, its access mode and its
  view length. New bindings go first. For any exclusive row, no later
  row holds a descendant of its loan.
* The `shared_tree` flag, when true, certifies that every non-owner
  loan in the book is shared. It accounts for ancestors whose local
  bindings have disappeared.

The flag matters when a shared slice is the only remaining binding.
If it came from `items()`, another shared borrow of the list is legal.
If it came from `items_mut()`, its suspended parent still holds the
receiver exclusively. `suspended_ancestor` checks both cases.

The concrete book and projection table retain the tag, ancestry,
backing block and absolute first slot. The forward checker needs only
the length to check a relative index. Copying a shared view gives
another local the same mode and length. Either name can protect the
original tag in the concrete cleanup.

## One step of inference

1. Filter the rows by the names needed on entry. The concrete cleanup
   keeps exactly the corresponding loans and their ancestors.
2. Check the operation. A shared binding is readable anywhere in the
   order. Only the first row can authorize exclusive access. If the
   first row is exclusive, any remaining descendant would have a
   bound descendant or be bound itself. The order rules out both.
   An empty list of rows after cleanup permits owner access.
3. On a binding operation, remove the old destination and any moved
   source, then put the result first. A copied view must be shared.
   A child must fit the parent and can only weaken its permissions.
   Opening a new receiver loan requires either no remaining rows or
   a shared request with the entire book known to be shared.
4. Propagate the resulting alternative to **every** successor. Keep
   distinct alternatives at a join. Process identical pairs only once.

[ListBindings.v](ListBindings.v) proves that installing a binding
preserves the order. The new handle resolves, so an exclusive result
has no live descendants. [ListForward.v](ListForward.v) proves
`node_simulates` for every concrete book and register file represented
by the incoming alternative. The concrete cleanup and operation both
succeed and their result satisfies the outgoing alternative.

For example, two branches can bind the same local to different views.

| Incoming alternative | Read index zero | Read index one | Write index zero |
|---|---|---|---|
| Shared slice of length three | Yes | Yes | No |
| Exclusive element of length one | Yes | No | Yes |
| Permitted after the join | Yes | No | No |

This preserves the relationship between the length and the access
mode on each path. A safe predecessor cannot hide an unsafe one.

## Termination and the fixed point

[ViewWorklist.v](ViewWorklist.v) starts with the entry pair. Each
unfinished step processes one previously unseen pair and adds its
successors to the discovered set. If a reachable node is missing or
its transfer fails, the result is `Refused` with the offending pair.
If no unseen pair remains, the result is `Finished` with the table.

[ViewSpace.v](ViewSpace.v) proves a finite bound for a graph with
`n` nodes. A row name comes from a destination. Its mode has two
choices. Its length comes from one, the initial length or a slice
length written in the graph. Thus at most `2n(n + 2)` different rows
are possible. A single alternative contains at most `n` rows because
its names are distinct. The flag has two values. The possible labels
are the entry and all listed edge targets, including invalid targets.

The proof counts a superset of these alternatives. The evaluator
uses the factors of the bound and stops on closure or refusal without
materializing the universe. `inference_terminates` rules out exhaustion.
The number of alternatives can still grow exponentially.

`inferred_least` proves that the returned table contains the entry,
is closed under every successor and is included in every such table.
`refusal_no_closure` rules out a closed table for the same transfer
rules on refusal. Minimality is relative to this abstraction. A
rejection alone need not imply a fault in an actual program, since
the graph treats all listed control choices as possible.

## From inference to execution

`inferred_invariant` interprets a table as the inductive assertion
required by [ListPaths.v](ListPaths.v). Each entry state must be
well formed and match at least one alternative for that node.
`inferred_edge` proves preservation across each edge, including loop
back edges. Terminal cleanup follows from `return_restores`.

`automatic_collection_paths` takes successful inference and a valid
list representation. Every finite scheduled path from the entry
executes with valid permissions, the same header and the same element
ownership and retained-loan claims. In-place writes can change payloads.
The theorem allows pauses inside loops and makes no claim that the
program itself terminates.

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. The original
[alias loop](ListLoopExamples.v) now obtains its proof from inference.
The scope is one fixed-length receiver, constant indices and slice
endpoints, a complete graph with stable local names on edges, and no
view escaping a return. The [dynamic solver](list-dynamic.md) extends
the permission analysis to runtime indices and structural changes.
Views stored in aggregates, calls carrying views and validation of
compiled Ingot remain separate proof obligations.
