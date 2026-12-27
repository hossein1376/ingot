# Roadmap

## Priority 1 — Compilation speed

1. **Measure repeated standard-library work in fresh checks.** Break down
   parsing, name resolution and declaration checking by package. Identify
   which results can be reused across invocations and what depends on the
   target, library sources or application.
2. **Reduce the fixed cost of small compilations.** Test reuse against
   clean checks after target switches, library edits and editor overlays.
   Compare cold and warm runs on the [example suite](benchmarks/README.md#phase-10-check-removal),
   including peak memory and [native build times](benchmarks/README.md#reproduce).

## Priority 2 — Runtime performance

1. **Close the long-key gap in `linefreq`.** Separate scanning, hashing,
   copying, allocation and output costs for 1,024-byte keys. Keep short,
   empty and repeated lines as controls. Then test independent histogram
   accumulators on skewed `bytehist` inputs and check the cost on broad inputs.
2. **Expand the comparisons.** Add sorting and parsing, then measure SIMD
   and parallel execution separately from scalar runs. Match inputs, output
   bytes, worker counts and floating-point rules. Include peak memory and
   executable size alongside wall time.
3. **Track regressions.** Keep raw samples and toolchain versions. Repeat
   on native Linux hardware and establish per-machine variability before
   setting budgets. Use local Linux containers for correctness checks.

## Next developer milestone — L7

1. Implement [`ingot query borrows FILE:LINE`](docs/impl/tools.md#ingot-query-borrows-fileline)
   from the ownership checker's live loans and origins.
2. Verify explanations across joins, loops, retained loans and two-phase borrows.
3. Add incremental queries to `ingot serve` and compare unsaved edits with fresh checks.
4. Show borrow information in hover and optional inlay hints in the [language server](LSP.md#status).

## Further work

- **Language and libraries.** Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Support renaming import aliases and modules. Expose closure captures
  in [native debuggers](docs/impl/pipeline.md#m4-source-debugging).
- **More targets.** Run the [Linux hardware checks](COMPILER.md#local-linux-tests)
  on a physical Zen 4 processor. Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
