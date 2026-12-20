# Moving Ingot Core into the compiler

**Compiler checkpoint.** The [guarded reads](../../proofs/core/replay.md)
cover phase 10 at `520fd39`. The [borrowing comparison](../../proofs/core/borrowing/replay.md)
covers three phase 9 graphs at `2d29a10`. Four [receiver reservation
graphs](../../proofs/core/borrowing/reservation/README.md#rocq-results) at `5613576`
agree at all 243 additional points. Continue to prioritize
compiler integration over independent expansion of the model. Keep the
bootstrap compiler as the reference for measurements
and the [specification](../README.md) as the authority for language
behavior. The [§12 decision](../02-memory.md#12-borrows) now requires
shared permission and a unique reservation for ordinary implicit exclusive
receivers. The [current comparison](../../proofs/core/borrowing/reservation/README.md#current-comparison)
matches the new policy at all 464 points. Only `push_between` changes
verdict. The original observations still replay independently.

The [loop regressions](../../crates/driver/tests/ownership_loans.rs) cover
fresh reservations and results kept across a back edge. The [list growth
program](../../conformance/borrows/reservation_loop_growth.ingot) runs in
both native pipelines. These checks extend beyond the acyclic proof.
Prioritize running real programs and reusing the existing comparisons.
Resume proof work when a compiler change needs a new safety argument or
a counterexample exposes a missing distinction.

## Handoff for the first change

The [compiler export and replay guide](core-export.md) links the four
generated graphs and defines their wire format.

The [driver test](../../crates/driver/tests/core_export/main.rs) runs
`pipeline::analyze_path` on [read_split.ingot](../../proofs/core/read_split.ingot)
and [read_at.ingot](../../proofs/core/read_at.ingot) and exports the
`read_at` function from both `cfgs` and `removed_cfgs`. The four outputs
preserve the actual control flow, including the combined guard's
Boolean join. The test reads the typed graphs directly. Acceptance,
diagnostics, optimization and generated code remain unchanged.

The [replay command](../../proofs/core/replay.md#replay-and-identity)
checks the compiler output against the snapshots, imports their data and
kernel-checks the following claims.

1. **Execution.** All four graphs validate and terminate on permitted
   inputs, including both incoming paths of the combined Boolean join.
2. **Contract.** Each graph implements [ReadAt.contract](../../proofs/core/ReadAt.v)
   for every signed index and stable [represented slice](../../proofs/core/Slices.v).
3. **Transformation.** The split pair differs only by deletion of T01 at
   [6,7]. The same descriptor and signed index reach the indexed copy
   within the view. The combined pair retains T01 unchanged.

Source elaboration and export fidelity remain separate obligations. A new
optimization would need a separate replay against its actual output.

**Defer further concepts until a consumer needs them.** Outcome-specific
contracts and aggregate aliasing belong with real call sites. Multiple indices need a concrete range example.
Raw pointer provenance and slot layout must be settled before relying
on the proofs for unsafe library bodies. Reopen an issue immediately
if an example exposes a safety violation.

## What is ready

| Area | Result we can reuse | Evidence still needed |
|---|---|---|
| [Guarded reads](../../proofs/core/README.md) | All four imported graphs return the right word or typed failure. | Reduce trust in translation and check any new pair independently. |
| [Moves, origins and loans](../../proofs/core/automatic.md) | Backward use and forward facts can justify access across joins and loop iterations. | Extend the three phase 9 comparisons to aliases, nested arguments and loop back edges. |
| [Ownership](../../proofs/core/linear.md), [calls](../../proofs/core/borrowed-calls.md) and [aggregates](../../proofs/core/aggregates.md) | Check resource disposition per exit and account for retained loans. | Relate these contracts to real signatures, aliases, enum paths, deferred cleanup and calls inside loops. |
| [Lists](../../proofs/core/list-dynamic.md) | A numeric bound may survive relocation. Receiver handles expire. A shorter view can still trap. | Connect the typed slots and receiver model to [the library](../../std/list.ingot), including raw slices, allocator calls and callbacks. |

The [Level 2 result](core.md#what-a-guarantee-covers) connects these
particular typed bodies to a stated contract. The separate fragment
proofs do not compose into a proof of the Rust checker. Source elaboration
and native execution remain separate claims.

## First milestone — validate one real bounds-check decision

The [driver](../../crates/driver/src/pipeline.rs) already retains both
the lowered graph in `cfgs` and the graph after check removal in
`removed_cfgs`. [Phase 9](../../crates/cfg/src/check/mod.rs) analyzes
ownership. [Phase 10](../../crates/cfg/src/removal.rs) removes checks
from a copy. The [structural validator](../../crates/cfg/src/validate.rs)
checks graph and storage discipline. A deletion can pass those checks
and still change the result.

For this review, both examples passed `ingot check --all-targets`.
Inspecting both graphs from `pipeline::analyze_path` and comparing
`ingot cost` gave the following result for the function `read_at` alone.

| Example | Lowered guard | T01 before → after phase 10 | Cost rows for bounds |
|---|---|---|---|
| [Combined](../../proofs/core/read_at.ingot) | Two branches join through a Boolean temporary before the final test | 1 → 1 | 1 |
| [Split](../../proofs/core/read_split.ingot) | Each comparison branches directly to failure or the next block | 1 → 0 | 0 |

[`ReadAt.lower`](../../proofs/core/ReadAt.v) translates short circuiting
straight into nested branches. Recognizing both files by name or
silently replacing the Boolean join with that tree would assume the
key result. The extra check is a precision difference. Both behaviors
can implement the function's contract. Whether a particular removal is
mandatory is a separate [§31](../05-tooling.md#31-cost-reports-and-guaranteed-check-removal)
question.

### Review criteria

1. **Inspect the export.** Add the driver test beside
   [the graph tests](../../crates/driver/tests/cfg_golden.rs).
   Include parameters, types, storage, assignments, comparisons, Boolean
   copies, successors, slice identity, accesses, checks and success and
   error returns. Keep the interface, body, source map and evidence
   separate. Check unchanged operations as well as the deletion.
2. **Try to invalidate the claim.** Remove either guard, change
   `>=` to `>`, substitute a different slice or index, change an error
   edge, insert a potentially invalidating call or replay evidence after
   editing the body. Require a counterexample, refusal or an explicit
   unsupported result. A retained check on a weaker program can be
   correct even when deleting it would be wrong.
3. **Use evidence in the compiler only after replay works.** First
   validate the split deletion and the unchanged combined body. Then
   independently validate a candidate deletion for the combined guard.
   Run both pipelines, the [cost cases](../../conformance/cost) and
   positive and negative examples. Track supported, unsupported and
   rejected cases separately. A supported deletion that fails validation
   blocks promotion and calls for investigation.

The pilot succeeds when a clean checkout can regenerate and check both
claims without hand-editing a body. Its report must identify the body,
contract, assumptions, check site and outcome. During evaluation it
changes neither acceptance nor generated code. In production an
unproved optional deletion keeps the check. A missed required removal
is a conformance issue. An inconclusive safety check cannot authorize
an operation. Native tests remain regression evidence for Level 3.

## Second milestone — compare borrow decisions

The [phase 9 handoff](../../proofs/core/borrowing/README.md) includes
the first three compiler snapshots and their schema.
Run `cargo test -p ingot-driver --test borrow_export` to
compare fresh bodies and checker observations with the committed files.
The baseline live-view pop conflicts at both creation and activation, with one
E1102 after diagnostic deduplication. The accepted pop still has storage
for the view after its last use. [Rocq replay](../../proofs/core/borrowing/replay.md)
matches all 221 points and proves both accepted contracts. The rejected
body is denied on the in-range path. These claims are conditional on
the list method contracts and trusted export boundary.

Use the same body and site mapping for [moves](../../crates/cfg/src/check/moves.rs),
[origins](../../crates/cfg/src/check/origins.rs) and
[loan liveness](../../crates/cfg/src/check/loans.rs). Start with a shared
view, an alias and a last use across a branch. Add a loop back edge,
then a call that reserves an exclusive receiver before activation.
Compare the operation, affected place, live holder and outcome at each
disagreement. Keep the current diagnostics until the new rules have
both a specification and conformance cases.

This small probe already exposes a modeling choice.

```ingot
import std.list.List;
import std.mem.Heap;

pub fn first(xs: &mut List[i64, Heap], i: i64) -> i64 {
    let view = xs.items();
    if i < 0 || i >= xs.len() { return -1; }
    return view[i];
}
```

The compiler accepts the shared length read. Inserting `_ = xs.pop();`
before the final read gives E1102. Saving the element in a local and
popping after that read succeeds. [§12](../02-memory.md) permits shared
access. The [dynamic graph](../../proofs/core/DynGraph.v) conservatively
requires an idle receiver for `TestIndex`. [PhaseContracts.v](../../proofs/core/PhaseContracts.v)
proves that a fresh shared sibling can read the count while the view
remains valid. A suspended exclusive parent cannot read directly.
The original pop cases agreed at creation and activation. In
[push_between](../../proofs/core/borrowing/reservation/push_between.ingot)
the final view read falls between them. The [four push cases](../../proofs/core/borrowing/reservation/README.md#rocq-results)
show that a shared pending grant with exclusive activation safely admits
this additional body under the scalar list contracts. A reader needed on
success still blocks the call before allocation. The [conformance cases](../../conformance/borrows/)
pin these decisions. With the new rule, `pop_live` and `push_through`
conflict only at activation. The [baseline](../../proofs/core/borrowing/baseline/)
keeps the original observations for independent comparison.

## When to change the language

| Finding | Action |
|---|---|
| Compiler disagrees with a clear safety or acceptance rule | Prioritize the soundness risk, minimize the case, add a regression and fix the compiler. |
| A proof rejects a permitted program because the model is restricted | Extend the translation or model. Keep the restriction visible in the coverage report. |
| A rule is ambiguous, or we want to change which programs compile, their effects, traps or guaranteed costs | Write contrasting programs and choose their intended outcomes. Update the relevant specification section and conformance cases before changing behavior. Record the rationale and prove the chosen rule. |
| An optimization is optional and preserves the existing observations | Validate the transformation and update implementation tests. Extend §31 only if every pipeline should guarantee the removal. |

Two design questions deserve examples now. For **outcome-specific
origins**, compare a failed `push_or_return` that gives the item back
with a call allowed to retain a loan on failure. Test whether §13's
existing `from`, `into` and generic flow can express the required
distinction before proposing syntax. For **pointer provenance**, test
§15's direct-use invalidation rule and the [runtime's](../../std/sys/rt.ingot)
integer round trips against the allocation model before adopting either
as a replacement. These choices affect callers and unsafe code.

Choose later proofs from concrete gaps. A failing range example can
motivate multiple indices. An alias crossing a call can motivate richer
contracts. A library claim about `List.items` needs a connection from
`@slice_from_raw` to the live prefix. For each proposal, name the program,
the governing rule, the graph operation, the claim and a case that
should invalidate it. Reconsider a rewrite when a specific missing
distinction cannot be represented reliably in the current graph.
