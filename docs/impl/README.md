# Implementing Ingot

These documents are for whoever writes an Ingot compiler, runtime or tool. They are
written so that an agent can follow them without having been part of the design.

## Which document says what

| Document | Role | Wins a conflict against |
|---|---|---|
| [The specification](../README.md) (`docs/01` to `05`, `grammar.md`) | Defines the language: what programs mean and which are rejected | everything below |
| [glossary.md](glossary.md) | One definition per term, with the section that owns it | nothing: it only points |
| [diagnostics.md](diagnostics.md) | Every error code and trap: the exact condition, the primary span, related spans, the fix | the specification's wording of *when* an error is reported, never *whether* |
| [pipeline.md](pipeline.md) | Compiler phases, what each may assume, required behavior that is not about language meaning (ordering, determinism, recovery, lowering, code generation) | nothing in the specification |
| [kernels.md](kernels.md) | Dispatch checks, indexing, sequential execution and masked SIMD batches | nothing in the specification |
| [checker.md](checker.md) | The ownership checker as algorithms over a control-flow graph | nothing: it must accept and reject exactly what sections 10 to 13 and 18 to 20 say |
| [decisions.md](decisions.md) | Why the rules changed since the first draft: each decision of the design reviews, its reason, what was rejected, and the open risks | nothing: it only explains |
| [core.md](core.md) | Design for the next compiler and the scope of the first machine-checked proofs | nothing in the current specification |
| [verification-plan.md](verification-plan.md) | Compiler handoff, proof priorities and criteria for language changes | nothing in the current specification |
| [tools.md](tools.md) | What every command prints in `--json` mode, the query commands, server mode, and how editor adapters map onto them | nothing in the specification |
| [../../conformance/](../../conformance/README.md) | Programs with an expected outcome | nothing: a test that disagrees with the specification is a bug in the test |

**The specification is the only source of language rules.** These documents do not
restate rules. They add what an implementer needs and the specification leaves open:
codes, spans, order, algorithms, representation.

## Rules for implementers

1. **When the specification is silent or contradicts itself, stop and fix the
   specification.** Do not pick a behavior in code. Add the rule to the specification,
   add a conformance test, then implement. Two compilers that each guessed will not
   agree.
2. **A diagnostic code is never reused and never changes meaning.** A new condition gets
   a new code in [diagnostics.md](diagnostics.md) before it is emitted.
3. **Give every code a conformance test that expects it** and every fix a
   `.fixed.ingot` test. The [coverage table](../../conformance/README.md#what-is-covered)
   lists the remaining gaps.
4. **The bootstrap checker has no soundness proof.** [checker.md](checker.md)
   states the invariants it must keep. If the checker accepts a safe program
   that reads freed memory or races, report it as a soundness bug in the
   specification or checker. These bugs take priority.
5. **The earliest conformance tests predate the compiler.** Expect
   mistakes in it. When a test looks wrong, check it against the specification and fix
   whichever is wrong.

## Suggested reading order

1. The specification's [README](../README.md), then sections 1 to 9.
2. [glossary.md](glossary.md).
3. [pipeline.md](pipeline.md), to see where each rule is enforced.
4. Sections 10 to 16 of the specification together with [checker.md](checker.md).
5. [diagnostics.md](diagnostics.md) alongside the phase being implemented.
6. Sections 17 to 35 as the corresponding parts are reached.

## Status of this set

These rows describe the documents. For implemented features and outstanding work,
see the [roadmap](../../ROADMAP.md) and [compiler steps](../../COMPILER.md#steps).

| Part | State |
|---|---|
| Glossary | complete for sections 1 to 35 |
| Diagnostic catalog | covers every "error" and "trap" the specification names |
| Pipeline | covers the front end, ownership, lowering, code generation and runtime boundary. [Section 11](pipeline.md#11-known-gaps-in-this-document) lists open design questions. |
| Checker algorithms | moves, linear values, loans, origins, scopes. Kernel checking is a list of rules, not an algorithm |
| Tool protocol | command output and editor requests are specified in [tools.md](tools.md). The [tooling specification](../05-tooling.md) defines formatter layout in §34. |
| Conformance tests | [Coverage and known failures](../../conformance/README.md) |
