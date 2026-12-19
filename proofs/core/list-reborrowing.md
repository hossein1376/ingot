# Reborrowing a list across branches and loops

When can an exclusive slice be used again? Consider this Core program
on a list with at least three elements.

```text
parent = items_mut()
child  = shared slice of parent[1..3]
alias  = copy child
repeat
    read alias[0]
    choose repeat or exit
exit
    write parent[0]
```

The original `child` binding can disappear after the copy. Its loan
must survive as long as `alias` might be read. The exclusive parent
stays suspended on the back edge. On the exit edge the child expires
before the write, so the parent resumes. Moving the write before the
choice would be unsafe even though it targets a different index.

[ListLoopExamples.v](ListLoopExamples.v) uses the
[forward solver](list-inference.md) to infer this graph's invariant.
`alias_loop_safe` proves typed execution succeeds for every finite path
from the entry, including any number of back edges.

## Represent a suspended loan independently of access

[ListReborrow.v](ListReborrow.v) extends the [receiver model](list-borrowing.md)
with nested descendants in the same [loan book](loans.md). A handle
is **held** when its receiver and nonzero tag identify a stored loan.
It **resolves** when that loan can currently authorize access. A
suspended exclusive loan is still held. An expired loan is gone.

`reborrow_iff` characterizes success. The source must resolve, the
signed endpoints must satisfy `0 <= i <= j <= parent.count`, and an
exclusive child requires an exclusive parent. `reborrow_sound` proves
that the child has the parent's backing block, starts at
`parent.first + i` and covers `j - i` slots. Its ancestor list is the
parent's tag followed by the parent's ancestors. Delegation preserves
older windows, suspends an exclusive parent and leaves a shared parent
readable. Even a zero-length child carries authority.

[ListRegisters.v](ListRegisters.v) distinguishes three operations.

| Operation | Result |
|---|---|
| Copy a shared view | Two names refer to the same tag and projection |
| Move a usable view | The destination takes the handle and the source is cleared |
| Reborrow a subrange | A fresh child records the narrower projection and the parent path |

`register_sound` preserves the invariant that every bound handle is
held and an exclusive tag has at most one binding. A narrowed shared
view also gets a fresh ghost tag for its window. Shared ancestors
remain usable. The [source checker](../../docs/impl/checker.md) can
reuse shared origins without allocating a new tag.

## Find all future uses

[ListDemand.v](ListDemand.v) works over a finite graph. Each point has
one operation and a list of possible successors. The same
[backward transfer](Backward.v) used by the [word checker](automatic.md)
computes demand at every point.

```text
out[p] = union of in[q] for each successor q of p
in[p]  = operands[p] union (out[p] minus destination[p])
```

Start with empty sets and apply the transfer simultaneously once per
graph node. `iteration_exact` relates round `k` to paths of at most
`k` nodes that reach a use before redefining the local. If such a path
revisits a node, removing the intervening cycle gives a shorter witness
for the same incoming value. A shortest witness therefore visits at
most as many nodes as the graph contains. `demand_exact` covers paths
of arbitrary length and `demand_fixed` proves the fixed-point equation.
The bound limits analysis rounds only. Execution may loop indefinitely.

For the opening example the names needed on entry to each point are

| Point | Names |
|---|---|
| Open the exclusive slice | None |
| Reborrow the shared child | `parent` |
| Copy the child | `child`, `parent` |
| Read the alias, then repeat or exit | `alias`, `parent` |
| Write on exit | `parent` |

The union at a branch protects either successor's uses. After the choice,
each successor runs its own entry cleanup. At a join the names are
common to the predecessors. Looking them up in the arriving bindings
recovers that path's actual tags, windows and ancestors.

## Revoke precisely the dead loans

Before each operation, [ListHolders.v](ListHolders.v) obtains the tags
of bound live names. [ListSweep.v](ListSweep.v) marks the owner, every
such tag and every ancestor of each tag. It then revokes the greatest
unmarked tag, repeating until no unmarked tag remains.

Why is the chosen tag a leaf? Every descendant is younger. A marked
descendant would have marked this ancestor. An unmarked descendant
would have a greater tag. Both contradict the choice. `sweep_exact`
proves that the actual `revoke` operations succeed and leave exactly
the marked entries. Each revocation shortens the active list. Holes in
the tag sequence cost no extra iterations and the fresh counter stays
unchanged.

The [scheduling theorems](ListSchedule.v) apply at **any** well-formed
entry state, before testing the operation.

* `automatic_endings` preserves every future binding, keeps precisely
  the owner and future origin paths, and expires every other held tag.
* `future_access` preserves an already usable live handle's mode and
  projection. `future_suspends` proves that a needed exclusive parent
  resumes exactly when no future binding denotes a proper descendant.
* `scheduled_owner` characterizes admission to the existing owner
  guard for mutation, removal, growth or destruction. No bound view
  can have a future use, even through an alias on a later iteration.

## Execution and proof boundary

[ListActions.v](ListActions.v) checks permissions using a fixed header.
The evaluator actually performs typed reads and payload updates.
[ListPaths.v](ListPaths.v) schedules a cleanup before each operation,
validates the selected edges and adds final cleanup at a return.
Pausing a finite observation inside a loop leaves its loans intact.
`return_restores` proves that terminal cleanup releases every view.

`plan_sound` proves that a successful permission check suffices for
typed execution with the same resulting book and bindings. It preserves
the list representation, header and element ownership and loan claims.
Expired tags stay expired. For a guarantee over **all** paths,
`collection_paths` takes an inductive assertion at each graph point.
The entry must satisfy it, each point must pass its permission check
and every successor must satisfy its assertion. The
[inference proof](list-inference.md) constructs these assertions from
the graph and list length and discharges the obligation on success.

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. The examples also check
different origins at a join, sibling slices, dead parent bindings, an
empty child, a moved exclusive view, attempted privilege escalation,
and fresh loans on successive trips.

This fragment assumes one receiver with a complete set of local holders,
stable local names on edges, all possible successors listed, and no
views escaping a return. Control choices are external. A rejected
operation has no successful step. The graph supports in-place edits
that preserve linear fields. Structural calls use the separate owner
guard theorem. Handling escaping or stored aliases and validating the
native lowering remain open.
