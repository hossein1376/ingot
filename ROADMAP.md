# Roadmap

## Next — Reduce the cost of a native rebuild

1. Extend [compiler timings](docs/impl/tools.md#compiler-timings) to separate
   mandatory inlining, bitcode extraction, object reuse, compilation and
   stack-switch assembly. Show which work delays the next executable.
   Account for overlapping jobs only once in elapsed time.
2. Run the [native edit benchmark](benchmarks/README.md#incremental-native-builds)
   on a small CLI and the shared dependency graph. Compare ordinary builds,
   new sessions and warm sessions in fast and optimized modes. Include
   unchanged sources, body edits and layout changes. Check how much time
   remains in the front end, linking and debug output when all objects
   are reused.
3. Optimize the largest repeatable cost across projects. Keep the change
   only if real edits get faster beyond run-to-run variation. Check that
   cold and warm sessions agree on diagnostics, binaries and debug data,
   including after an invalid edit and recovery.

Track executable size and runtime alongside edit time. Keep incremental
builds opt-in and use ordinary builds for release comparisons. Revisit
partition boundaries only if profiling shows hot calls crossing them.
Defer a persistent package cache until measurements justify its cost.

## Then — Profile parsing and sorting

Use the [four-language comparisons](benchmarks/README.md#sorting-and-json-parsing)
to identify costs shared by multiple programs.

1. **JSON parsing.** Separate input, scanning, string decoding, tree
   construction and traversal. Compare nested objects, integers and escaped
   strings. Verify any improvement in both the parser benchmark and
   `jsonlcheck`, including rejection of malformed input.
2. **Byte sorting.** Separate reading and writing long rows from sorting
   them in memory. Compare common prefixes with common suffixes to isolate
   comparison cost. Check short, duplicate and binary keys for regressions.

Prefer compiler or library changes that also help an independent workload.
Distinguish algorithm differences from code generation costs before
changing the compiler. Move on to L7 if gains are confined to one fixture.

## Developer tools — L7 borrow explanations

1. Implement [`ingot query borrows FILE:LINE`](docs/impl/tools.md#ingot-query-borrows-fileline)
   from the checker's live loans and origins. Report what keeps each loan
   alive even when the function fails ownership checking.
2. Verify explanations across joins, loops, retained loans and two-phase borrows.
3. Add incremental queries to `ingot serve` and compare unsaved edits with fresh checks.
4. Show borrow information in hover and optional inlay hints in the [language server](LSP.md#status).

## When native Linux hardware is available

Run the [Linux hardware checks](COMPILER.md#local-linux-tests) on a physical
Zen 4 processor. Repeat the [runtime benchmarks](benchmarks/README.md#measurements),
[masked loop controls](benchmarks/README.md#masked-loop-lowering) and native
edit measurements. Save raw samples and toolchain versions. Establish
per-machine variability before setting regression budgets. Use local Linux
containers for correctness checks.

## Further work

- **Language and libraries.** Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Support renaming import aliases and modules. Expose closure captures
  in [native debuggers](docs/impl/pipeline.md#m4-source-debugging).
- **More targets.** Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
