# Roadmap

## Priority 1 — Runtime performance

**Track regressions.** Repeat the [runtime benchmarks](benchmarks/README.md#measurements)
and [masked loop controls](benchmarks/README.md#masked-loop-lowering) on
native Linux hardware. Keep raw samples and toolchain versions. Establish
per-machine variability before setting budgets. Use local Linux containers
for correctness checks.

## Priority 2 — Compilation speed

**Measure repeated native builds.** Use the [dependency benchmark](benchmarks/README.md#shared-and-transitive-dependencies)
to measure how much LLVM work repeats after a small edit. Compare a
project-local prototype with clean builds, including changes to the compiler,
target, flags, toolchain, dependency graph and sources. Check output and
runtime performance before trading cross-package optimization for faster builds.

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
