# Native performance baseline

Use [the harness](../scripts/bench_baseline.py) to measure the cost of building
an application and running the resulting executable. The default suite runs
the [line counter](../examples/linefreq), [histogram](../examples/bytehist)
and [Mandelbrot renderer](../examples/mandel). The [empty program](empty)
helps isolate work common to every build. Separate runs cover the
[line sorter](../examples/isort), [JSON parser](../packages/json) and
[SIMD and parallel rendering](#simd-and-parallel-execution).
The adjacent C++, Rust and Go sources implement the measured paths.

## Reproduce

Build the compiler once. Run on an idle machine with Python 3.9+, LLVM 22,
Rust with edition 2024 support and Go. Set `CXX` if necessary. The defaults
are Homebrew's `llvm@22` on M4 and `clang++-22` on x86-64 Linux.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_baseline.py --build-rounds 9 --rounds 15 --output target/baseline.json
```

- To compare compilers, save the earlier release binary and pass
  `--compare-ingot PATH`. Both use the same snapshot of the current programs
  and standard library. The `base` columns isolate the compiler change.
- To compare application revisions, build the older programs with the same
  compiler and put the optimized executables in one directory, named
  `linefreq`, `bytehist`, `mandel`, `isort` or `jsonparse`. Pass `--compare-apps DIR`. The
  `previous` column measures those binaries on the same inputs.
- For a quick local comparison, add `--ingot-only --build-rounds 1 --rounds 3`.
  Use more rounds before drawing conclusions.
- For [long byte keys](#long-byte-keys), add `--long-keys`. This runs
  `linefreq` alone with the four original inputs and six additional cases.
- For [byte histograms](#byte-histograms), add `--histograms`. This runs
  `bytehist` alone with six input distributions.
- For [sorting and JSON parsing](#sorting-and-json-parsing), use `--sorting`
  and `--parsing` in separate runs. Only the parsing references need additional
  dependencies. Install simdjson with its `pkg-config` file and populate Cargo's
  cache once. Skip both steps for `--ingot-only`.

```sh
python3 scripts/bench_baseline.py --sorting --build-rounds 6 --rounds 16 --output target/sorting.json
cargo fetch --locked --manifest-path benchmarks/jsonparse/Cargo.toml
python3 scripts/bench_baseline.py --parsing --build-rounds 6 --rounds 16 --output target/parsing.json
```

For [SIMD and parallel execution](#simd-and-parallel-execution), run the
[execution harness](../scripts/bench_execution.py). Use Clang for the C++ vector
extensions and a Go toolchain with the experimental standard-library
[`simd` package](https://pkg.go.dev/simd) (tested with Go 1.27.5). The
harness enables `GOEXPERIMENT=simd` at build time and requests
`GODEBUG=simd=128` at runtime. The Go vector path rejects software emulation
and any width other than 128 bits. On x86-64 the Go implementation needs
AVX even at this width. Pass `--ingot-only` to skip the reference toolchains.

```sh
python3 scripts/bench_execution.py --build-rounds 6 --rounds 24 --output target/execution.json
```

To [compare masked loop lowering](#masked-loop-lowering), save a release
compiler from the earlier revision as `target/ingot-before`. The execution
harness rotates both compilers and all three references on one snapshot.
Add `--ingot-only` for a comparison of the two Ingot compilers alone.

```sh
python3 scripts/bench_execution.py --compare-ingot target/ingot-before --build-rounds 9 --rounds 30 --output target/masked.json
target/ingot-before bench benchmarks/masked.ingot --iterations 12 --json
target/release/ingot bench benchmarks/masked.ingot --iterations 12 --json
```

## Compiler phases

Use [the phase benchmark](../scripts/bench_phases.py) to compare `check`,
`build --fast` and `build` on the same source snapshot as the language
comparison. Run it after building the release compiler.

```sh
python3 scripts/bench_phases.py --rounds 9 --output target/phases.json
```

By default the harness rotates ordinary and `--timings` commands and compares the
resulting executable, LLVM IR and debug files byte for byte. Add
`--compare-ingot PATH` to include an earlier release compiler. Use
`--check-examples` or `--dependencies` to profile both compilers. The output
records each command's first invocation in `first_wall_ms` and excludes it
from the medians. Wall times use milliseconds and phase times use nanoseconds.
Process startup, final teardown and output can fall outside the compiler timer.

For the `linefreq` edit, each variant keeps its own `ingot serve` process.
After the first check, each sample changes one exit code inside `linefreq`'s
`main` with an overlay. The timer starts after the overlay acknowledgement
and covers the subsequent check request through its summary.

### Shared and transitive dependencies

Save the previous release compiler as `target/ingot-before`, then rebuild
the current release compiler. Run the [phase benchmark](../scripts/bench_phases.py)
on a snapshot of the same packages and standard library for both compilers.

```sh
python3 scripts/bench_phases.py --dependencies --compare-ingot target/ingot-before \
    --rounds 34 --build-rounds 6 --output target/dependencies.json
```

The [test application](dependencies) calls [jsonfmt](../examples/jsonfmt)
for standard input and [jsonlcheck](../examples/jsonlcheck) for files.
Both paths use [json](../packages/json). The second goes through
[another library](../packages/jsonlcheck) first. The compiler loads one
copy of the shared package. Every fast and optimized build runs both paths
outside the timer and must produce the expected output.

Each edit case starts a separate server per compiler. The initial check
warms the session. We then alternate between two source versions, timing
the check after each overlay acknowledgement. The unchanged control repeats
identical text. Compiler order alternates each round. The [raw samples](apple-m4-pro-dependencies.json)
compare release builds of `b785884` and the updated compiler on Apple M4 Pro.
Times are medians in milliseconds across 34 checks per compiler.

| Edit | Check wall time | Change | Ownership |
|---|---:|---:|---:|
| Same text | 2.30 → 2.33 | +1.6% | 0.00 → 0.00 |
| Application body | 79.35 → 43.57 | −45.1% | 35.39 → 0.06 |
| `jsonfmt` body | 80.50 → 50.84 | −36.8% | 36.37 → 6.86 |
| `jsonlcheck` library body | 81.89 → 52.21 | −36.2% | 37.44 → 7.88 |
| Shared `json` body | 80.01 → 80.05 | +0.1% | 35.66 → 35.65 |
| Add or remove an application declaration | 92.34 → 93.86 | +1.6% | 44.81 → 45.38 |
| Standalone `jsonlcheck` CLI body | 88.03 → 50.15 | −43.0% | 39.60 → 2.71 |
| Standalone `linefreq` CLI body | 29.34 → 21.46 | −26.9% | 7.94 → 0.41 |

The [editor session](../docs/impl/pipeline.md#incremental-editor-checks)
already reused individual functions. The remaining ownership work included
unchanged dependency tests and generic functions. Reusing their successful
checks saved 35 ms on an application edit. Even when the server rebuilt
its type table on edits 17 and 34, ownership took 0.06 ms each time.
Specialization now accounts for 14.69 ms of the typical application edit.
Editing the first package in dependency order or changing declarations
prevents this reuse.

**Fresh invocations.** We repeated the three CLI controls with the earlier
compiler first in round one (`fresh_repeat` in the raw samples). Each run
includes 34 fresh checks and six builds per mode, with one warm-up excluded.
Build times varied more between runs than between compilers. The small
change in fresh check time reversed direction on the repeat.

| Command | First run (ms) | Reversed order (ms) |
|---|---:|---:|
| `check` | 103.52 → 107.27 | 100.84 → 99.98 |
| `build --fast` | 805.61 → 772.78 | 565.74 → 563.87 |
| `build` | 1451.96 → 1479.55 | 1299.54 → 1291.79 |

The editor cache lives only in the current process. In the repeat,
LLVM took 999 ms of the 1292 ms optimized build. Reusing compiler
analysis alone would leave most of that cost in place.

### Incremental native builds

Run the [native edit benchmark](../scripts/bench_incremental.py) with a
release compiler and LLVM 22, including `llvm-extract` beside `clang`.

```sh
python3 scripts/bench_incremental.py --rounds 6 --runtime-rounds 12 \
    --output target/incremental.json
```

The benchmark rotates three builds of the [shared dependency graph](dependencies)
and [linefreq](../examples/linefreq) on one source snapshot.
**Whole** runs ordinary `ingot build`.
**Cold** starts a new `ingot build --incremental` process for each request.
**Warm** keeps one process per edit case. Comparing cold with warm separates
the benefit of session reuse from compiling independent units in parallel.
Whole and cold timings include process startup and exit. Warm timings cover
each request from writing `build` through reading its JSON summary.

Pass `--compare-ingot PATH` to include a warm session of an earlier release
compiler as `base`. Use this for changes expected to preserve generated code.
The report records wall times in milliseconds and phase times in nanoseconds.
Under `phases_ns`, `front` covers loading through specialization, including
cache checks. Dotted keys such as `front.ownership` and `llvm.compile` break
down their parent interval and count toward it only once.

After one unmeasured build per variant, each round applies or reverts a
source edit. The unchanged control leaves the files alone. A comment at
the end of the file changes the source while preserving all IR and debug
locations. Both controls must reuse every object. Other edits change
each application's error handling or buffer size, a `jsonfmt` exit code, the `jsonlcheck`
line count or a digit accepted by the shared parser. Every build runs
output and exit-code checks outside the timer. All variants must emit
identical program IR for a given revision. Cold and warm sessions,
including the earlier compiler, must produce byte-identical binaries and debug data.

**Initial object reuse measurements.** The original run covered the shared
dependency graph without the comment control.

The [raw samples](apple-m4-pro-incremental.json) come from an Apple M4 Pro
with Homebrew LLVM 22.1.8. Times are medians in milliseconds. The LLVM
column follows the same whole, cold, warm order as wall time. Reuse counts
refer to the warm session. Each raw `compiled_reused` pair gives the number
compiled first and the number reused second.

| Mode | Edit | Whole | Cold | Warm | LLVM (whole → cold → warm) | Reused |
|---|---|---:|---:|---:|---:|---:|
| Fast | No edit | 532.3 | 529.6 | 342.7 | 260.7 → 258.7 → 85.5 | 3/3 |
| Fast | App body | 530.3 | 531.5 | 480.2 | 260.3 → 259.4 → 222.6 | 2/3 |
| Fast | Formatter | 527.3 | 529.1 | 477.1 | 259.5 → 257.2 → 221.2 | 2/3 |
| Fast | Line count | 524.0 | 529.1 | 479.2 | 258.2 → 255.8 → 221.8 | 2/3 |
| Fast | Shared parser | 528.3 | 527.2 | 477.2 | 259.6 → 256.3 → 221.7 | 2/3 |
| Fast | Buffer size | 525.9 | 528.2 | 482.1 | 258.2 → 256.8 → 225.5 | 1/3 |
| Optimized | No edit | 1200.8 | 776.8 | 343.6 | 930.7 → 503.8 → 84.7 | 3/3 |
| Optimized | App body | 1200.6 | 776.7 | 618.2 | 930.2 → 503.6 → 359.6 | 2/3 |
| Optimized | Formatter | 1202.7 | 776.8 | 619.8 | 932.2 → 504.4 → 360.1 | 2/3 |
| Optimized | Line count | 1200.9 | 778.4 | 620.4 | 931.7 → 503.1 → 360.3 | 2/3 |
| Optimized | Shared parser | 1199.3 | 777.3 | 619.1 | 931.6 → 504.2 → 360.5 | 2/3 |
| Optimized | Buffer size | 1201.1 | 776.7 | 676.9 | 930.5 → 504.3 → 416.0 | 1/3 |

An optimized application edit took **48.5% less wall time** than a
whole-program build. Starting a new session for every edit already
saved about 424 ms. Reusing two objects saved a further 158 ms, or
20.4% of the cold session time. The buffer-size edit also changed the
bitcode of a standard-library unit, leaving one reusable object.
With identical IR, the compiler skips extraction and object compilation.
The [LLVM timer](../docs/impl/tools.md#compiler-timings) still includes
staging and assembly of the stack switch on macOS.

**Runtime cost.** We compared the original application built each way.
The formatter reads one array containing 32,768 objects. The scanner
checks those records as JSON Lines with one job. Each cell shows whole
program → incremental, with 12 timed runs per workload after warm-up.

| Mode | Executable bytes | Format (ms) | Scan (ms) |
|---|---:|---:|---:|
| Fast | 548,912 → 573,568 | 137.09 → 137.85 | 87.66 → 87.75 |
| Optimized | 102,176 → 226,656 | 11.40 → 13.54 | 8.85 → 10.63 |

The optimized session binary took 18.9% longer to format and 20.1% longer
to scan. Separating units limits optional inlining and other whole-program
optimizations. Use [incremental builds](../docs/impl/tools.md#incremental-builds)
for the edit cycle and ordinary builds for release measurements.

### Native rebuilds

Save the release compiler from `e467537` as `target/ingot-before`, then
build the current release compiler. Run the comparison on an idle machine.

```sh
python3 scripts/bench_incremental.py --compare-ingot target/ingot-before \
    --rounds 8 --runtime-rounds 12 --output target/rebuilds.json
```

The [paired run](apple-m4-pro-rebuilds.json) compares warm sessions on
Apple M4 Pro with Homebrew LLVM 22.1.8. Each cell shows median wall time in
milliseconds before and after the change. The [harness](#incremental-native-builds)
rotated four variants over eight rounds after warm-up. The raw samples
also include ordinary builds and cold sessions with the new compiler.

| Program | Edit | Fast (ms) | Optimized (ms) |
|---|---|---:|---:|
| JSON graph | No edit | 343.9 → 111.6 | 354.1 → 115.2 |
| JSON graph | Comment | 339.1 → 255.9 | 346.1 → 264.5 |
| JSON graph | App body | 478.3 → 435.2 | 620.5 → 577.6 |
| JSON graph | Formatter | 482.8 → 450.1 | 619.5 → 587.7 |
| JSON graph | Line count | 481.5 → 450.1 | 616.6 → 585.8 |
| JSON graph | Shared parser | 484.0 → 486.0 | 645.1 → 644.3 |
| JSON graph | Buffer size | 500.9 → 496.4 | 689.7 → 689.1 |
| linefreq | No edit | 172.1 → 110.0 | 172.6 → 109.2 |
| linefreq | Comment | 171.6 → 170.9 | 171.7 → 171.9 |
| linefreq | App body | 281.1 → 273.3 | 295.0 → 284.9 |
| linefreq | Buffer size | 279.6 → 286.0 | 293.0 → 294.8 |

**Unchanged inputs.** Both compilers reused all three objects. The new
session reloaded and compared all sources, then skipped checking and
IR generation. The JSON application uses tasks and also benefited from
reusing the macOS stack-switch object. Its optimized LLVM time fell from
89.3 to 1.6 ms. Linking and debug output now take 72.8 and 35.6 ms.
`linefreq` doesn't need the switch. Its optimized rebuild still saved
63.5 ms without repeating analysis and IR generation.

**Source edits.** The comment changes the input bytes, so checking and
IR emission run again. The resulting IR is identical, leaving all three
objects reusable. Editing a function body can also save ownership work
for earlier packages in dependency order. The shared parser is first in
that order. Editing it requires checking the entire graph.

On optimized app edits, ownership time fell from 41.7 to 0.2 ms for the
JSON graph and from 12.1 to 1.0 ms for `linefreq`. Both edits finished
faster in all eight pairs. The [LLVM breakdown](../docs/impl/tools.md#compiler-timings)
for the JSON edit showed 99.1 ms in mandatory inlining, 30.2 ms in extraction
and 229.9 ms compiling the changed unit. The two reused objects finished
earlier.

The fast `linefreq` buffer-size edit took 2.3% longer in the first run.
A separate 24-round repeat with just the two warm sessions alternated
their order and checked the artifacts again (`linefreq_fast_repeat` in
the raw samples). The buffer edit took 282.8 → 282.2 ms and the body edit
took 281.7 → 269.5 ms. Only the body edit improved consistently.

**Build choice.** An ordinary fast build of `linefreq` took 266.1 ms
against 273.3 ms for a warm body edit. Splitting the module can cost more
than it saves on small programs. For release builds, the optimized JSON
binary remained 102,176 bytes with whole-program optimization and 226,656
bytes with incremental compilation. Formatting took 11.52 vs 13.60 ms and
scanning took 8.96 vs 10.75 ms. The session binaries matched the previous
compiler byte for byte.

### Phase 6 declaration checking

We compared release builds of `af788e2` and the updated
[declaration checker](../crates/sema/src/checks.rs) on Apple M4 Pro,
macOS 27.3.1, Rust 1.101.0 and LLVM 22.1.8. Save the earlier compiler as
`target/before` and build the current compiler as in [Reproduce](#reproduce).

```sh
python3 scripts/bench_phases.py --check-examples --compare-ingot target/before \
    --rounds 16 --output target/checks.json
python3 scripts/bench_baseline.py --ingot-only --compare-ingot target/before \
    --build-rounds 12 --rounds 12 --output target/builds.json
```

We first instrumented the empty program, `ipack`, `ipalette`, `linefreq`,
`mandel` and an explicit check of `std`. The [samples](apple-m4-pro-declarations.json)
include seven alternating pairs after one warm-up in `profile`. Those
timers include nested work. In the empty program, constant evaluation
took 2.35 ms, including 1.95 ms spent validating pending declarations
when the checker finished typing initializers.

Reusing successful [concrete type checks](../docs/impl/pipeline.md#46-constant-evaluation)
within a batch reduced recursive visits for array-length traps from
14,877 to 1,754. The walk took 1.41 → 0.22 ms. Implementation overlap
checking still considered 2,782 pairs and tried to unify 88, with no
need to copy the earlier signature for each pair. Building implementation
tables took 0.39 → 0.17 ms. Looking up inherent implementations by type
and borrowing member names cut namespace checking from 0.30 to 0.07 ms.

With the extra timers removed, all 23 examples improved over 16 paired
rounds. The table shows medians in milliseconds. Taking the percentage
change for each package first, the median reduction was **36.7% in
phase 6** and **4.6% in check time**. Both figures held for the 19
examples outside the profiling set. Fresh checks saved a median 1.93 ms.

| Input | Declarations (ms) | Check wall time (ms) |
|---|---:|---:|
| 23 examples | 5.71 → 3.62 | 40.02 → 38.12 |
| Empty | 5.61 → 3.56 | 14.34 → 12.52 |
| bytehist | 5.53 → 3.50 | 23.22 → 21.07 |
| ipalette | 5.80 → 3.69 | 159.93 → 155.98 |
| jsonlcheck | 5.88 → 3.73 | 92.63 → 90.65 |
| Explicit std | 5.51 → 3.51 | 551.75 → 548.38 |
| linefreq, one edit | 5.55 → 3.49 | 28.90 → 26.87 |

We also checked six generated inputs with 192 declarations or groups
each for 12 paired rounds. The `stress` samples include the source
templates. Append `repeat` to `prefix` for each index from 0 through 191,
replacing `{i}` and `{i+2}` with their decimal values. Phase 6 saved
31–42% across these inputs. A [generic layout query](../conformance/generics/length_expression_sizeof.ingot)
that disables reuse still benefited from the other changes (5.85 → 4.98 ms).

The full phase 6 results matched in all 496 cases that reached declaration
checking out of 509 input and target combinations. The comparison covered
interned types, signatures, implementation tables, layouts, constant values,
bodies checked early and diagnostics. We checked the new layout-query flag
separately against the expression table.

Without phase timers, optimized builds of `linefreq`, `bytehist` and
`mandel` took 0.6–1.4% less time. The empty build took 1.0% longer.
Each difference was smaller than the median absolute deviation of at
least one of the two samples. All 12 execution rounds passed output
checks. Separate builds of all 23 examples produced identical IR,
executables, debug files and cost reports in fast and optimized modes.

We stopped here because the remaining signature lowering took about
1.1 ms in the empty program. For scale, the entire remaining declaration
phase measured during checks took less than 1% of the time of an
optimized build on each of the three native applications.

### Standard-library reuse

We compared release builds of `acdff3e` and the compiler with
[embedded library data](../docs/impl/pipeline.md#reusing-the-resolved-standard-library)
on Apple M4 Pro, macOS 27.3.1, Rust 1.101.0 and LLVM 22.1.8.
The [raw samples](apple-m4-pro-std-reuse.json) include both compiler hashes.
Save the earlier binary as `target/before` and build the current compiler
as in [Reproduce](#reproduce).

```sh
python3 scripts/bench_phases.py --check-examples --compare-ingot target/before \
    --rounds 12 --output target/checks.json
edited=$(mktemp -d)
cp -R std "$edited/std"
printf '\n// Benchmark an edited library.\n' >> "$edited/std/main.ingot"
python3 scripts/bench_phases.py --check-examples --compare-ingot target/before \
    --std "$edited/std" --rounds 8 --output target/edited.json
python3 scripts/bench_baseline.py --ingot-only --compare-ingot target/before \
    --build-rounds 12 --rounds 20 --output target/builds.json
```

Before the change, parsing and resolving the implicit library took 8.43
and 8.46 ms respectively even for an empty program. The library's signatures
took another 1.30 ms. Implementation lookup, constant evaluation and
declaration checks operate on the full graph. We kept those passes intact.
The `profile_before_ns` measurements used 11 instrumented checks after two
warm-ups. Parsing and resolving each application and its dependencies
together cost 0.47–2.20 ms across `bytehist`, `ipalette`, `jsonlcheck`,
`linefreq` and `mandel`.

Each CLI sample starts a new process. We alternated the order of the
compilers after the first run and left OS file caching alone. The table
shows medians in milliseconds. Each package gets equal weight when
calculating the median percentage reduction.

| Examples | Parse + resolve | Reduction | Check wall time | Reduction |
|---|---:|---:|---:|---:|
| All 23 | 16.60 → 4.08 | 74.7% | 56.66 → 43.31 | 23.6% |
| 18 outside the profiling set | 16.54 → 4.11 | 74.7% | 58.10 → 44.50 | 23.4% |

All 23 packages improved. The median saving was 13.06 ms per check.
Reductions ranged from 7.5% on `ipalette` to 36.6% on `bytehist`. The first
invocation per example saved a median 22.9%. These first samples do not
measure a cold disk. The empty check fell from 26.84 to 14.64 ms and the
editor check after one edit fell from 38.04 to 35.19 ms. Across the
examples, declaration checking still took a median 5.87 ms.

The extra comment disables reuse. With the edited library the new compiler
took a median 0.04 ms longer per example (0.1%). Individual medians varied
from 10.7% slower to 16.4% faster. Explicit `check std` also processes
the library from source. It took 625.71 → 610.75 ms on the original
sources and 701.63 → 706.52 ms with the comment.

The compiler grew from 7.4 to 11.7 MiB. Median peak resident memory
(`wait4`, six separate checks per program) fell by 26–28 MiB on the five
profiled examples. The empty check fell from 54.2 to 24.9 MiB. Explicit
`check std` rose from 230.5 to 232.4 MiB. Over eight alternating rounds
of `check --all-targets --timings --json`, the empty program took 68.09 →
45.27 ms, `linefreq` 165.71 → 140.08 ms and `ipalette` 640.48 → 617.18 ms.

The native baseline measured 12 rounds without phase timers.

| Program | Check (ms) | Fast build (ms) | Optimized build (ms) |
|---|---:|---:|---:|
| Empty | 29.16 → 15.74 | 196.46 → 182.87 | 211.89 → 197.67 |
| bytehist | 37.17 → 24.44 | 295.90 → 284.38 | 473.63 → 465.48 |
| linefreq | 54.59 → 41.72 | 308.07 → 272.44 | 413.21 → 398.52 |
| mandel | 49.80 → 37.29 | 289.20 → 276.69 | 437.98 → 424.40 |

All 20 execution rounds passed output checks. A separate comparison of
all 23 examples found byte-identical executables, IR and debug files in
both build modes and identical cost reports. Runtime differences reflect
measurement variability. Compiler results matched across 279 input and
target combinations, including diagnostics and resolved definitions.

### Phase 10 check removal

We compared the release compiler at `cba3648` with the updated
[check removal pass](../docs/impl/pipeline.md#6-check-removal-phase-10)
on Apple M4 Pro, macOS 27.3.1, Rust 1.101.0 and LLVM 22.1.8. Use the
[example comparison](#ownership-analysis) to reproduce the phase and
wall times. The [samples](apple-m4-pro-removal.json) include one edit,
an empty program and an explicit check of the standard library as controls.

We first instrumented seven examples (`bytehist`, `ipack`, `ipalette`,
`isort`, `jsonlcheck`, `linefreq` and `mandel`), the edit and the library.
For the library, copying the graphs took 7.1 ms. Copying local bounds
at block entry took 26.8 ms and invalidating length facts took 16.9 ms.
Only 1,087 of 14,972 blocks contained a check, yet reporting replayed
every reachable block.

The compiler now shares unchanged bounds, indexes locals with length
dependencies, and stops replay at each block's last check. During the
library check, length invalidation examined 67,443 local entries, down
from 3,077,518. Its time fell to 1.5 ms and entry copies took 3.9 ms.
Worklist visits and joins per function stayed the same.

Constant-argument rechecks run during specialization. None ran on these
inputs, so we also measured a generic function called with four
distinct constants, including one that bypassed division by zero. The
four rechecks together took 0.126 → 0.076 ms in the instrumented builds.

The `profile_medians` section records seven instrumented rounds after one
warm-up. Entry copies and joins are part of propagation. Length
invalidation can run in both propagation and replay, so these timers
overlap. The table uses separate release builds without that instrumentation.
Each row compares medians in ms over ten rounds with `--timings`,
alternating compiler order after one warm-up each.

| Check | Phase 10 | Wall | Wall time saved |
|---|---:|---:|---:|
| bytehist | 2.92 → 1.34 | 41.01 → 39.33 | 4.1% |
| b64 | 15.71 → 4.17 | 80.63 → 66.54 | 17.5% |
| jsonfmt | 19.87 → 4.76 | 100.46 → 87.56 | 12.8% |
| ipalette | 64.12 → 14.65 | 221.40 → 167.83 | 24.2% |
| linefreq | 10.49 → 3.02 | 68.36 → 61.66 | 9.8% |
| mandel | 8.03 → 2.78 | 58.99 → 58.79 | 0.3% |
| Explicit std | 129.43 → 42.88 | 642.50 → 550.88 | 14.3% |
| linefreq, one edit | 4.72 → 1.59 | 34.59 → 31.53 | 8.9% |

Giving each of the 23 packages equal weight, the median reduction
was 63.3% in phase 10 (range 53.3–77.1%) and 8.7% in total check time.
For the 16 packages outside the profiling set, the medians were 62.5%
and 8.2%. The wall-time difference on `mandel` was smaller than the
variation between runs. The empty control stayed near 27 ms.

Median peak memory over six separate checks with `wait4` fell in all
five measured examples, from 86.1 to 74.5 MiB on `linefreq` and from
214.6 to 147.2 MiB on `ipalette`. The library fell from 261.7 to
230.2 MiB. The empty control rose from 53.6 to 54.0 MiB.

The [native baseline](#reproduce) used 12 rounds without phase timers
and 20 rounds of execution. Fast builds took 2.6–3.9% less time and
optimized builds took 2.1–4.7% less. All runtime outputs matched.

| Program | Check (ms) | Fast build (ms) | Optimized build (ms) |
|---|---:|---:|---:|
| bytehist | 37.42 → 35.21 | 285.44 → 277.88 | 466.27 → 444.46 |
| linefreq | 58.95 → 50.80 | 268.32 → 257.78 | 383.34 → 366.33 |
| mandel | 55.34 → 50.54 | 299.85 → 288.30 | 447.79 → 438.28 |

A differential run covered 320 inputs, including 62 generated cases
with wide blocks, loops, changing lengths, guard variations and generic
instances. Block-entry facts, reachability, graphs before and after
removal, diagnostics and cost items matched. Of 6,661 checks, both
compilers kept 3,149.
Every example produced identical cost reports, IR, executables and
debug files in both build modes. Runtime differences reflect run-to-run
variation with identical code.

Parsing, resolution and declarations together took a median 22.34 ms
across the examples, compared with 2.68 ms for check removal. The
`parse_resolve_declarations_ns` samples sum those three phases per run.

### Ownership analysis

To compare the checker across applications, save the earlier release
compiler and run the following command from the repository root.

```sh
python3 scripts/bench_phases.py --check-examples --compare-ingot target/before \
    --rounds 10 --output target/checks.json
```

This mode discovers example packages from their manifests. It snapshots
the examples, local packages, standard library and empty program together.
Both compilers must support `--timings`. They alternate order after one
warm-up. The same run measures an edit in a persistent editor session.
The report records elapsed milliseconds in `wall_ms` and individual phases
in `before_timings_ns` and `timings_ns`. Omit `--compare-ingot` to profile
a single compiler.

We profiled `linefreq` and `mandel` at `6988f01`. A separate instrumented
compiler counted block visits, merges and copies of analysis state in
each function. The largest move costs came from the insertion failure
test in `linefreq` and the command-line parser in `mandel`. The latter had
83 blocks but needed 603 visits and 627 merges to establish move states.

The [checker](../docs/impl/checker.md) now merges ordered move paths
directly and restricts descendant searches to the relevant projections.
Forward analysis can pass the outgoing state to the last successor.
Backward liveness tracks each live local by its witness span and saves
per-statement states only after convergence.

Per-function worklist visits and merge counts were unchanged. Copies
during liveness transfer and snapshot collection fell from 51,559 to
5,101 on `linefreq`, from 53,234 to 5,090 on `mandel`, and from 36,310
to 3,696 on the edit. The `instrumented` data covers 11 runs after two
warm-ups. Per-function logging affected elapsed time, especially in the
editor, so we timed both release compilers separately without that logging.

The [raw samples](apple-m4-pro-ownership.json) compare `6988f01` with the
updated checker on Apple M4 Pro, macOS 27.3.1, Rust 1.101.0 and LLVM 22.1.8.
Each row shows medians in ms over ten rounds with `--timings`.

| Check | Ownership | Wall | Wall time saved |
|---|---:|---:|---:|
| linefreq | 20.54 → 11.76 | 71.52 → 62.58 | 12.5% |
| mandel | 25.89 → 12.81 | 69.13 → 58.92 | 14.8% |
| pcmstat | 6.49 → 3.45 | 41.47 → 38.61 | 6.9% |
| jsonlcheck | 81.72 → 43.69 | 171.23 → 132.46 | 22.6% |
| ipalette | 256.64 → 112.72 | 374.22 → 229.34 | 38.7% |
| Explicit std | 332.33 → 180.93 | 799.07 → 649.40 | 18.7% |
| linefreq, one edit | 12.19 → 7.41 | 40.70 → 36.02 | 11.5% |

All 23 example packages checked faster. Giving each package equal weight,
the median reduction was 44.6% for ownership and 16.3% for wall time.
Excluding the two profiled examples gives the same medians to one decimal
place, with reductions of 36.3–56.1% and 6.9–38.7% respectively. The empty
control stayed near 27.4 ms. At this revision, [check removal](#phase-10-check-removal)
took a median 7.93 ms across examples and reached 65.82 ms on `ipalette`.

The [native baseline](#reproduce) used 12 rounds without phase timers
and 20 rounds of execution. For `linefreq`, `bytehist` and `mandel`,
fast builds took 1.0–2.2% less time and optimized builds took 1.2–2.5%
less. Median peak check memory fell by 0.7–2.5 MiB across the five
application samples measured with `wait4` over six rounds each.

A separate comparison found identical diagnostics, control-flow graphs
before and after check removal, and cost items across 236 inputs. All
2,374 complete ownership traces matched, including loan endings and
witness spans. Three invalid `from` cases with suggested fixes produced
incomplete traces in both versions. The fast builds of all 23 examples
and the optimized builds of the baseline programs produced byte-identical
IR, executables and debug files. All runtime outputs matched. We attribute
the runtime differences of up to 2.7% to measurement variation.

### Fresh type checking

We compared release builds against `af4ac03` on Apple M4 Pro with macOS
27.3.1, Rust 1.101.0 and LLVM 22.1.8.
The [raw samples](apple-m4-pro-front-end.json) use the same source
snapshot as the LLVM measurements. The older compiler is `before` in the
phase data and `base` in the build and runtime data.

A separate instrumented build timed each package in `parse_package` and
in the resolver's declaration and lowering steps. For all four fresh
checks, the implicit standard library alone accounted for about 18 ms of
parsing and 13 ms of resolution. The application and its dependencies
combined took at most 1.4 ms for both. Even the editor spent about 5 ms
copying parsed trees for a one-body edit.

The lexer now matches punctuation by byte prefix, and advancing the
parser borrows a token. Storing closure details and callable signatures
separately shrank an expression node from 544 to 208 bytes on this host.
Resolution skips branch selection in files without `when`, borrows import
names and reuses the item it found when checking visibility.
[Shared syntax](../docs/impl/pipeline.md#sharing-parsed-syntax) also avoids
reparsing unchanged files between targets and cloning unconditional modules on edits.

After these changes, the library took 8.5–8.8 ms to parse and 8.1–8.2 ms
to resolve. The breakdown in `instrumented_ns` uses 11 samples after two
warm-ups. The inner timers and their logging add overhead. For a direct
comparison, we timed release builds with `check --json --timings`,
alternating order after one warm-up each. Times are medians in ms.
We used 24 rounds per single-target check and editor edit, and 12 per
four-target check. The selected phases cover all packages and add across targets.

| Check | Parse | Resolve | Wall | Wall time saved |
|---|---:|---:|---:|---:|
| Empty | 18.17 → 7.85 | 13.22 → 7.12 | 43.1 → 26.3 | 38.9% |
| linefreq | 18.72 → 8.03 | 14.05 → 7.28 | 85.7 → 65.5 | 23.5% |
| bytehist | 18.43 → 7.95 | 13.76 → 7.24 | 57.1 → 39.4 | 31.0% |
| mandel | 18.95 → 8.11 | 13.55 → 7.31 | 83.3 → 64.3 | 22.8% |
| linefreq, one edit | 5.15 → 0.06 | 12.01 → 5.72 | 52.0 → 40.0 | 23.0% |
| Empty, all targets | 68.38 → 7.74 | 50.02 → 21.90 | 153.3 → 65.6 | 57.2% |
| linefreq, all targets | 72.86 → 8.12 | 52.24 → 23.55 | 315.8 → 222.3 | 29.6% |

To measure the impact on commands without phase timers, run the
[baseline harness](#reproduce) with `--ingot-only --compare-ingot PATH
--build-rounds 12 --rounds 20`. The table gives median wall times in ms.
Check memory is the median peak resident size in MiB from six separate
runs of each compiler, measured with `wait4`.

| Program | Check | Check time saved | Fast build | Optimized build | Check memory |
|---|---:|---:|---:|---:|---:|
| Empty | 43.5 → 26.3 | 39.5% | 196.8 → 179.5 | 213.6 → 192.2 | 84.7 → 53.7 |
| linefreq | 87.9 → 68.1 | 22.5% | 307.2 → 286.9 | 417.3 → 400.1 | 112.5 → 87.5 |
| bytehist | 56.5 → 40.1 | 29.0% | 308.7 → 288.6 | 479.2 → 462.7 | 92.8 → 63.7 |
| mandel | 84.0 → 64.1 | 23.8% | 309.4 → 290.3 | 452.5 → 427.0 | 103.2 → 78.4 |

Peak memory also fell across four targets, from 106.8 to 79.1 MiB on
the empty program and from 142.1 to 113.1 MiB on `linefreq`. A separate
comparison of all four programs in both build modes found byte-identical
IR, executables and debug files. All runtime outputs matched. The largest
median difference in 20 rounds was `mandel` at 73.1 → 75.3 ms. With
identical code, we treat this as run-to-run variation.

At this revision, ownership analysis took 19.1 ms on `linefreq`, 24.4 ms
on `mandel` and 12.1 ms on the edit. These results motivated the
[ownership profile](#ownership-analysis).

### LLVM compilation

We profiled the release compiler at `e17f94d` on Apple M4 Pro, macOS 27.3.1
and LLVM 22.1.8. Clang's `-ftime-report` showed that machine code generation
dominated fast builds. At `-O2`, the optimizer took more time than machine
code generation for all three applications. The traces showed expensive
functions in the CLI option parser, writer and scheduler. Replaying the
IR after `opt -S --strip-debug` helped estimate debug overhead. All reported
before/after builds keep debug information.

Two changes reduced LLVM's work. Ingot now passes [eligible scalar
temporaries](../crates/codegen/src/temps.rs) directly between instructions
and clears 8- and 16-byte ABI slots with one integer store. LLVM's scalar
replacement of aggregates pass (SROA) executed 31–43% fewer instructions
on the optimized applications.

| Program | IR size reduction | Stack allocations in IR | Clang `-O0` (ms) | Clang `-O2` (ms) |
|---|---:|---:|---:|---:|
| Empty | 15.8% | 526 → 270 | 45.2 → 42.9 | 66.2 → 61.5 |
| linefreq | 14.4% | 3,163 → 1,840 | 106.4 → 87.8 | 222.8 → 204.9 |
| bytehist | 16.1% | 4,976 → 2,748 | 138.3 → 110.7 | 315.2 → 294.1 |
| mandel | 15.2% | 3,339 → 1,866 | 120.5 → 101.7 | 269.6 → 248.6 |

The [raw samples](apple-m4-pro-ir.json) include 12 alternating rounds
compiling each saved module to an object, plus six separate rounds with
pass timers. Both exclude one warm-up per variant. To repeat the Clang
measurement, save each compiler's `.ll` file as `module.ll` in its own
directory, use the command below at both optimization levels, then add
`-ftime-report` for the breakdown. Use `-ftime-trace` separately to find
expensive functions.

```sh
/opt/homebrew/opt/llvm@22/bin/clang -O2 -fPIC --target=arm64-apple-macosx14.0.0 \
    -mcpu=apple-m4 -v -c module.ll -o module.o
```

For the complete build and optimized runtime measurements, use
`scripts/bench_baseline.py --ingot-only --compare-ingot PATH --build-rounds 12 --rounds 20`
with the earlier release binary. Each pair shows median wall time in ms
on the same source snapshot. Percentages use unrounded medians.

| Program | Fast build | Saved | Optimized build | Saved |
|---|---:|---:|---:|---:|
| Empty | 213.6 → 210.7 | 1.3% | 227.6 → 225.6 | 0.9% |
| linefreq | 323.4 → 306.1 | 5.3% | 439.3 → 420.7 | 4.2% |
| bytehist | 333.3 → 302.3 | 9.3% | 504.4 → 481.5 | 4.5% |
| mandel | 332.2 → 318.9 | 4.0% | 485.7 → 469.8 | 3.3% |

Fast executables were 22–23% smaller for the three applications. Running
the same seven inputs on those executables over eight alternating rounds
took 44–70% less time. Optimized executables kept their file sizes. All
outputs passed the reference checks.

| Workload | Fast runtime (ms) | Optimized runtime (ms) |
|---|---:|---:|
| linefreq, 64 frequent keys | 109.23 → 61.46 | 7.75 → 7.84 |
| linefreq, distinct | 40.43 → 16.86 | 3.86 → 3.86 |
| linefreq, mixed | 90.02 → 44.82 | 7.73 → 7.81 |
| linefreq, long distinct | 292.74 → 148.80 | 35.16 → 34.74 |
| bytehist, broad | 286.83 → 86.85 | 23.87 → 24.12 |
| bytehist, skewed | 290.92 → 145.46 | 127.36 → 127.44 |
| mandel, scalar | 860.51 → 277.10 | 76.41 → 76.71 |

Optimized runtime medians ranged from 1.2% faster to 1.2% slower.
In a separate comparison, `ingot cost` reported two larger optimized
frames, `json.read_string` (176 → 192 bytes) and `b64_cli.blocks.pump`
(528 → 560 bytes). Seven `cost --fast` reports were unchanged.

### Native startup and linking

The [raw measurements](apple-m4-pro-native.json) cover Apple M4 Pro,
macOS 27.3.1 and LLVM 22.1.8. The `probes_ms` section isolates native
commands at `00fc4df` over 13 shuffled rounds after two warm-ups. We used
the fast builds' LLVM IR, `--target=arm64-apple-macosx14.0.0 -mcpu=apple-m4`
and the [usual debug-map settings](../COMPILER.md#reproducible-output).
Times are medians in milliseconds. The empty program has no assembly,
so both Clang link rows use the same measurement for it.

| Command | Empty | bytehist |
|---|---:|---:|
| Compile IR with `clang -O0 -fPIC -c` | 44.3 | 136.1 |
| Compile the same IR with `-v` added | 44.6 | 136.4 |
| Link with Clang, passing the switch as source when needed | 69.7 | 132.5 |
| Link with Clang, all inputs already assembled | 69.7 | 70.5 |
| Run just the linker command printed by `clang -###` for those objects | 40.6 | 40.0 |

- **Version check.** `clang --version` cost 30.9 ms. Using the banner from
  `clang -v` during compilation added less than 1 ms and produced the same
  objects.
- **Stack switch.** Assembling `std/sys/switch.s` separately took 93.0 ms.
  Overlapping it with IR compilation lets the linker use the finished
  object. Serial preassembly would have cost more than the original link.
- **SDK.** `xcrun --show-sdk-path` took 5.5 ms. Builds already let Clang
  locate the SDK. Supplying that path via `-isysroot` changed the median
  time to link prebuilt objects by less than 1 ms for either program.

The phase benchmark rotated the release compiler at `00fc4df`, the revised
compiler and a timed run of the revised compiler. Each pair below shows
median wall time in ms for ordinary builds over nine rounds after one
warm-up. Percentages use unrounded medians.

| Program | Fast, before → after | Saved | Optimized, before → after | Saved |
|---|---:|---:|---:|---:|
| Empty | 226.5 → 198.4 | 12.4% | 239.4 → 213.1 | 11.0% |
| linefreq | 354.1 → 321.5 | 9.2% | 473.3 → 438.2 | 7.4% |
| bytehist | 432.4 → 341.3 | 21.1% | 606.8 → 516.7 | 14.8% |
| mandel | 364.7 → 330.9 | 9.3% | 502.9 → 480.6 | 4.4% |

All 80 sets of IR, executables and dSYM bundles matched byte for byte
across the three commands, including warm-ups. The largest difference in
fresh checks was `linefreq` (85.5 → 89.0 ms). In 32 additional alternating
rounds it measured 84.75 → 84.61 ms (`linefreq_check_control_ms`).

In the revised [timed builds](../docs/impl/tools.md#compiler-timings),
locating Clang took under 0.04 ms and linking took 64–69 ms. The `llvm`
phase includes version validation and any overlapping assembly. It took
215–309 ms for optimized applications before the [IR changes](#llvm-compilation).

### Standard-library body counts

The harness also records [`std_bodies`](../docs/impl/tools.md#compiler-timings)
and checks that the counts stay fixed across rounds. To inspect a single
program, run `target/release/ingot build --timings --fast examples/linefreq`.

On the M4 target, the eager compiler with counters (`d74e63f`) typed, lowered
and processed all 1,013 implicit library bodies for check removal. With
[demand-driven lowering](../docs/impl/pipeline.md#implicit-standard-library)
it still types all 1,013. In both build modes, the number of bodies lowered
and processed for check removal matched native demand, including the runtime
and callbacks from generic code.

| Program | Needed and lowered | Bodies skipped |
|---|---:|---:|
| Empty | 33 | 980 |
| linefreq | 114 | 899 |
| bytehist | 170 | 843 |
| mandel | 119 | 894 |

[Nine rounds on Apple M4 Pro](apple-m4-pro-demand.json) compared the release
compiler at `bad551a` with demand-driven lowering on the same sources,
macOS 27.3.1 and LLVM 22.1.8. Each pair shows median wall time in ms for
ordinary builds, with one warm-up discarded per command. Percentages give
the reduction in elapsed time. Compare within a row, since machine speed
varied between experiments.

| Program | Fast, eager → demand | Saved | Optimized, eager → demand | Saved |
|---|---:|---:|---:|---:|
| Empty | 396.6 → 231.6 | 41.6% | 382.3 → 232.7 | 39.1% |
| linefreq | 475.2 → 328.2 | 30.9% | 582.0 → 434.4 | 25.4% |
| bytehist | 543.7 → 404.1 | 25.7% | 740.5 → 588.6 | 20.5% |
| mandel | 518.7 → 363.3 | 30.0% | 632.7 → 491.1 | 22.4% |

In the timed builds, library CFG construction and check removal together
took 1.3–12.7 ms. Checking library bodies still took about 18 ms. Fresh
checks and the editor request changed by at most 1.1 ms in either direction.
Separate comparisons with the eager compiler produced byte-identical IR,
executables and debug files for all four programs in both modes.

Before the [native startup changes](#native-startup-and-linking), toolchain
discovery, linking and debug output took about 119 ms of the empty fast
build. LLVM compilation took 198–302 ms for the three optimized applications.

### Eager compiler phases on Apple M4 Pro

[Nine rounds](apple-m4-pro-phases.json) on macOS 27.3.1 with LLVM 22.1.8,
using the same sources as the language comparison below. Each row shows
median milliseconds. Plain and timed are wall times. The remaining columns
show selected [compiler phases](../docs/impl/tools.md#compiler-timings) from
the timed runs. The two standard-library columns cover body checking plus
CFG construction, then check removal. Medians need not add up.

| Build | Plain | Timed | Std types + CFG | Std removal | Toolchain | LLVM | Link | Debug |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Empty fast | 427.6 | 423.7 | 39.3 | 152.4 | 31.9 | 45.6 | 73.3 | 25.4 |
| linefreq fast | 538.2 | 538.0 | 38.2 | 150.6 | 31.5 | 102.9 | 74.2 | 26.9 |
| bytehist fast | 625.0 | 627.0 | 39.3 | 151.5 | 32.4 | 145.5 | 141.1 | 27.6 |
| mandel fast | 568.9 | 555.6 | 38.3 | 153.6 | 32.5 | 126.1 | 72.4 | 26.9 |
| Empty optimized | 437.8 | 446.8 | 39.0 | 153.9 | 32.6 | 61.7 | 74.9 | 26.0 |
| linefreq optimized | 670.7 | 673.8 | 39.0 | 153.3 | 32.8 | 234.3 | 73.7 | 26.7 |
| bytehist optimized | 824.4 | 821.9 | 39.1 | 151.7 | 32.2 | 341.2 | 142.0 | 27.8 |
| mandel optimized | 699.1 | 697.7 | 38.0 | 147.8 | 31.5 | 277.6 | 72.6 | 25.9 |

- **Fixed costs.** The three standard-library phases together took
  192.0 ms of the empty fast build's 412.8 ms inside the compiler.
  Check removal alone took 152.4 ms.
- **Native tools.** LLVM compilation led the optimized application builds.
  Linking `bytehist` took about twice as long as linking the other programs.
  The [link measurements](#native-startup-and-linking) isolate the cost
  of passing stack-switch assembly to Clang.
- **Editing.** A plain `linefreq` check took 94.7 ms from a fresh process
  and 56.1 ms after a one-body edit in `serve`. In the timed edit,
  resolution took 13.6 ms and ownership analysis took 12.8 ms.
- **Overhead.** Across four checks, eight builds and one editor case, the
  change in median wall time with `--timings` ranged from −2.3% to +2.1%.
  The median of those changes was −0.03%. The equivalent comparison of
  ordinary commands with the previous compiler (`c7f4d93`) was +0.01%.
  This run shows no consistent slowdown. All 80 paired builds, including
  warm-ups, produced identical files.

## Measurements

Apple M4 Pro, macOS 27.3.1 arm64. Both Ingot compilers were release builds
using LLVM 22.1.8. References used Clang 22.1.8, Rust 1.101.0 and Go 1.27.5.
The [raw samples](apple-m4-pro.json) contain two experiments. All times below
are medians in milliseconds. Lower is better.

### Compiler and toolchain comparison

Nine fresh builds per command. Each Ingot pair compares the compiler at
`0c999aa` with the revised check-removal pass on identical application sources.
The last three columns include compilation and linking.

| Program | Ingot check | Ingot fast | Ingot optimized | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| Empty | 48 → 47 | 883 → 420 | 907 → 432 | 109 | 77 | 83 |
| linefreq | 124 → 92 | 1,002 → 532 | 1,129 → 646 | 495 | 186 | 101 |
| bytehist | 71 → 63 | 1,089 → 619 | 1,286 → 805 | 122 | 124 | 107 |
| mandel | 115 → 89 | 1,036 → 543 | 1,186 → 700 | 382 | 141 | 104 |

The [check-removal pass](../docs/impl/pipeline.md#6-check-removal-phase-10)
now intersects incoming facts directly and decides checks once after
convergence. The old and new compilers emitted byte-identical LLVM IR for
all four programs in both modes. This saved 474–486 ms per optimized build.
For the subsequent change to standard-library processing, see the
[body counts and build times](#standard-library-body-counts) above.

### Optimized executables

Fifteen runs per executable from the same experiment, before the
[long-key](#long-byte-keys) and [histogram](#byte-histograms) changes.

| Workload | Ingot | C++ | Rust | Go |
|---|---:|---:|---:|---:|
| linefreq, 262,144 lines cycling 64 keys | 6.89 | 6.25 | 7.17 | 7.32 |
| linefreq, 16,384 distinct keys | 3.60 | 3.94 | 3.87 | 4.42 |
| linefreq, 131,072 mixed lines | 7.11 | 6.92 | 6.94 | 7.32 |
| linefreq, 16,384 distinct 1,024-byte keys | 32.43 | 13.34 | 24.52 | 13.56 |
| bytehist, broad | 22.71 | 21.01 | 20.78 | 27.21 |
| bytehist, skewed | 127.76 | 125.29 | 115.81 | 126.52 |
| mandel, scalar | 76.32 | 76.92 | 77.11 | 78.61 |

In this run, long keys took 2.4 times as long as the fastest reference.
Scalar Mandelbrot times were within 3% of each other.

### Application changes

A separate 20-round run alternated the programs at `0c999aa` and the new
versions, both built with the revised compiler. Compare **within each row**.
The two experiments ran at different times and have different absolute timings.

| Workload | Previous | Current | Time saved |
|---|---:|---:|---:|
| linefreq, 64 frequent keys | 9.50 | 8.15 | 14% |
| linefreq, distinct | 4.48 | 4.39 | 2% |
| linefreq, mixed | 9.17 | 8.61 | 6% |
| linefreq, long distinct | 43.61 | 35.46 | 19% |
| bytehist, broad | 26.96 | 24.06 | 11% |
| bytehist, skewed | 126.86 | 126.47 | <1% |

`linefreq` searches complete vectors for LF and handles the tail within
each read. `bytehist` uses wrapping addition only where the slice length
proves the counter cannot wrap. Stream merges still check overflow.
Treat the short distinct and skewed results as effectively unchanged.

### Long byte keys

We profiled `linefreq` at `6450e94` with 16,384 distinct 1,024-byte
keys. In eight rounds, the full program took 35.75 ms. Reading the file
and counting bytes took 5.41 ms. Counting line feeds took 6.11 ms.
That left little time to recover from a faster scanner.

With the normal table but printing only its size, the median was 32.13 ms.
In a diagnostic build, hashing only the first 16 bytes reduced that to
14.70 ms. Those prefixes uniquely identify these inputs. Skipping the
copy while reserving the same key capacity brought it to 9.74 ms and
omitting that allocation brought it to 7.30 ms. These temporary builds
change collision patterns and memory traffic. Their differences are
estimates and cannot be added as independent costs.

The shared [map hasher](../docs/std/hash.md#map-keys) processes every byte.
It groups the long part of a key into words. [`List.extend`](../std/list.ingot)
computes the first destination once after reserving space, allowing LLVM to
vectorize the copy. The list change alone took the full program to 30.72 ms
in the profiling run. Neither `linefreq` nor `ijoin` needed source changes.

The [final comparison](apple-m4-pro-long-keys.json) rotated five optimized
executables for 20 rounds after one warm-up each on the M4 Pro. Each
median below includes input, counting, output and cleanup in milliseconds.
Python checked every output byte, including first-seen order.

| `linefreq` input | `6450e94` | Ingot | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|
| 1,024 bytes, distinct first 16 bytes | 33.42 | 14.10 | 13.91 | 25.70 | 14.70 |
| 1,024 bytes, distinct last 16 bytes | 34.61 | 14.74 | 14.61 | 27.30 | 15.69 |
| 1,024 random bytes | 34.17 | 14.54 | 14.44 | 26.88 | 15.31 |
| 1,024 bytes, cycling 64 keys | 23.48 | 9.19 | 7.35 | 9.98 | 6.55 |
| 512 keys spanning reads, 32,771 bytes each | 36.49 | 13.31 | 11.71 | 23.86 | 12.63 |
| Mixed lengths, 7–257 bytes | 20.70 | 14.33 | 13.93 | 14.65 | 12.37 |
| 16 bytes, cycling 64 keys | 8.00 | 6.99 | 7.00 | 8.28 | 7.97 |
| 16 bytes, distinct | 3.90 | 3.72 | 4.28 | 4.24 | 4.84 |
| 16 bytes, mixed | 7.66 | 7.03 | 7.45 | 7.33 | 7.75 |
| Empty lines | 3.66 | 3.70 | 4.91 | 6.15 | 6.45 |

All three distinct 1,024-byte inputs took about 58% less time, within
2% of C++. Go still led on repeated long keys. The empty-line difference
was 0.04 ms. On the [`ijoin` fixtures](../scripts/bench_ijoin.py) with
`rows=65536`, 8,192 lookups on 1,040-byte keys went from 46.98 to
23.43 ms. The four short-key controls changed by less than 2%. This
separate run alternated the two builds for 12 rounds after warm-up and
checked results against the Python join.

The [map controls](map.ingot) caught a regression when each integer
byte tested the hash mode. Keeping fixed-width prefix writes small
enough to inline removed it. Each iteration inserts 8,192 keys and
checks 262,144 successful lookups. Over ten alternating runs of eight
iterations after warm-up, median instruction counts for `u16`, `i64`
and pairs stayed within 0.1% of baseline. Seven-word array keys took
10.91 → 8.74 ms per iteration despite executing 22% more instructions.
These are in-process timings and may differ on other CPUs.

To reproduce, save an optimized `6450e94` executable as
`target/previous/linefreq` with that revision's standard library.
Rebuild the current compiler and run the following from the repository
root. The map controls can also run with the earlier compiler and
`INGOT_STD` pointing at the earlier library.

```sh
python3 scripts/bench_baseline.py --long-keys --compare-apps target/previous \
  --build-rounds 1 --rounds 20 --output target/long-keys.json
target/release/ingot bench benchmarks/map.ingot --iterations 8 --json
```

### Byte histograms

The old loop incremented one counter for each byte value. On repeated
bytes the next increment depended on the previous store. Unrolling still
left both updates at the same address. A sweep on the M4 Pro using
32 MiB plus an 8,193-byte tail measured the effect of separate tables
for successive positions.

| Tables of 256 counters | Broad, ms | Skewed, ms |
|---|---:|---:|
| One, 64-bit | 12.92 | 66.04 |
| Two, 64-bit | 12.82 | 36.53 |
| Four, 64-bit | 12.99 | 22.03 |
| Eight, 64-bit | 13.04 | 15.03 |
| Eight, 16-bit | 12.69 | 16.95 |

These are medians of six runs of experimental builds. Eight 16-bit
tables use 4 KiB of scratch space, a quarter of the 64-bit version.
Initializing and combining the tables costs about 110 ns per broad
slice. At 4 KiB, counting took 874 → 982 ns on broad data and
5,709 → 1,523 ns on one repeated byte. These estimates used four
alternating batches of 8,192 calls at offsets cycling through 0–30.

[`std.mem.byte_counts`](../docs/std/mem.md#9-bulk-operations) keeps the
original loop below 4 KiB. At larger sizes, eight tables collect up to
65,535 groups of eight bytes before being added to 64-bit totals. A
final loop counts any remaining bytes. The [proof](../proofs/core/slice-operations.md#byte-histograms)
checks that every count fits and agrees with serial counting. Clang's
`-fstack-usage` on optimized M4 IR reported a 2,096 → 8,336 byte frame
for `bytehist.count`, including temporaries. Both executables were 58,216 bytes.

The [comparison](apple-m4-pro-histograms.json) used the default CLI mode
on 64 MiB plus an 8,193-byte tail. The C++, Rust and Go references use
the same eight tables and 4 KiB cutoff. Each 64 KiB block needs at most
8,192 updates per table. All four implementations check overflow between
blocks. Medians in milliseconds cover 15 rounds after one warm-up.

| Input | Ingot at `f3e9cf2` | Ingot | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|
| Broad | 28.13 | 26.82 | 25.85 | 25.96 | 39.01 |
| Skewed | 147.05 | 36.32 | 37.54 | 36.00 | 50.68 |
| Constant 0xff | 123.10 | 32.62 | 31.63 | 34.61 | 50.19 |
| Alternating 0x19 and 0xc3 | 29.64 | 31.67 | 28.73 | 29.65 | 45.91 |
| Four random bins | 84.99 | 34.44 | 27.02 | 27.76 | 39.49 |
| About half 0x89 | 117.74 | 41.41 | 40.22 | 38.93 | 41.83 |

Broad-input timings varied between runs. A separate 12-round comparison
of all modes measured 26.61 → 31.29 ms for the default mode. A
[24-round repeat](../packages/bytehist/README.md#benchmark) measured
32.12 → 30.76 ms. There is no consistent broad-input speedup.
Alternating bytes already use two independent counters. The extra
tables slowed that case in both comparisons.

To separate counting from file I/O, a local `ingot bench` control called
`bytehist.count` 256 times per iteration, summing one successive bin per
call and checking the total against the slice length. Ten alternating
runs of four iterations on 64 KiB slices gave 119.84 → 21.40 µs per
call on skewed data, 13.82 → 13.40 µs on broad data and 16.38 → 18.32 µs
on alternating data. Input preparation is amortized over the 256 calls.

To repeat the CLI comparison, save the optimized `f3e9cf2` build as
`target/previous/bytehist` and rebuild the current release compiler.

```sh
python3 scripts/bench_baseline.py --histograms --compare-apps target/previous \
  --build-rounds 1 --rounds 15 --output target/histograms.json
```

### Sorting and JSON parsing

On the Apple M4 Pro, Rust led on random byte lines. Ingot took 1.67× as
long there but came within 5% of Rust on sorted and reverse inputs. For
nested JSON, Ingot used 34.2 MiB and finished in 17.27 ms, ahead of Rust
and Go. Rust pulled ahead of Ingot on integers and escaped strings. C++
with simdjson was fastest on all three documents. See the
[follow-up comparison](#json-parsing-and-decimal-fields) for the
updated integer and string parsers.

Each cell shows **wall time in ms / peak RSS in MiB**, medians of 16 runs
after one warm-up. The [sorting samples](apple-m4-pro-sorting.json) and
[parsing samples](apple-m4-pro-parsing.json) include every measurement.
Both runs used the release compiler at `2f34e63` on macOS 27.3.1 arm64,
Clang 22.1.8, Rust 1.101.0 and Go 1.27.5.

| Input | Ingot | C++ | Rust | Go |
|---|---:|---:|---:|---:|
| Sort, random | 20.58 / 9.6 | 21.14 / 7.5 | 12.34 / 10.3 | 21.72 / 13.6 |
| Sort, sorted | 6.85 / 9.6 | 7.23 / 7.5 | 6.54 / 10.3 | 9.58 / 13.6 |
| Sort, reverse | 6.91 / 9.6 | 7.41 / 7.5 | 6.68 / 10.3 | 9.54 / 13.7 |
| Sort, 64 distinct keys | 10.65 / 9.6 | 12.23 / 7.5 | 9.55 / 10.3 | 14.68 / 13.8 |
| Sort, common suffix | 5.53 / 7.1 | 4.28 / 7.3 | 4.04 / 7.3 | 4.73 / 8.9 |
| Sort, common prefix | 7.00 / 7.1 | 5.34 / 7.3 | 4.96 / 7.3 | 5.80 / 8.9 |
| Sort, binary | 26.87 / 12.6 | 31.55 / 12.0 | 20.54 / 11.5 | 28.40 / 13.4 |
| JSON, nested events | 17.27 / 34.2 | 6.64 / 21.8 | 24.27 / 59.6 | 68.76 / 45.6 |
| JSON, integers | 11.23 / 21.9 | 7.10 / 20.2 | 8.92 / 16.2 | 39.58 / 27.5 |
| JSON, escaped strings | 14.95 / 16.8 | 7.62 / 17.0 | 10.43 / 10.7 | 23.44 / 17.5 |

**Sorting.** The [Ingot CLI](../examples/isort) uses `--mode intro` on the
calling thread. The [references](isort) use `std::sort`, `sort_unstable`
and `sort.Strings`. Each reads LF-delimited rows, sorts by unsigned bytes
and writes every row with LF. Python verifies the full output against
`sorted`. The first four [fixtures](../scripts/bench_isort.py) have 131,072
16-byte rows each. The suffix and prefix cases append or prepend 512 equal
bytes to the same 8,192 keys. Ingot trailed all three references in both
cases, even when comparisons could usually stop at the first byte. The
binary case has 131,072 rows of 0–64 bytes, including CR, NUL and invalid UTF-8.

**Parsing.** The [drivers](jsonparse) read a full document, build a tree
using Ingot's [`parse_value`](../packages/json), simdjson 5.5.0 DOM,
serde_json 1.0.157 or Go's `encoding/json`, then visit it once. The timer
includes input, traversal, summary output and process exit. Libraries can
use SIMD internally. The [fixtures](../scripts/bench_jsonparse.py) contain
32,768 nested events, 262,144 signed integers or 32,768 escaped strings
with control characters and Unicode surrogate pairs. Keys are unique and
all numbers are integers exactly representable by Go's default `float64`.

Python independently parses the document and checks the value count,
decoded UTF-8 byte count including keys and a 64-bit tree checksum. The
checksum preserves array order and ignores object member order. Before
timing, all parsers must reject a trailing comma and a second top-level value.

**Builds.** Six fresh builds per command. The first two columns give Ingot
check and fast build times in ms. The rest show **median optimized build
time in ms / executable size in KiB**.

| Program | Check | Fast | Ingot | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| isort | 36.7 | 306.4 | 552.3 / 55.5 | 441.6 / 37.7 | 183.5 / 485.6 | 94.7 / 2,101.2 |
| jsonparse | 68.3 | 313.1 | 546.1 / 54.6 | 827.3 / 230.2 | 173.2 / 523.9 | 115.3 / 3,695.6 |

Ingot builds its package dependencies from source. The C++ parser linked
a prebuilt static simdjson archive. When only a shared library is available,
the harness uses `pkg-config` and records the link mode. Cargo prepares
locked dependencies offline before timed `rustc` invocations. Go reuses
its warmed library cache. These differences affect both time and file size.

### JSON parsing and decimal fields

The [new measurements](apple-m4-pro-json.json) compare optimized
`jsonparse` from `84ac7b9` with the updated libraries and the same three
references. Times are medians in ms over 20 runs on the M4 Pro.
The harness discards one warm-up, rotates the five executables
and checks every tree summary. Peak resident memory stayed within
0.1 MiB of the previous Ingot version on each input. These figures
include the libraries, tree representations and I/O of each program.

| Document | Previous Ingot | Ingot | Time saved | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| Nested events | 18.10 | 17.35 | 4.1% | 6.76 | 26.05 | 75.22 |
| Integers | 11.40 | 8.89 | 22.0% | 7.00 | 8.95 | 40.22 |
| Escaped strings | 15.26 | 13.27 | 13.1% | 7.72 | 10.62 | 23.62 |

**Profile.** A separate build timed input, `parse_value`,
tree traversal and destruction with `env.clock.monotonic()`. The timer
for parsing includes tree construction. The two Ingot builds alternated
over 20 rounds and checked the same summaries. Parsing alone fell
from 7.83 to 5.50 ms on integers and from 11.79 to 9.28 ms on strings.
Nested events gained less (10.41 to 10.04 ms). The original event
profile counted 360,472 heap requests. The new parser still owns each
string and builds the same tree.

The original parser scanned each integer to find its end before converting
it. [`std.text.parse_i64_prefix`](../docs/std/text.md#decimal-numbers)
returns the value and byte count in one pass. The first 18 digits fit
without per-digit overflow checks, as [verified in Rocq](../proofs/core/slice-operations.md#decimal-prefixes).
The escaped fixture made 1,114,112 calls to `Str.append`, including
empty spans between escapes. `List.extend` now returns immediately on
empty slices. JSON also decodes hex digits with shifts and skips 16-byte
runs of ordinary ASCII, validating mixed blocks byte by byte.

**Other callers.** The [decimal benchmark](text.ingot) uses the existing
`parse_i64` API. Each iteration generates and splits 4,096 signed fields,
then checks 64 passes against their original sum. Over ten alternating
rounds of 96 iterations each, time per iteration fell from 0.70 to
0.60 ms for up to four digits and from 2.00 to 1.26 ms for up to 18.
Retired instructions fell by 23% and 30% respectively.

[JSON Lines validation](../scripts/bench_jsonlcheck.py) used one job
and checked exit status, reports and diagnostics each time. Short runs
varied with system load, so the recorded comparison alternates builds
for 60 rounds after warm-up. The table gives medians in ms. CPU time
includes user and system time for the child process.

| `jsonlcheck` input | Wall before | Wall after | CPU before | CPU after |
|---|---:|---:|---:|---:|
| Events with floats | 29.58 | 29.22 | 29.02 | 28.65 |
| Depth 64 | 17.62 | 17.80 | 17.11 | 17.26 |
| Invalid records | 16.58 | 16.52 | 16.12 | 16.07 |
| Uneven files with long ASCII strings | 27.55 | 19.59 | 27.09 | 19.12 |
| Integer arrays | 18.61 | 17.65 | 18.17 | 17.20 |
| Escaped string arrays | 36.12 | 31.58 | 35.43 | 31.07 |

The two extra inputs group the integers and strings from
`bench_jsonparse.fixtures(1024)` into compact arrays of eight per line.
Each of 16 files repeats the integer input twice or the string input
four times with ASCII escapes.

Save the earlier optimized `jsonparse` under `target/before/` using the
earlier package and standard library. Run the same decimal benchmark
with each revision's compiler and standard library.

```sh
python3 scripts/bench_baseline.py --parsing --compare-apps target/before \
  --build-rounds 6 --rounds 20 --output target/parsing.json
target/release/ingot bench benchmarks/text.ingot --iterations 96 --json
```

### SIMD and parallel execution

Before the [masked loop change](#masked-loop-lowering), Ingot's scalar
time on the full image was within 0.1 ms of C++ and Rust.
Single-thread SIMD sped up Ingot by **1.77×** and the references by
**2.97–3.19×**. Going from one worker to eight gave Ingot another
**5.34×**. The largest gap appears before the worker pool starts. The
interior shows the same pattern even when all lanes do the same work.

Median wall times in ms from [24 runs](apple-m4-pro-execution.json) per
cell after one warm-up. The harness rotates both the executor order and the
language order. The host was an Apple M4 Pro running macOS 27.3.1 arm64,
with release Ingot at `c7e09c2`, Clang 22.1.8, Rust 1.101.0 and Go 1.27.5.
The parallel columns give total workers, including the caller.

| Image | Language | Scalar | SIMD | Par 1 | Par 2 | Par 4 | Par 8 |
|---|---|---:|---:|---:|---:|---:|---:|
| Full | Ingot | 73.05 | 41.27 | 41.26 | 22.04 | 12.43 | 7.72 |
| Full | C++ | 72.96 | 22.84 | 22.97 | 12.78 | 7.68 | 5.26 |
| Full | Rust | 73.17 | 23.46 | 23.39 | 12.95 | 7.84 | 5.39 |
| Full | Go | 75.15 | 25.33 | 25.33 | 14.08 | 8.69 | 5.99 |
| Interior | Ingot | 98.74 | 52.21 | 52.42 | 27.43 | 15.01 | 8.44 |
| Interior | C++ | 99.26 | 28.52 | 28.57 | 15.29 | 8.57 | 5.10 |
| Interior | Rust | 99.84 | 28.97 | 28.94 | 15.64 | 8.84 | 5.39 |
| Interior | Go | 102.01 | 30.63 | 30.78 | 16.68 | 9.51 | 6.05 |
| Exterior | Ingot | 3.23 | 3.46 | 3.52 | 2.88 | 2.57 | 2.52 |
| Exterior | C++ | 3.29 | 2.73 | 2.65 | 2.44 | 2.33 | 2.37 |
| Exterior | Rust | 3.37 | 3.23 | 3.18 | 2.84 | 2.66 | 3.04 |
| Exterior | Go | 3.98 | 3.95 | 3.87 | 3.45 | 3.18 | 3.46 |

Ingot's check took 33.76 ms and its fast build took 266.13 ms. The table
shows median optimized build times over six builds and the resulting
multi-mode executable sizes. Memory and CPU columns give median peak RSS
and CPU time on the full image.
CPU time sums user and system time across threads. For Ingot with eight
workers, the median per-run CPU-to-wall-time ratio was 5.67 on the full
image, 6.50 on the interior and 1.49 on the exterior. The exterior has
little work to share. Its small timing differences are sensitive to noise.

| Language | Build ms | File KiB | Scalar MiB | SIMD MiB | Par 8 MiB | Par 8 CPU ms |
|---|---:|---:|---:|---:|---:|---:|
| Ingot | 407.88 | 37.9 | 4.31 | 4.31 | 4.48 | 43.38 |
| C++ | 504.19 | 36.5 | 4.36 | 4.36 | 4.56 | 23.69 |
| Rust | 183.46 | 516.8 | 4.55 | 4.55 | 4.70 | 25.37 |
| Go | 114.57 | 2,547.9 | 6.73 | 6.73 | 7.45 | 27.50 |

**What differs in the vector loop.** All four optimized binaries used
four-lane NEON arithmetic on this Mac. The hand-written references share
one iteration limit test across the batch. Ingot tests each lane's counter.
In a separate [12-round control](apple-m4-pro-lane-limit.json), changing
only C++ to test the limit per lane raised full-view SIMD time from 22.54
to 23.35 ms. Ingot took 39.61 ms in that run. This leaves most of the gap
unexplained. Ingot's generated loop also narrowed masks to 16 bits and
widened them again for the counter update.

**Workloads and checks.**
The [Mandelbrot CLI](../examples/mandel) and [three references](mandel_exec)
compute the same single-precision recurrence. Scalar uses one pixel at a
time. SIMD tracks four pixels with an active mask. Parallel execution uses
the same SIMD loop on [chunks](../docs/impl/kernels.md#parallel-dispatch).
Compare scalar with SIMD to measure vectorization, SIMD with one worker
to isolate chunking, then one worker with multiple workers to measure scaling.

The 1,001 × 769 full view mixes early escapes and long runs. The 513 × 385
interior runs all 256 iterations per pixel. The exterior escapes after one
iteration and has the same output size as the full view. Every image ends with one
valid lane in the final batch. At this limit each escape count maps to
a unique shade. The harness checks the complete binary PGM against a fixed
SHA-256 after every run, including warm-ups.

Ingot uses `exec.simd` and `exec.par`. C++ uses Clang vector extensions,
Rust uses NEON or SSE2 intrinsics and Go uses the portable `simd` API.
All four use separate multiply and add operations. The parallel versions
claim chunks with an atomic counter and wait for completion before shading.
A single worker processes chunks directly.
Full and exterior use 1,024 chunks of up to 752 pixels. Interior uses 772
chunks of up to 256 pixels. The references use C++ threads, scoped Rust
threads or Go goroutines with `GOMAXPROCS` set to the worker count.

Each run starts a fresh process. Timings include worker startup, allocation,
shading, file output and shutdown. For separate Ingot render timings, see
the [renderer benchmark](../packages/mandel/README.md#benchmark).

### Masked loop lowering

The [compiler](../docs/impl/kernels.md#single-loop-with-a-common-exit)
can keep two versions of a value updated in a SIMD loop and used after it.
The next iteration reads the update directly. A separate copy changes
only for lanes still running, so each finished lane keeps its own result.
This removes the wait for the mask from the next iteration's input.

On the M4 Pro, changing the mask width and the instruction used to test
for active lanes produced the same optimized loop. The version with
separate values still narrows and widens masks, but the next counter
increment can run independently. Both compilers recorded 36,614,548
iterations across 769,769 pixels in the full view with either SIMD or
four workers. The measurements below use uninstrumented builds.

The [paired run](apple-m4-pro-masked.json) compares release Ingot at
`53f1227` with the revised compiler, using the same machine, toolchains
and inputs as the [execution baseline](#simd-and-parallel-execution).
Each cell is the median wall time in ms over 30 runs after one warm-up.
The three references ran alongside both Ingot versions in this experiment.

| Image and mode | Ingot before | Ingot after | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|
| Full, scalar | 67.50 | 67.54 | 67.98 | 68.03 | 69.14 |
| Full, SIMD | 37.47 | 24.25 | 20.53 | 20.89 | 22.80 |
| Full, 1 worker | 37.30 | 23.99 | 20.49 | 20.95 | 22.86 |
| Full, 2 workers | 20.27 | 13.31 | 11.60 | 11.79 | 13.13 |
| Full, 4 workers | 11.85 | 8.23 | 7.20 | 7.50 | 8.24 |
| Full, 8 workers | 7.22 | 5.33 | 4.72 | 5.01 | 5.56 |
| Interior, SIMD | 48.65 | 30.14 | 26.04 | 26.41 | 28.18 |
| Interior, 8 workers | 8.37 | 5.73 | 5.08 | 5.18 | 5.89 |
| Exterior, SIMD | 3.53 | 3.49 | 2.82 | 3.32 | 4.02 |
| Exterior, 8 workers | 2.64 | 2.63 | 2.42 | 3.06 | 3.64 |

Full-view wall time fell **35.3%** for SIMD and **26.1%** with eight
workers. The short exterior loop showed no clear gain. Its two- and
four-worker times increased by 3.7% and 5.7% in the first run. An
[Ingot-only repeat](apple-m4-pro-masked-exterior.json) over 120 rounds
measured 2.31 → 2.34 ms and 2.16 → 2.16 ms respectively. Across nine
builds, median optimized build time was 373.66 → 367.89 ms. Both optimized
executables were 38,800 bytes.

**Independent kernels.** Each [benchmark](masked.ingot) checks a reduction
over 65,537 inputs, including a one-lane tail. After a discarded warm-up,
the two compilers alternated order over [12 rounds](apple-m4-pro-masked-kernels.json).
The table shows medians of per-iteration measurements from `ingot bench`,
with 12 iterations per round.

| Kernel | Before (µs) | After (µs) | Before (million cycles) | After (million cycles) |
|---|---:|---:|---:|---:|
| Integer growth | 2,936.50 | 1,042.71 | 12.77 | 4.47 |
| Floating-point decay | 662.00 | 576.79 | 2.84 | 2.48 |
| Collatz steps | 15,039.58 | 14,974.17 | 59.96 | 59.97 |
| Integer power | 172.00 | 172.67 | 0.74 | 0.74 |
| 64-bit bit count | 1,542.00 | 1,566.54 | 6.68 | 6.69 |

Integer growth and floating-point decay used **65.0%** and **12.7%**
fewer cycles. Splitting every eligible local had increased cycle counts
on the bit-counting kernel. The final rule avoids the extra register for
integers that the loop header does not read. The last three controls
stayed within 0.2% of their original cycle counts.

## Method and limits

Wall times include process launch through exit. Each command gets one
discarded warm-up. The harness rotates command order within each round.
It records every timed sample in milliseconds, compiler identities and a
digest of the source snapshot. New runs also record input byte counts and
SHA-256 digests, executable sizes and peak resident memory. Compare medians
within a run. Small differences can be noise, especially for programs that
finish in a few milliseconds.

**Builds.** Each invocation gets a fresh output directory. Ingot runs
`check`, `build --fast` (O0) and `build` (O2) with JSON diagnostics.
Both builds include check removal, LLVM IR, linking and source debug output.
C++17 and Rust use O2 and the same CPU target as Ingot on M4. Go uses
`go build -buildvcs=false` with a warm, isolated standard-library cache
and a fresh source path to recompile the main package. The comparison excludes
building the compilers, fetching dependencies and warming the filesystem.
The reference programs have fewer CLI modes and use installed or cached
libraries. Ingot processes standard-library source. The build columns
measure developer wait time for these programs, with unequal amounts of work.

**Runtime.** Unless a worker count is specified, the benchmarks use one
application thread and `GOMAXPROCS=1` for Go. They run optimized binaries
with cached regular files and no instrumentation. Input generation, file setup
and output validation are outside the timer. A nonzero status, stderr or
incorrect output fails the run. Library choices, allocation, buffering,
hash functions and code generation all affect the numbers.

**Memory and size.** Each timed application runs as a fresh child. The
harness uses `wait4` to pair that child's peak RSS with its wall time and
converts Linux KiB or macOS bytes to bytes. RSS includes runtime and mapped
pages. It does not measure total allocations. Executable size is the last
build's file size with the toolchain's usual symbols, excluding separate
debug bundles and shared libraries.

- [Line counting](linefreq) uses LF-delimited binary keys, first-seen order,
  8 KiB input and 64 KiB buffered output. The default [fixtures](../scripts/bench_linefreq.py)
  use 16-byte keys except for the 1,024-byte case. Python checks every count
  and output byte. The Ingot implementation uses SIMD for delimiter search.
- [Byte histograms](bytehist) use the [sequential algorithm](#byte-histograms)
  with 256 unsigned 64-bit totals and checked merging of 64 KiB blocks.
  The [generator](../scripts/bench_bytehist.py)
  repeats a 1 MiB seed-42 block 64 times and adds an 8,193-byte tail.
  The skewed input zeros all but one byte per 128. Python checks all 256 rows.
- [Mandelbrot](mandel) uses the full view, 1,001 × 769 pixels, 256 iterations,
  scalar single-precision arithmetic and a binary PGM. Every run must match
  the same whole-file SHA-256 digest. C++ disables floating-point contraction.
