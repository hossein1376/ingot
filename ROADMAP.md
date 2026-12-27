# Roadmap

## Priority 1 — Runtime performance

1. **Profile masked SIMD loops.** Use the [execution baseline](benchmarks/README.md#simd-and-parallel-execution)
   to isolate mask conversions, counter updates and loop exit tests. Check
   any general lowering change on uniform and divergent loops, short runs
   and partial batches before measuring worker scaling again.
2. **Track regressions.** Keep raw samples and toolchain versions. Repeat
   on native Linux hardware and establish per-machine variability before
   setting budgets. Use local Linux containers for correctness checks.

## Priority 2 — Compilation speed

**Measure dependency costs across edits.** Use the [fresh check baseline](benchmarks/README.md#phase-6-declaration-checking)
as a control. Benchmark applications with shared and transitive dependencies.
If unchanged packages dominate, try project-local reuse first. Compare with
clean builds after changes to the compiler, target, dependency graph, sources
and editor overlays before considering a shared package cache.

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
