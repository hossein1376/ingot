# Loop invariants and finite loan identities

Consider an exclusive parent that stays live while each iteration borrows
and closes a shared child. The next loan number changes on every trip.
Including it in the [join facts](joins.md) would give the checker an
infinite sequence of different headers.

Keep allocating fresh tags in the [loan machine](loans.md). In the checker,
name a live loan by **allocation root and depth in its active chain**.
In this example the parent has rank 1 and every child has rank 2.

| Visit to the header | Actual parent tag | Child tag just closed | Next concrete tag | Live ranks |
|---|---|---|---|---|
| Entry | 1 | — | 2 | 1 |
| After one trip | 1 | 2 | 3 | 1 |
| After five trips | 1 | 6 | 7 | 1 |

The header needs room for one live loan per root in this example. The body
can temporarily reach depth two. A saved copy of child 2 still contains
tag 2 after the next borrow. Reading through that copy must fail.

## What a rank means

[LoopFacts.v](LoopFacts.v) numbers a path from the owner outward. The
owner has rank zero. A chain of length `d` lists the newest loan first,
so `live_ranks` gives the sequence `d, ..., 1`. Modes stay on their
original nodes. Normalize each reference alternative as follows.

```text
Points i p next s  ↦  Points i (ranks p) (1 + length s) (ranks s)
```

The new counter is the rank to assign on the next push. The checker
retains the holder path `p` and the active chain `s` together. A holder
can still be suspended under a child. Integers and unavailable locals
keep their previous meaning.

Two properties make this work.

1. **Simultaneous loans stay distinct.** Every realized path is a suffix
   of the active chain for its root. Two suffixes of equal length are
   identical. `distinct_live_loans` proves that equal ranks in one chain
   identify the same path. `ranks_current` preserves the test for being
   the active leaf. Different roots stay distinct even at equal depth.
2. **Reusing a rank confers no authority.** A close invalidates copies of
   the closed handle. Only a new binding can make an unavailable local
   usable again. The evaluator always resolves the original concrete tag
   through a register. `revoked_across_loop` proves that an ended tag
   cannot read or perform any operation after any observed prefix of a
   checked loop, even after intervening steps.

`rank_models D A w r` means there is an exact summary `G` describing the
world and registers in layout `D`. Each of its alternatives normalizes
to one in `A` with the same leaf test. Joins may have introduced impossible
alternatives. If renaming changes an alternative's leaf test,
`ranks_current` tells us that it cannot describe an actual holder.
The proof can discard it from the witness `G`. The checker still checks
**all** alternatives in `A`.

`transfer_ranks` proves that an accepted abstract command passes the
exact checker on that witness. The proof covers initializations, moves,
permission checks and updates to every alias. Normalizing the outputs
preserves coverage. `rank_transfer_sound` then uses the existing
`transfer_sound` theorem for execution. Both checkers share the sequence
and branch proof in [JoinFlow.v](JoinFlow.v).

## Find an inductive header

[LoopSolver.v](LoopSolver.v) represents a header as a set of
`(local, alternative)` pairs. Start with the entry facts. For each pass,
check the whole body, including both arms of every branch, from the
current header. Normalize after each command.

```text
H₀     = collect(entry)
Bᵢ     = collect(check_body(header(Hᵢ)))
Hᵢ₊₁   = Hᵢ ∪ Bᵢ
stop when Bᵢ ⊆ Hᵢ
```

`infer_fixed` proves both entry inclusion and closure under one more
trip. This is a fixed point of the union above, comparing sets by
membership. It suffices for induction. There is no claim that the
invariant describes precisely the reachable states.

`Limits L R D` tracks locals below `L`, roots below `R` and paths and
chains of length at most `D` at the header. A local outside the tracked
range is `Maybe`, which blocks both use and rebinding. The solver checks
the entry and each back edge. `OverLimit` means a collected alternative
does not fit. `Rejected` means the body check failed. Neither yields a
certificate. In particular, overflow never truncates a loan chain.

With two modes the number of possible ranked paths is
`K(0) = 1` and `K(d+1) = 1 + 2 K(d)`. A conservative capacity is

```text
L × (2 + R × K(D)²)
```

The two extra cases are `Integer` and `Unavailable`. Counting holder and
active paths independently includes impossible pairs, which is safe for
an upper bound. `fits_in_universe` and `finite_capacity` justify the bound
without enumerating the universe during analysis. `strict_growth` proves
every changing pass adds at least one pair. With one extra pass to test
stability, `infer_terminates` rules out `Exhausted`. This bounds analysis
work in passes. Program execution has no iteration limit.

## What the certificate guarantees

[Loops.v](Loops.v) defines `While guard body after`. The guard loads an
`i64` through a handle on every visit. Zero runs the exit continuation.
A nonzero value executes the body and returns to the header. The checker
requires the guard and the exit to be safe at the stabilized header,
including the first visit. It checks the body independently of the word's
value.

```coq
Theorem loop_sound D b G p cert :
  check_loop b G p = Some cert ->
  forall k w r, rank_models D G w r -> safe_observation D cert k w r p.
```

`loop_invariant` supplies the entry, preservation, guard and exit
obligations. `loop_sound` applies them by induction on the number of
tests observed. The evaluator receives no certificate. For every `k` it
returns either `AtHeader` with the invariant restored or `Exited` with
the exit facts established. Both results come with permitted machine
steps and a safe final world. An invalid operation would return `None`.
This rules out a fault at any finite iteration, including on a run that
never exits. Proving termination would require a separate argument.

`multi_loop_sound` starts from initialized owner inputs and an acyclic
preheader. The caller supplies neither a loop invariant nor a bound on
execution. Replay using `sh proofs/core/verify.sh` from the repository root.

## Examples and limits

[LoopExamples.v](LoopExamples.v) checks the parent and child example above
and a loop that swaps two owners. The swap grows the header until either
owner can be the guard. Other cases catch a double free on the second
trip, a moved binding, a stale copy after replacing a loan, and a body
that stays safe while invalidating its own next guard.

This fragment covers one structured loop with acyclic branches, explicit
loan endings and one initialized word per allocation. The chain argument
depends on nested reborrows. Siblings at equal depth would collide.
The [automatic checker](automatic.md) reuses this solver and observer to
infer loan endings across iterations. The [linear checker](linear.md)
tracks owner obligations across the back edge and checks every terminal
branch. General graphs and correspondence to the Rust checker remain open.
