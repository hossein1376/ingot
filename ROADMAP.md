# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Linux native builds (T2).** Emit ELF objects for the baseline and
   Zen 4 profiles and implement the System V AMD64 ABI (T2b). Bring up
   linking, startup, memory, stack switching, threads and I/O (T2c).
   Extend [local Linux tests](COMPILER.md#local-linux-tests) to C interop,
   conformance and reproducibility in both build modes (T2d). Validate
   specialized instructions and performance on matching hardware.
2. **Multi-worker scheduling.** Give parking tasks a cross-worker wakeup
   protocol (R4f) before adding work stealing (R4g). Test simultaneous wakeup,
   cancellation, join and shutdown. Extend the [scheduler proofs](proofs/core/scheduler.md)
   for changes to task ownership and retirement. Preserve seeded single-worker
   replay and measure scaling on small and large jobs.

## Further work

- **Language and libraries.** Investigate bounds on associated types such as
  `S.Item` for `S: Split`. Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Add borrow queries and inlay hints
  to the [language server](LSP.md#status). Resolve associated types in navigation
  and support renaming import aliases and modules. Expose closure captures
  in [native debuggers](docs/impl/pipeline.md#m4-source-debugging).
- **More targets.** Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
- **Profiling.** Add [execution counts and profile reports](docs/impl/pipeline.md#10-profiling-planned-not-specified)
  before using profiles to guide optimization.
