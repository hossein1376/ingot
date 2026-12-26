# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Directory usage (`idu`).** Exercise the [task scheduler](docs/std/sched.md#multiple-dispatchers)
   on uneven directory trees. Add non-following filesystem metadata,
   a serial traversal, bounded parallel traversal and a standalone CLI.
   Compare counts, errors, resource usage and elapsed time on macOS and Linux.
2. **Associated type bounds.** Express requirements such as `S.Item: Send`
   for `S: Split`. Check the same constraints at generic definitions,
   calls and concrete instantiations. Use a generic parallel iterator
   as the first library client.

## Further work

- **Language and libraries.** Extend [parallel iterators, synchronization,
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
