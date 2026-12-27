# The bootstrap compiler

Start with the [language specification](docs/README.md) for semantics and
the [implementation reference](docs/impl/README.md) for algorithms and
diagnostics. This guide maps those rules to the Rust compiler and its tests.
See [supported targets](README.md#platforms) and the [roadmap](ROADMAP.md)
for platform support and priorities. Use the [performance baseline](benchmarks/README.md)
to compare compiler changes and native programs on the same machine.

## Working rules

1. Resolve ambiguous or conflicting language rules in the specification
   before choosing a behavior in code. Fix tests that disagree with it.
2. Start with a small reproducer. Add a [conformance case](conformance/README.md)
   before emitting a new diagnostic, trap or fix. Include a `.fixed.ingot`
   result for a fix. Never special-case a fixture's path, function or variable.
3. Preserve independent diagnostics. Poison an invalid declaration or
   expression to suppress cascading errors. Report missing compiler support
   explicitly with exit status 2. Never substitute a guessed type or value.
4. Keep output deterministic. Use ordered collections or sort before emitting
   diagnostics, instances, reports or IR.
5. Keep the bootstrap implementation portable to Ingot. Use arenas and indices
   for graphs, prefer enums where they suffice, and avoid `Rc`, `Arc`, `async`,
   macros beyond derives and external dependencies.

## Where to make a change

The [driver pipeline](crates/driver/src/pipeline.rs) coordinates the
[compiler phases](docs/impl/pipeline.md#1-phases). Start at the first phase
where the observed result differs from the specification.

| Concern | Implementation | Focused tests |
|---|---|---|
| Packages, targets, manifests and source overlays | [Loader](crates/driver/src/loader.rs), [manifests](crates/driver/src/manifest.rs), [profiles](crates/targets/src/lib.rs), [target expressions](crates/sema/src/target.rs) | [Packages](crates/driver/tests/packages.rs), [overlays](crates/driver/tests/overlays.rs) |
| Syntax, spans and diagnostics | [Syntax](crates/syntax/src/), [diagnostics](crates/diag/src/), [fixes](crates/driver/src/fix.rs) | [Conformance](conformance/README.md#markers), [formatter](crates/driver/tests/fmt.rs) |
| Resolution, signatures, type properties and body checking | [Semantic analysis](crates/sema/src/), [typed bodies](crates/sema/src/typed.rs) | [Declaration checks](crates/sema/src/tests6.rs), [body checks](crates/sema/src/tests7.rs) |
| Control flow, checks and constants | [Lowering](crates/cfg/src/lower.rs), [interpreter](crates/cfg/src/eval.rs), [check removal](crates/cfg/src/removal.rs) | [CFG snapshots](crates/driver/tests/cfg_golden.rs), [constants](crates/driver/tests/consteval_entries.rs), [costs](conformance/cost/) |
| Ownership and concurrency | [Checker](crates/cfg/src/check/), [worker eligibility](crates/cfg/src/worker.rs) | [Loans](crates/driver/tests/ownership_loans.rs), [tasks](crates/driver/tests/ownership_tasks.rs), [worker execution](crates/driver/tests/test_cmd/task_workers.rs) |
| Specialization, LLVM IR and linking | [Instances](crates/cfg/src/instances.rs), [code generation](crates/codegen/src/lib.rs), [LLVM driver](crates/codegen/src/llvm.rs) | [Instances](crates/driver/tests/instances.rs), [IR and C interop](crates/driver/tests/codegen_ir.rs), [reproducibility](crates/driver/tests/reproducible.rs) |
| Commands and editor requests | [CLI](crates/driver/src/main.rs), [server](crates/driver/src/serve.rs), [incremental checks](docs/impl/pipeline.md#incremental-editor-checks), [LSP adapter](crates/lsp/src/) | [CLI](crates/driver/tests/cli.rs), [server](crates/driver/tests/serve.rs), [reuse across edits](crates/driver/src/pipeline/incremental/tests.rs) |
| Compiler timings | [Phase clock](crates/diag/src/timings.rs), [timing protocol](docs/impl/tools.md#compiler-timings) | [Timing tests](crates/driver/tests/cli/timings.rs), [phase benchmark](benchmarks/README.md#compiler-phases) |
| Execution profiles | [Counters and file format](crates/codegen/src/profile.rs), [report](crates/driver/src/reports/profile.rs), [aggregation proof](proofs/core/profile-counts.md) | [Profile CLI and worker tests](crates/driver/tests/cli/profile.rs), [example workloads](scripts/profile_examples.py) |

## Front end and constant evaluation

The resolver assigns a `DefId` to each declaration. Each module has separate
type and value namespaces. Types are interned and compared by `TypeId`.
[Signatures](crates/sema/src/sigs.rs) include generic bounds, error types
and borrow flow. [Type properties](crates/sema/src/props.rs) are computed
over the declaration graph before body checking.

The body checker records types, receiver adjustments, selected implementations,
conversions, captures and iteration modes in `TypedBody`, keyed by the original
syntax IDs. Lowering reads the high-level IR and these decisions. A failed body
skips lowering and ownership analysis. Builtin interfaces live in
[`builtin.ingot`](crates/sema/src/builtin.ingot). A diagnostic pointing into
this hidden module indicates a compiler error.

For an `@` builtin, check the [builtin reference](docs/builtins.md) and
the [lexer inventory](crates/syntax/src/lexer.rs). Exercise one expression
in a constant initializer and in both native build modes, as in the
[integer vector cases](conformance/simd/integer_math.ingot).

[Constant evaluation](docs/impl/pipeline.md#46-constant-evaluation) has two paths.
The [direct evaluator](crates/sema/src/consteval.rs) handles simple expressions.
For calls and control flow, the driver supplies a CFG interpreter through
[the interpreter interface](crates/sema/src/interp.rs). This keeps semantic
analysis independent of lowering. The factory caches lowered bodies across
evaluations. Each evaluation owns its counters and explicit frame stack.
Nested evaluations inherit call depth so a chain cannot evade the recursion
limit. Check E0806–E0808 and E0812 in the [catalog](docs/impl/diagnostics.md)
when changing traps, resource limits or cycles.

## Control flow and ownership

Keep the three graph uses distinct.

- **Lowering.** `Analysis.cfgs` holds a [control-flow graph](crates/cfg/src/model.rs)
  for each checked body, including closures and `par for` bodies. Constant
  evaluation uses separate graphs. The [validator](crates/cfg/src/validate.rs)
  checks block targets, local storage and use within lifetime.
- **Ownership.** [Phase 9](crates/cfg/src/check/mod.rs) reads the lowered graphs.
  [Moves](crates/cfg/src/check/moves.rs) track initialization and outstanding
  obligations per path and variant. [Origins](crates/cfg/src/check/origins.rs)
  propagate retained loans through places and calls. [Loan checks](crates/cfg/src/check/loans.rs)
  combine those origins with backward liveness. [Task checks](crates/cfg/src/check/tasks.rs)
  enforce `Send`, `Sync` and capture rules.
- **Check removal.** Phase 10 writes a separate copy to `Analysis.removed_cfgs`.
  The original graph remains available for dumps and [proof replay](docs/impl/core-export.md).
  The [guaranteed removals](docs/05-tooling.md#31-cost-reports-and-guaranteed-check-removal)
  must hold before LLVM optimization.

When editing [lowering](docs/impl/pipeline.md#5-the-cfg) or the
[checker](docs/impl/checker.md), preserve these interactions.

- Evaluate assignment indices before the value and perform destination checks
  before the store. A compound assignment reads the destination after the value.
- Copy applicable deferred actions to each exit in reverse registration order.
  Preserve both registration and exit spans. An error leaving a scope cancels
  it before waiting. Keep the scope alive until its children finish.
- Check exclusive receiver reservations at creation and activation. A borrow
  of a container can keep the loans it holds live. Test joins, back edges,
  nested arguments and both outcomes of fallible calls.
- At joins, keep only bounds valid on every incoming path. Invalidate facts
  about overlapping places on mutation and exclusive borrow, including the
  activation of a reserved borrow. Keep indexed SIMD and dispatch checks
  required by §31.

The [verification guide](docs/impl/verification-plan.md) explains when to
extend the [Rocq proofs](proofs/core/README.md). They cover specific contracts
and exported graphs. A new safety assumption or check removal needs its own
argument and regression case.

## Target profiles

The [target catalog](crates/targets/src/lib.rs) pairs a platform's layout,
ABI, object format, linker, debug format and LLVM triple with CPU features
and instruction selection. The [front end](crates/sema/src/target.rs) uses
the selected profile for `when`, constants and expressions. The [native
backend](crates/codegen/src/llvm.rs) checks whether it can implement that
profile on this host. Keep `ingot targets` and the lowering and linking
entry points in agreement.

### Local Linux tests

On x86-64 Linux, install `clang-22`, `llvm-22`, GNU binutils, glibc
development files and the GCC runtime and startup objects. Run
[`scripts/linux_native.sh`](scripts/linux_native.sh) from the checkout.

On Apple silicon use [Apple container](https://github.com/apple/container)
with Rosetta. Start the service and prepare a local Debian 12 image once.

```sh
container system start
scripts/prepare_linux.sh
scripts/test_linux.sh --native
```

[Setup](scripts/prepare_linux.sh) fetches the Rust image and uses the Mac's
network for Debian and [LLVM](https://apt.llvm.org/) packages. APT checks
the signed indices and package digests in an isolated VM. The resulting
image contains Rust, Clang and the LLVM tools. Set `INGOT_LINUX_IMAGE` to
use a different local tag for both commands. Tests run offline with no
host mounts. Use `container system stop` afterward if you started it here.

The native checks run the compiler on Linux, verify the CLI and
[debug information](#reproducible-output), compare independent builds
and require every [conformance case](conformance/README.md) to pass.
Run and trap cases exercise both pipelines. The SIMD check inspects
a wide tail load in both profiles and runs the baseline. Zen 4 execution
requires a matching Linux processor with AVX-512 enabled. Run the same
native script on that machine for the hardware check.

**Cross builds.** For `ingot build --target x86_64-linux-baseline` or
`x86_64-linux-znver4` on macOS, set two absolute paths.

- `INGOT_LINUX_SYSROOT` points to an x86-64 glibc sysroot. Include PIE
  startup objects, the dynamic loader, libc, libm, pthread and libgcc.
- `INGOT_LINUX_LD` points to an ELF linker such as `ld.lld`.

`ingot targets --json` reports missing prerequisites. Object-only builds
need only LLVM. With Homebrew's `llvm@22` and `lld@22`, run
[`scripts/test_linux.sh`](scripts/test_linux.sh) without arguments for a
focused cross-build check. It extracts a temporary sysroot from the Rust
image and uses the Mac's LLVM to build both profiles. In the container
`readelf` checks the ELF headers, GCC builds independent C callers and the
baseline programs exercise traps, task switching, workers, memory, file
and stream I/O and TCP cancellation. The [test helper](crates/driver/examples/linux_tests.rs)
cross-builds selected test tables for isolated execution in the VM.

## Changing the standard library

Native builds type-check the implicit standard library and lower bodies
on demand for the verified revision. Edited libraries take the eager path
so unused bodies still get diagnostics. After changing library sources or
the manifest, [verify every target and refresh the source digest](docs/impl/pipeline.md#implicit-standard-library).
Use [compiler timings](docs/impl/tools.md#compiler-timings) to check the
number of bodies lowered.

## The back end

[Instance discovery](docs/impl/pipeline.md#6a-instance-discovery-phase-11a)
chooses roots by command. If a function is missing from native output,
check its root and all transitive calls, including generated helpers.

| Command | Roots |
|---|---|
| `check`, `cost --fast` | Concrete source functions, tests and initializers in checked packages |
| `build`, `run` | Root entry point and exports, plus required runtime helpers |
| `build --emit=obj` | Root `main` if present, exports and their dependencies, without process startup |
| `test` | Test blocks of the root package or requested module |
| `bench` | Matching benchmark blocks of the root package or requested module |
| `asm` | Native build roots for an executable. For a library, discover instances from concrete functions and retain the requested instances |
| `cost` | Checked roots for source costs. Native build roots for optimization, or concrete functions in a library without `main` |

Both native modes use the same LLVM IR. `--fast` selects `-O0` and the
default selects `-O2`. Use upstream LLVM 22 from Homebrew's `llvm@22` on
macOS or `clang-22` on Linux. Apple's system clang uses a different IR dialect.
Native builds read Clang's version from the compilation itself (`-v`) and
reject an unexpected version before linking or publishing an object.
`ingot targets` still needs a separate `--version` probe.

[Incremental build sessions](docs/impl/pipeline.md#native-build-sessions)
also require LLVM 22's `llvm-extract` alongside Clang. Use the
[native edit benchmark](benchmarks/README.md#incremental-native-builds)
to compare whole-program compilation, cold sessions and object reuse.

- Follow the [code generation requirements](docs/impl/pipeline.md#7-code-generation-requirements)
  for overflow, pointer arithmetic, floating point and aliasing. Avoid
  fast-math flags, `inbounds` on `@offset` and unproved overflow flags.
  A shared reference to a value with interior mutability can observe writes.
- Closures carry their captures. Dynamic interface values pair a data pointer
  with a method table. Foreign calls, exports and callbacks use the
  [same signature](crates/codegen/src/c_abi.rs) for each platform, including
  [System V AMD64 register allocation](crates/codegen/src/c_abi/sysv.rs).
  Worker argument records have
  [separate eligibility rules](docs/impl/pipeline.md#worker-eligibility-for-spawn).
- For output differences, trace the [format parser](crates/sema/src/format.rs),
  [field lowering](crates/codegen/src/format.rs), [structural printers](crates/codegen/src/show.rs)
  and [runtime writers](docs/std/rt.md#1-core). Preserve single evaluation,
  module visibility and the first write failure.

### Inspecting performance

The [assembly](crates/codegen/src/assembly.rs) and
[cost](crates/codegen/src/cost.rs) reports use the [same compiler flags](crates/codegen/src/llvm.rs) as an optimized build.
Check the symbol on a `cost` frame to inspect one generic instance.
An executable can contain an inlined call without a standalone callee.

The [test and benchmark driver](crates/driver/src/test_cmd.rs) builds
one executable per invocation, runs one process per block and keeps
program output separate from measurements. Check
[selection, counts and failures](crates/driver/tests/test_cmd/performance.rs)
when changing the [tool protocol](docs/impl/tools.md).

### SIMD and kernels

[Vector lowering](crates/codegen/src/simd.rs) uses fixed-width LLVM vectors.
Comparisons produce predicates. Stored masks use one byte per lane, with
lane zero supplying bit zero. Preserve the original shift count until it has
been checked. Floating-point sums use the specified pairwise tree. Use
`llvm.minimumnum` and `llvm.maximumnum` for the NaN and signed-zero rules.

Check full accesses against `len - lanes` to avoid index overflow. Tail
accesses allow `i == len` and touch only the active prefix. Check indexed
bounds (T14) before duplicate scatter indices (T15) and both before any
write. See [guard-page tests](conformance/simd/store.ingot) and
[gather and scatter](conformance/simd/gather_scatter.ingot).

[CPU dispatch](docs/impl/kernels.md) checks the captured domain and buffers
once (T16). `exec.seq` runs the scalar body. `exec.simd` widens the checked
graph directly, including helpers. `exec.par` distributes SIMD chunks and
combines partial results in chunk order. Compare executors on empty ranges,
tails, divergent loops and neighbor reads across chunk boundaries. Integer
results and floating results outside reductions must agree across executors.

### Linking and runtime

The [build driver](crates/driver/src/build.rs) resolves assembly paths from
[the standard library manifest](std/ingot.toml). On M4 a program that
references [the stack switch](std/sys/switch.s) assembles it alongside
LLVM compilation. The linker gets both objects from the build's private
directory. Each build reads the current assembly source. Linux keeps the
assembly in the Clang link command. The build summary lists the manifest
inputs, including libraries and frameworks for the selected target.

The [runtime](std/sys/rt.ingot) supplies program, test and benchmark entry points,
trap reporting and scheduler services. [Dispatchers](docs/std/sched.md#multiple-dispatchers)
share the scheduler lock. Each child resumes only on the dispatcher that
started it. CPU helpers execute eligible nonparking tasks. Keep stack probes
in sync with the 16 KiB guard pages on M4 and 4 KiB on Linux. Check
[cross-worker wakes and guard faults](crates/driver/tests/test_cmd/scheduler_workers.rs)
alongside stack reuse and allocation failure.

### Reproducible output

[Debug metadata](crates/codegen/src/debug.rs) carries function names and
package-relative source positions. The [LLVM driver](crates/codegen/src/llvm.rs)
compiles `module.ll` to `module.o` in a private directory. On macOS it strips
the staging prefix with `-oso_prefix`, clears the object timestamp with
`ZERO_AR_DATE=1` and runs `dsymutil` before removing the object. Linux
keeps DWARF in the ELF executable and uses a content-based build ID.
Compare the executable, LLVM input and any dSYM bundle across directories.
Keep the executable name fixed because macOS uses it as the signing identifier.

## Verification

Start with the test closest to the change. For example, for a formatting change
run these commands from the repository root after [building Ingot](README.md#trying-it).

```sh
target/release/ingot conformance conformance/format
cargo test --release --locked -p ingot-driver --test test_cmd -- format
```

For native changes, check run and trap cases in both modes. Compare
[`cost --fast` and `cost`](docs/impl/tools.md#optimized-costs) when the change
affects checks or optimization. Inspect the generated IR when instruction
selection matters. Use [reproducibility tests](crates/driver/tests/reproducible.rs)
for changes to metadata or linking.

Before declaring a milestone complete, run [`scripts/verify.sh`](scripts/verify.sh).
It checks Rust formatting, Clippy, workspace tests, the [conformance passing
list](crates/driver/tests/expected_pass.txt) and deterministic diagnostics.
Review changes to the passing list and golden files against the specification.
