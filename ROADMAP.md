# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Worker execution for chunks.** Distribute eligible `par for` loops
   over `chunks` and `chunks_mut` by remaining chunk index. Share one
   eligibility decision between native lowering and `ingot cost`. Check
   that callbacks overlap and scheduler-dependent code stays inline.
2. **Library calls.** Extend the same decision to direct `for_each` calls.
   Check eligible and ineligible callbacks sharing a generic instance.
3. **End-to-end measurement.** Build a complete program that uses disjoint
   writes. Compare results and throughput against its sequential version.

## Further work

- **Language and libraries.** Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Add borrow queries and inlay hints
  to the [language server](LSP.md#status). Support renaming import aliases
  and modules. Expose closure captures
  in [native debuggers](docs/impl/pipeline.md#m4-source-debugging).
- **More targets.** Run the [Linux hardware checks](COMPILER.md#local-linux-tests)
  on a physical Zen 4 processor. Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
- **Profiling.** Add [execution counts and profile reports](docs/impl/pipeline.md#10-profiling-planned-not-specified)
  before using profiles to guide optimization.
