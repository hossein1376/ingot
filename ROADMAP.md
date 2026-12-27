# Roadmap

## Compiler and runtime priorities

**Parallel iterator composition.** Add `enumerate` to
[`Split` iterators](docs/03-concurrency.md#19-par-for). Define where
numbering starts for a partially consumed input and preserve those indices
through subsequent calls to `next` and `split_at`. Check composition with
[`zip`](docs/03-concurrency.md#193-pairing-iterators) and compare sequential
and worker results. Then define error selection, cancellation and cleanup
for fallible traversal with `try_each`.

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
