# Moving Ingot Core into the compiler

**Decision after `d471420`. Start compiler integration now.** No further
standalone semantics proof is a prerequisite. Pause expansion of the
model and use the next proof effort to validate the first compiler
artifact. Keep the bootstrap compiler as the reference for measurements
and the [specification](../README.md) as the authority for language
behavior. This decision changes no language rule or build requirement.

## Handoff for the first change

The [compiler export and replay guide](core-export.md) links the four
generated graphs, defines their wire format and records the remaining
proof questions. The export covers the compiler side of this handoff.

The [driver test](../../crates/driver/tests/core_export/main.rs) runs
`pipeline::analyze_path` on [read_split.ingot](../../proofs/core/read_split.ingot)
and [read_at.ingot](../../proofs/core/read_at.ingot) and exports the
`read_at` function from both `cfgs` and `removed_cfgs`. The four outputs
preserve the actual control flow, including the combined guard's
Boolean join. The test reads the typed graphs directly. Acceptance,
diagnostics, optimization and generated code remain unchanged.

The first handoff is complete when one documented test command regenerates
all four graphs deterministically, identifies each retained or removed
check and its operands, and reports unsupported operations explicitly.
Share the schema, the generated examples and the regeneration command
with the proof work. A stable identifier connects sites across the two
graphs. The validator still has to inspect their contents.

**Proof work starts with that schema and the first split graph.** The
combined example can follow while the split case is being proved.
There are three immediate obligations.

1. **Execution.** Give the exported subset an executable semantics.
   Validate types, initialized locals, storage lifetimes and branch
   targets. Distinguish a typed failure, a bounds trap and a stuck
   execution. Cover the actual temporary copies and control-flow join.
2. **Contract.** Show that the original graph implements
   [`ReadAt.contract`](../../proofs/core/ReadAt.v) for every signed
   64-bit index and every stable slice satisfying
   [`Slices.represents`](../../proofs/core/Slices.v). Prove it produces
   a result on every such input. Equal failures of two stuck evaluators
   would establish nothing about this contract.
3. **Transformation.** Prove that accepting a particular body pair
   preserves that result. For deletion, establish that every path to
   the load proves the bounds of the same slice and index used there.
   Reuse [`execution_refines`](../../proofs/core/Slices.v) after proving
   the correspondence to its input language. Keep export fidelity and
   source elaboration explicit wherever they remain trusted.

The implementation can collect evidence before these proofs finish.
Require successful replay on the actual artifacts before using that
evidence to justify a new optimization. The existing split deletion
is the first test. Agreement on the unchanged combined graph alone
would leave the safety of deleting its check open.

**Defer further concepts until a consumer needs them.** Shared length
reads and two-phase activation come first when comparing borrow
decisions. Outcome-specific contracts and aggregate aliasing belong
with real call sites. Multiple indices need a concrete range example.
Raw pointer provenance and slot layout must be settled before relying
on the proofs for unsafe library bodies. Reopen an issue immediately
if an example exposes a safety violation.

## What is ready

| Area | Result we can reuse | Evidence still needed |
|---|---|---|
| [Guarded reads](../../proofs/core/README.md) | For a valid stable slice, the two modeled guards return the right word or typed failure. The inner check is redundant. | Relate the actual blocks, temporaries, error exits and check sites to those semantics. |
| [Moves, origins and loans](../../proofs/core/automatic.md) | Backward use and forward facts can justify access across joins and loop iterations. | Match the compiler's places, temporary lifetimes and two-phase call borrows. Different fragments currently use different abstractions. |
| [Ownership](../../proofs/core/linear.md), [calls](../../proofs/core/borrowed-calls.md) and [aggregates](../../proofs/core/aggregates.md) | Check resource disposition per exit and account for retained loans. | Relate these contracts to real signatures, aliases, enum paths, deferred cleanup and calls inside loops. |
| [Lists](../../proofs/core/list-dynamic.md) | A numeric bound may survive relocation. Receiver handles expire. A shorter view can still trap. | Connect the typed slots and receiver model to [the library](../../std/list.ingot), including raw slices, allocator calls and callbacks. |

The 116 Rocq modules at this revision passed kernel rechecking with
no axioms. They establish conditional theorems about several fragments.
They do not compose into a proof of the Rust checker. At the
[Level 2 boundary](core.md#what-a-guarantee-covers), the missing evidence
is the connection between a particular compiler body and the theorem
being applied to it. Source elaboration and native execution remain
separate claims.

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
requires an idle receiver for `TestIndex`. Prove a shared length read
compatible with the live loan tree before using that rule to decide
source acceptance. Include a suspended exclusive ancestor as a control.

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
