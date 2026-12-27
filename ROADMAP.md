# Roadmap

## Compiler and runtime priorities

**Map insertion.** Investigate the [second hash and probe on a miss](packages/linefreq/README.md#lookup-cost)
in `linefreq`. Test whether a borrowed-key insertion path can reuse the
first lookup while preserving allocation-free hits, key ownership on
failure and insertion order. Compare ordinary builds on duplicate-heavy
and all-distinct inputs before changing the API.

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
