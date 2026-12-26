# Implementing Ingot

For the Rust implementation, see the [compiler guide](../../COMPILER.md).
Use the [roadmap](../../ROADMAP.md) to choose work and the
[conformance guide](../../conformance/README.md) to add a regression case.

## Finding a rule

The [specification](../README.md) defines which programs are valid and
what they mean. The [diagnostic catalog](diagnostics.md) determines when
to report an error and which code, spans and fixes to use. Check a
[conformance case](../../conformance/README.md) against the specification
if they disagree.

| Question | Reference |
|---|---|
| What does a term mean? | [Glossary](glossary.md) |
| Which arguments does a builtin accept and when can it trap? | [Builtin reference](../builtins.md) |
| Which phase enforces a rule? | [Pipeline](pipeline.md) |
| How are moves, origins, loans and tasks checked? | [Ownership algorithms](checker.md) |
| How do the CPU executors handle dispatch, masks and reductions? | [Kernel lowering](kernels.md) |
| What do commands and editor requests return? | [Tool protocol](tools.md) |
| Why was a rule chosen? | [Design decisions](decisions.md) |
| What do the proofs cover? | [Ingot Core](core.md), [verification guide](verification-plan.md) and [typed graph export](core-export.md) |

## Applying the rules

If a rule is missing, specify it and add a conformance case before
implementation. Preserve diagnostic code meanings. Define a new
condition in the [catalog](diagnostics.md)
and cover each fix with a `.fixed.ingot` fixture. The [coverage table](../../conformance/README.md#what-is-covered)
lists gaps.

Treat a safe program that reads freed memory or races as a priority
soundness bug. The [verification guide](verification-plan.md) identifies
which compiler decisions have machine-checked evidence.

## Suggested reading order

1. The specification's [README](../README.md), then sections 1 to 9.
2. [glossary.md](glossary.md).
3. [pipeline.md](pipeline.md), to see where each rule is enforced.
4. Sections 10 to 16 of the specification together with [checker.md](checker.md).
5. [diagnostics.md](diagnostics.md) alongside the phase being implemented.
6. Sections 17 to 35 as the corresponding parts are reached.
