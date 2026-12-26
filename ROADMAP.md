# Roadmap

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Associated type navigation.** Resolve associated type references in
   bounds and signatures in the [language server](LSP.md#status).
   Check definition lookup, references and rename after incremental edits.
   Keep the [editor grammar](editors/README.md) in sync.
2. **Mutable chunks.** Build `chunks_mut` on [disjoint slice splitting](docs/02-memory.md).
   Verify exclusive access across successive yields, splits and calls to
   `for_each`, including partial iteration and short final chunks.
3. **Worker execution for chunks.** Share one eligibility decision between
   native lowering and `ingot cost`. Check that eligible chunk callbacks
   really overlap and that scheduler-dependent callbacks remain inline.
   Measure a complete program against its sequential version.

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
