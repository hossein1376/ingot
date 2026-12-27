# Roadmap

## Priority 1 — Compilation speed

Use the [phase benchmark](benchmarks/README.md#compiler-phases) to compare
fresh checks, fast and optimized builds, and single-body editor changes
on identical sources.

1. **Shorten native startup and linking.** Isolate the cost of Clang version
   checks, SDK lookup and linking an empty executable. Compare linking
   `bytehist` with stack-switch assembly supplied as source and as a prebuilt
   object. Preserve toolchain validation, reproducible artifacts and debugging.
2. **Reduce LLVM compile time.** Profile optimized builds of `linefreq`,
   `bytehist` and `mandel`. Identify expensive emitted functions and passes.
   Check executable size and runtime against the same inputs after each change.
3. **Speed up fresh checks.** Measure parsing and name resolution for the
   implicit library separately from application code. Use editor checks as
   a control. Evaluate caching against the measured cost and verify invalidation
   for source edits, overlays and target changes.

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
