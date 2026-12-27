<h1 align="center">
  <img src="assets/logo.jpg" alt="Ingot" width="520">
</h1>

<p align="center">
  <strong>A safe, performance-oriented systems language for AI agents to write.</strong>
</p>

Ingot is a systems language with explicit allocation, checked borrowing
and structured concurrency. Functions declare their errors and the origins
of returned borrows. The compiler checks that each linear resource is
consumed on every exit path. Bounds violations and ordinary integer
overflow trap in both build modes.

[Language primer](docs/primer.md) · [Specification](docs/README.md) ·
[Compiler guide](COMPILER.md) · [Roadmap](ROADMAP.md)

## Trying it

Build the Rust compiler from the repository root. Native builds and tests
on Apple M4 require the macOS Command Line Tools and Homebrew's
`llvm@22` (`brew install llvm@22`). Linux builds need `clang-22`, glibc
development files, GCC runtime libraries and an ELF linker.
Checking source requires no LLVM installation.

```sh
cargo build --release --locked --bin ingot
target/release/ingot targets
target/release/ingot check --all-targets examples/jsonfmt
```

On M4, build the [JSON formatter](packages/json/README.md#command-line-use)
and run its library tests.

```sh
target/release/ingot build examples/jsonfmt -o target/jsonfmt
printf '%s\n' '{ "value": [1.2500, true] }' | target/jsonfmt
# {"value":[1.25,true]}
target/release/ingot test packages/json
target/release/ingot test --opt packages/json
```

Inspect the [Sudoku solver](packages/isudoku/README.md) and time one
puzzle. Every iteration checks the solution and the search count.

```sh
target/release/ingot asm packages/isudoku/main.ingot --fn isudoku.solve
target/release/ingot bench packages/isudoku --filter backtracking --iterations 100 --json
```

To find where the compiler spends time, add
[`--timings`](docs/impl/tools.md#compiler-timings) to `check` or `build`.
The table goes to stderr. With `--json`, read `timings_ns` in the summary.
Native builds also report the breakdown of LLVM time in `llvm_ns`.

```sh
target/release/ingot build --fast --timings examples/linefreq -o target/linefreq
```

For repeated edits, start an [incremental build session](docs/impl/tools.md#incremental-builds).
Press Enter for the first build and again after each edit. Ctrl-D ends the
session and drops its cache. Use ordinary `ingot build` for release
benchmarks so LLVM can optimize across the whole program.

```sh
target/release/ingot build --incremental --timings examples/jsonfmt -o target/jsonfmt
```

Count calls made while sorting three lines. Use a fresh output path for
each run you want to keep.

```sh
target/release/ingot build --profile examples/isort -o target/isort
printf 'pear\nkiwi\npear\n' | INGOT_PROFILE=target/lines.igprof target/isort
target/release/ingot profile target/lines.igprof --json
```

Find the solver's calls to `available` and preview a rename. Positions
use one-based lines and byte columns. Omit `--dry-run` to apply the
checked edits to the package.

```sh
target/release/ingot query refs packages/isudoku/main.ingot:27:4
target/release/ingot rename packages/isudoku/main.ingot:27:4 available_digits --dry-run
```

### A first program

Save this as `target/number.ingot`. It numbers lines from standard input.
Each line borrows the reader's buffer until its last use. The deferred
cleanup runs at end of input and on either read or write failure.

```ingot
import std.Env;
import std.io.LineErr;
import std.io.LineReader;
import std.io.WriteErr;
import std.mem.Heap;

enum Error {
    input: from LineErr,
    output: from WriteErr,
}

pub fn main(env: &Env) -> void ! Error {
    var lines = LineReader[Heap].init(env.stdin, env.heap);
    defer { lines.deinit(); }

    var number: i64 = 0;
    loop {
        let line = try lines.next() orelse { return; };
        number += 1;
        try @format(env.stdout, "{:4}  {}\n", number, line);
    }
}
```

```sh
target/release/ingot build target/number.ingot -o target/number
printf 'pear\nkiwi\n' | target/number
#    1  pear
#    2  kiwi
```

## Platforms

| Target profile | Available commands |
|---|---|
| `aarch64-macos-m4` | Check, build, run, test, benchmark and inspect assembly |
| `x86_64-linux-baseline` | Check, build ELF executables and objects, run and test on x86-64 Linux (SSE2) |
| `x86_64-linux-znver4` | Check and build ELF executables and objects for Zen 4 |
| `x86_64-windows-znver4` | Check only |

On x86-64 Linux the default profile is the baseline. To build from macOS,
configure a [Linux sysroot and linker](COMPILER.md#local-linux-tests).

```sh
target/release/ingot build --target x86_64-linux-baseline examples/itee -o target/itee
```

With LLVM 22 installed, you can also emit a [System V AMD64](docs/impl/pipeline.md#system-v-amd64-c-abi)
object on Linux or macOS without a Linux SDK.

```sh
target/release/ingot build --emit=obj --target x86_64-linux-baseline \
    crates/driver/tests/ir/sysv.ingot -o target/sysv.o
```

This example needs the [C test driver](crates/driver/tests/ir/sysv.c) and
its companion objects to run. The [local Linux tests](COMPILER.md#local-linux-tests)
exercise C interop, standalone programs and the Linux-hosted compiler
on Apple silicon.

See the [target model](docs/04-hardware.md#24-targets) for CPU features and
layout guarantees. The [specification](docs/README.md) also describes
features under development.

## Status

- **Compiler.** The bootstrap compiler checks generics, interfaces,
  constants, ownership and task boundaries. The M4 backend supports
  fixed-width SIMD, [CPU kernels](docs/impl/kernels.md) and the
  [C ABI](docs/impl/pipeline.md#m4-c-abi), including aggregate arguments,
  returns and callbacks.
- **Runtime.** Set [`INGOT_SCHED_WORKERS`](docs/std/sched.md#multiple-dispatchers)
  to run parking tasks on up to 16 dispatchers. The default is one.
  Native workers handle data-parallel work. Direct compute tasks can
  use a separate, opt-in pool.
- **Library.** The [module guide](docs/std/plan.md) covers allocators,
  collections, streams, files, IPv4 TCP and the supported format strings.
- **Tools.** Use `check --json` for diagnostics with source edits and
  `cost --fast` for checks, allocations and concurrency decisions.
  [Optimized cost reports](docs/impl/tools.md#optimized-costs) add missed
  inlining, loop vectorization and stack frames. Inspect optimized code with
  [`asm`](docs/impl/tools.md#ingot-asm-file---fn-name) and measure
  [`bench` blocks](docs/impl/tools.md#ingot-bench-path---filter-text---iterations-n)
  with per-iteration timings and available hardware counters.
  [Execution profiles](docs/impl/tools.md#execution-profiles) count function
  calls, loop iterations, surviving checks and heap traffic. M4 builds include
  source locations in a matching `.dSYM` bundle.

## Examples

Build any [example](examples/) with `target/release/ingot build examples/NAME -o target/NAME`.
Each guide covers the command line and the reusable package.

| Area | Guides |
|---|---|
| Parsing and validation | [jsonfmt](packages/json/README.md), [jsonlcheck](packages/jsonlcheck/README.md) |
| Text and records | [linefreq](packages/linefreq/README.md), [igrep](packages/igrep/README.md), [isort](packages/isort/README.md), [ijoin](packages/ijoin/README.md), [iwc](packages/iwc/README.md) |
| Streams and files | [b64](packages/base64/README.md), [hexview](packages/hexview/README.md), [itee](packages/itee/README.md), [ifollow](packages/ifollow/README.md), [ipack](packages/ipack/README.md), [idu](packages/idu/README.md) |
| SIMD and parallel computation | [pcmstat](packages/pcmstat/README.md), [pgmblur](packages/pgmblur/README.md), [bytehist](packages/bytehist/README.md), [mandel](packages/mandel/README.md), [nbody](packages/nbody/README.md), [isudoku](packages/isudoku/README.md), [ipalette](packages/ipalette/README.md) |
| Networking | [iechod](packages/iechod/README.md), [ifetch](packages/ifetch/README.md), [iserve](packages/iserve/README.md) |

## Working on Ingot

| I want to… | Start here |
|---|---|
| Write Ingot | [Primer](docs/primer.md), [language rules](docs/README.md) and [standard library](std/) |
| Change the compiler | [Compiler guide](COMPILER.md), [implementation reference](docs/impl/README.md) and [source](crates/) |
| Compare build and runtime performance | [Baseline, reference programs and measurements](benchmarks/README.md) |
| Add a regression test | [Conformance guide](conformance/README.md) and [driver tests](crates/driver/tests/) |
| Check a safety argument | [Ingot Core](docs/impl/core.md) and [Rocq proofs](proofs/core/README.md) |
| Set up an editor | [Language server](LSP.md) and [editor integrations](editors/README.md) |
| Choose work | [Roadmap](ROADMAP.md) and [features deferred past v1](docs/later.md) |

## License

Licensed under either of

* Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <https://www.apache.org/licenses/LICENSE-2.0>)
* MIT license ([LICENSE-MIT](LICENSE-MIT) or <https://opensource.org/licenses/MIT>)

at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for
inclusion in the work by you, as defined in the Apache-2.0 license, shall be dual
licensed as above, without any additional terms or conditions.
