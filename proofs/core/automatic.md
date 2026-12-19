# Automatic loan endings across loops

When is a loan dead if the loop can come back to the same instruction?
Consider this Core example. The flag and the word are separate allocations.

```text
r = borrow shared through word
alias = copy r
while *flag != 0
    value = load through alias
    store value through word
```

Checking one trip in isolation would allow the store. The last read on
that trip is complete, so the checker could end the loan. In the loop,
the **next trip** may read through `alias`. The loan must survive the
store, which requires exclusive access. The checker rejects this loop.

Move the borrow and copy inside the loop, before the load. Now the next
trip defines a new value before reading it. The checker can end the old
loan after the load and allow the store. Each trip gets a fresh concrete
loan ID, even when it reuses the same locals.

## Which values might be used again?

[Backward.v](Backward.v) computes a set of local names. Write `B(p, L)`
for the values needed before block `p` if the continuation needs `L`.

```text
B(Skip, L)        = L
B(One c, L)       = operands(c) ∪ (L − destination(c))
B(Seq a b, L)     = B(a, B(b, L))
B(Fork x a b, L)  = {x} ∪ B(a, L) ∪ B(b, L)
```

The independent path predicates `reads` and `passes` characterize this
calculation. `before_exact` proves that a local is needed exactly when
some path reads it before redefinition, or some path reaches the end
without redefining it and the continuation needs it. Taking, copying or
moving a reference counts as a use. Both branch arms count even if a
constant would select one of them.

For a loop with guard `g`, body `p`, exit continuation `e` and external
live-out set `O`, the header equation is

```text
H = {g} ∪ B(e, O) ∪ B(p, H)
```

Here the back edge preserves local names. For each local, the body can
generate a use, kill the incoming value, or pass the same name through.
Consequently the least solution has a direct formula.

```text
H = {g} ∪ B(e, O) ∪ B(p, ∅)
```

`header_fixed` proves the equation and `header_least` proves minimality
under set inclusion. `header_exact` equates membership with `loop_use`,
whose inductive next-trip rule permits any finite number of intervening
trips without redefinition. At a point inside the body with remaining
suffix `s`, use **`B(s, H)`**. Using `B(s, ∅)` there would miss precisely
the conflict in the first example. Block arguments that rename locals
on edges would require a different transfer function.

## Which loans must survive?

The [forward analysis](loops.md) supplies alternatives for each local.
For each live local, collect every possible pair of allocation root and
loan rank along its holder path. A shared copy carries the same path.
A reborrow adds its own rank and keeps every ancestor. `protected_at_join`
proves that an origin from either predecessor counts.

[Endings.v](Endings.v) first forgets dead non-owner bindings. It retains
owners even when no further operand names them. For each allocation with
a definite owner local it computes the maximum holder depth over all
live alternatives for that root, defaulting to zero. `keep_depth_spec`
proves this is the smallest depth covering all those paths. The checker
emits an ending only if some possible chain is deeper.

| Live holders on one root | Retained depth | Effect on a chain of depth two |
|---|---:|---|
| A shared child or any copy of it | 2 | Keep child and parent |
| Only the parent loan | 1 | End the child and resume the parent |
| Only the owner, or no further use | 0 | End both loans and retain the owner |

An ending records `(owner local, retained depth)`. The evaluator obtains
the actual allocation from that local and pops the excess loans from
its ledger, newest first. If the active depth is smaller on one incoming
path, the operation can do nothing there. It never creates a loan or
resets the fresh counter. This is ghost state in the model.

`endings_preserve_holders` proves that cleanup keeps exactly the possible
paths of live locals plus owner paths. `body_suffix_origins` relates the
remaining origins to uses inside the suffix and across the back edge.
`endings_sound` proves that every emitted operation succeeds, takes
permitted memory steps and leaves a world described by the updated facts.
If no local definitely owns a particular root, the checker leaves its
loans open. It can conservatively reject a safe program.

## Where do endings run?

[Scheduled.v](Scheduled.v) decorates the original flow. At a branch, one
arm may need a shared alias for a load while the other writes through the
owner. The load arm can end the loan after the load. The store arm needs
to end it on entry. Each arm finishes its own cleanup before the join.
The checker then analyzes the common continuation once.

[AutoLoop.v](AutoLoop.v) passes the same header demand to the preheader
and the body as their live-out set. It runs the [finite forward solver](LoopSolver.v)
with cleanup included. Candidate headers can change which endings are
safe. Only the schedule recomputed from the converged header is emitted.
The guard is checked at that header, and the exit gets its own schedule
using the caller's live-out set.

```coq
Theorem automatic_sound b count pre p out q cert :
  automatic b count pre p out = Some (q,cert) ->
  erase_plan q = (pre,p) /\
  forall D w, inputs_ready D count w -> forall k,
    exists ph t v, run_plan k w (initial_regs D count) q = Some (ph,t,v) /\
      steps w t /\ safe t /\ rank_models D (facts_at cert ph) t v.
```

Erasing annotations recovers the exact original program. From initialized
owner inputs, the independent evaluator can observe any number of guard
tests without a denied operation. It either pauses at the invariant or
exits with the certified facts. It receives the plan and concrete state
without the liveness sets or certificate.

## Replay and scope

Run `sh proofs/core/verify.sh` with Rocq 9.3.1. [AutoExamples.v](AutoExamples.v)
checks the one-trip mistake, a parent resuming after its child's last
alias, separate branch endings, a guard alternating between allocations,
and uses reachable only on exit. Its source programs need no `Close` or
`EndScope`.

The proof covers one structured loop with acyclic blocks and nested
loans on separate initialized words. The live-out set requests retention
for a possible continuation. That continuation still has to check its
uses against the exit facts. Storage destruction stays explicit. The
[linear checker](linear.md) supplies terminal continuations, derives their
live-in sets and checks the disposition of each input owner. Generalizing
the word checker to arbitrary graphs and verifying the Rust implementation
remain open. The [collection scheduler](list-reborrowing.md) reuses the
same local transfer on finite graphs of list operations. It marks each
live loan path separately because a list can have sibling loans.
