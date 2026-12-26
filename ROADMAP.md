# Roadmap

## Next up — native formatting on M4

Make the formats accepted by `ingot check` work in fast builds, optimized
builds and `ingot cost`. Start with `@debug("{:.2}", 1.5)`. Use the
[formatting rules](docs/05-tooling.md#35-standard-library-outline) and
[format tests](conformance/format/) to drive each change.

| Order | Work | Completion criteria |
|---|---|---|
| R5a | Float precision, width, alignment and zero padding | Specify rounding, precision limits and special values. Preserve the precision digits in the [shared parser](crates/sema/src/format.rs). Check exact bytes for `f32` and `f64` through both `@format` and `@debug`, including negative zero and rounding across a digit boundary. |
| R5b | User-defined `Format` | Give [`Formatter`](std/fmt.ingot) a writer and first-error handling. Call the selected implementation exactly once, including for nested values. Test partial writes and failure inside a custom printer. |
| R5c | Structural output | Define the missing representations and implement field widths for the remaining [value types](docs/std/plan.md#standard-output-and-formatting). Test vectors, masks, private fields and nested values across modules. |
| R5d | Agreement between checking and native compilation | Audit accepted programs that still reach unsupported lowering. Replace [expected build failures](crates/driver/tests/test_cmd.rs) with regression tests as each gap closes. Check output, diagnostics and traps in both modes. Test that the native linker receives libraries and frameworks declared in the manifest. |

## Compiler and runtime priorities

Work through these in order. Use [existing applications](README.md#examples)
for regression tests and measurements.

1. **Builtin contracts.** Publish a reference covering signatures, constant
   evaluation, safety requirements and traps. Resolve the [integer and vector
   overloads](docs/impl/pipeline.md#11-known-gaps-in-this-document). Test the
   checker, constant evaluator and native output against the same cases.
2. **Performance tools.** Implement `ingot asm FILE --fn NAME` and
   `ingot bench [PATH] [--filter TEXT]` following the [tool protocol](docs/impl/tools.md).
   Handle generic instances and fully inlined functions explicitly. Check
   benchmark selection, iteration counts and timings. Include hardware counters
   only where available.
3. **Worker eligibility and I/O.**
   - **R4c** — Extend the [worker classifier](crates/cfg/src/worker.rs) to
     bounded aggregate arguments and results. Account for wrapper copies
     and stack space. Exercise both pool and cooperative execution.
   - **R4d** — Classify eligible concrete generic instances. Check the
     generated route against `ingot cost` for each instance.
   - **R4e** — Add task-aware stream and file operations. Test cancellation,
     short transfers and buffer lifetimes while another task makes progress.
4. **Linux native builds (T2).** Isolate target layout, ABI, object format,
   linking and debug output. Define a portable x86-64 baseline alongside
   `x86_64-linux-znver4`. Bring up ELF and the System V AMD64 ABI, then
   process startup, memory, stack switching, threads and I/O. Run C interop,
   conformance and reproducibility tests on Linux in both build modes.
5. **Multi-worker scheduling.** Give parking tasks a cross-worker wakeup
   protocol (R4f) before adding work stealing (R4g). Test simultaneous wakeup,
   cancellation, join and shutdown. Extend the [scheduler proofs](proofs/core/scheduler.md)
   for changes to task ownership and retirement. Preserve seeded single-worker
   replay and measure scaling on small and large jobs.

## Further work

- **Language and libraries.** Investigate bounds on associated types such as
  `S.Item` for `S: Split`. Extend [parallel iterators, synchronization,
  containers, text, filesystem and networking](docs/std/plan.md#module-notes),
  including IPv6 and UDP.
- **Developer tools.** Add source types and local variables to debug output.
  Extend [editor support](LSP.md#status) with references, rename and formatting.
  Update the [grammar](editors/README.md) for builtin calls and contextual `spawn`.
- **More targets.** Add Windows x64 (T3) with PE/COFF, the Microsoft ABI and
  I/O completion ports. Define structured kernel lowering for Metal and Vulkan
  (G1) and compare results against the CPU executors.
- **Profiling.** Add [execution counts and profile reports](docs/impl/pipeline.md#10-profiling-planned-not-specified)
  before using profiles to guide optimization.
