# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Associated type bounds.** Express requirements such as `S.Item: Send`
   for `S: Split`. Check the same constraints in generic bodies, calls
   and concrete instances. Cover forwarding, explicit type arguments,
   diagnostics and formatting.
2. **Generic parallel iteration.** Add a reusable `std.par.for_each`
   over `Split` and test it with borrowed chunks and user-defined iterators.
   Compare instance selection, native behavior and `ingot cost`.
3. **Associated type navigation.** Resolve associated type references in
   bounds and signatures in the [language server](LSP.md#status).
   Check definition lookup, references and rename after incremental edits.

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
