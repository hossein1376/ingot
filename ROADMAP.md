# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Multi-worker scheduling (R4f).** Support cross-worker wakeup,
   cancellation, join and shutdown. Extend the [scheduler proofs](proofs/core/scheduler.md)
   for task ownership and retirement. Preserve seeded single-worker replay.
2. **Work stealing (R4g).** Balance unstarted tasks across dispatchers.
   Check that each task has one owner and resumes on the same worker.
   Measure scheduling overhead and scaling on small and large jobs.

## Further work

- **Language and libraries.** Investigate bounds on associated types such as
  `S.Item` for `S: Split`. Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Add borrow queries and inlay hints
  to the [language server](LSP.md#status). Resolve associated types in navigation
  and support renaming import aliases and modules. Expose closure captures
  in [native debuggers](docs/impl/pipeline.md#m4-source-debugging).
- **More targets.** Run the [Linux hardware checks](COMPILER.md#local-linux-tests)
  on a physical Zen 4 processor. Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
- **Profiling.** Add [execution counts and profile reports](docs/impl/pipeline.md#10-profiling-planned-not-specified)
  before using profiles to guide optimization.
