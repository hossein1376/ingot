# Roadmap

## Compiler and runtime priorities

**Execution profiles.** Add [execution counters and profile reports](docs/impl/pipeline.md#10-profiling-planned-not-specified)
for functions, loops, surviving checks and allocations. Attribute counts
to source locations and concrete generic instances. Check counts across
worker threads and compare reports with `ingot cost` on existing programs
before using profiles to guide optimization.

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
