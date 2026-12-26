# Conformance tests

Small programs, each with an expected outcome. A compiler conforms if every test here
behaves as its header says. The suite is the shared reference for anyone implementing
Ingot: two implementations that pass it agree on everything it covers.

The first cases predate the compiler. When a test disagrees with the
[specification](../docs/README.md), the specification wins and the test is fixed.

## Running tests

From the repository root, [build the compiler](../README.md#trying-it)
and select one case, a directory or the whole suite. Empty selections fail.

```sh
target/release/ingot conformance --list conformance/concurrency
target/release/ingot conformance conformance/types/builtin_ord_composite.ingot
target/release/ingot conformance conformance/format
target/release/ingot conformance conformance
```

With no path the selection is the entire `conformance` directory. Use
`--help` for usage or `--list` to check the selected headers and markers
without compiling or running the programs. The list has one tab-separated
expectation and path per case, including cases for other targets. An empty
selection or malformed metadata fails before any rows are printed.

The [runner](../crates/driver/src/conformance.rs) checks the expected
diagnostics or behavior of each program. The [workspace test](../crates/driver/tests/conformance.rs)
compares the exact set of passing cases with [expected_pass.txt](../crates/driver/tests/expected_pass.txt).
Review the expected output before adding a pass to the list. Any failure,
missing case, unlisted pass or skip fails verification. A missing native toolchain
counts as a skip. The [local Linux gate](../COMPILER.md#local-linux-tests)
uses the same passing list as macOS. [The repository gate](../scripts/verify.sh)
also checks that repeated runs of `check --json` agree after removing timings.

## Choosing a fixture

| Behavior | Examples |
|---|---|
| Ownership across branches | [Payload transfer](ownership/nested_payload_consumed.ingot), [leak](ownership/nested_payload_leaked.ingot), [conflicting overwrite](ownership/linear_overwritten_through_borrow.ingot) |
| Borrowing across iterations | [Live alias](borrows/reservation_loop_alias.ingot), [list growth](borrows/reservation_loop_growth.ingot) |
| Package boundaries | [External JSON client](programs/json_client/main.ingot), [private representation](packages/reject_json_representation/main.ingot) |
| Runtime and parallelism | [Channel transfer](concurrency/channel_transfer.ingot), [selection](concurrency/select_ready.ingot), [parallel reduction](kernels/par_reduce.ingot) |
| SIMD and memory | [Tail loads](simd/load_tail.ingot), [guarded stores](simd/store.ingot), [kernel guard pages](kernels/simd_guard_pages.ingot) |
| Output and cost | [Custom printers](format/format_custom.ingot), [structural widths](format/format_structural.ingot), [vectors and masks](format/format_simd.ingot), [check removal](cost/store_has_no_check.ingot) |

## Layout

A test is a single `name.ingot` file, or a directory with a `main.ingot` in it (for
tests that need more than one module). A single file is the root module of a package
named after its file stem, converted to an identifier as in [tools §1](../docs/impl/tools.md).
A directory is compiled as a package named after the directory, unless
it has an `ingot.toml`, which then names the package and is itself under test (it is the
only way to test E17xx). `main.ingot` is the package's root module (spec section 2), so
a test that imports its own modules writes `import dirname.lib;`. Only the header of
`main.ingot` is read; the other files of a directory test have none.

A directory test may hold other packages, subdirectories with an `ingot.toml` of their
own, that its manifest names as path dependencies (the only way to test two packages).
Markers count in every file of the test, the dependencies' files and manifests included.
For git dependencies the harness uses the test's `cache` directory as `$INGOT_CACHE`
when it has one, and an empty cache otherwise; it never fetches.

These are conventions of the test harness. A command-line `ingot check DIR` needs a real
`ingot.toml` (E1701 otherwise), and a file called `x.fixed.ingot` is an ordinary module.
In a directory test, `main.fixed.ingot` is the fix result of `main.ingot`, and is not
loaded as a module. The standard library (`std/`) is available to every test.

## Header

Each test starts with directive lines:

| Directive | Meaning |
|---|---|
| `//! expect: accept` | `ingot check` reports nothing |
| `//! expect: reject` | `ingot check` reports exactly the diagnostics marked in the file |
| `//! expect: run` | the program builds, runs, and exits with the status given by `//! exit:` (default 0) |
| `//! expect: trap` | the program builds, runs, prints one trap line and exits with status 101. Both pipelines print the same line, byte for byte |
| `//! stderr: TEXT` | in a `run` test, one expected line of standard error. When present, the program's standard error must be exactly these lines, in order, under both pipelines. Absent: standard error is not compared |
| `//! expect: cost` | `ingot check` reports nothing, and the checked costs match the markers exactly |
| `//! section: N, M` | the specification sections the test exercises |
| `//! target: NAME` | run only for that target. Absent: all targets |

## Markers

A marker is a trailing comment `//~ CODE` on a source line.

A marker in an `ingot.toml` is written `#~ CODE`, since `#` starts a TOML comment.

* In a `reject` test, `//~ E1101` means: a diagnostic with code `E1101` whose primary
  span starts on this line. The set of (code, line) pairs reported must equal the set
  marked. An unmarked diagnostic fails the test, and so does a missing one.
* In a `trap` test, `//~ T03` means: the trap line names this file, this line and code
  `T03`.
* In a `cost` test, `//~ KIND` marks a checked cost at that line.
  The runner compares the exact set of file, kind and line triples in
  `Analysis.cost`, equivalent to `ingot cost --fast`. Test optimizer
  measurements separately in the [CLI tests](../crates/driver/tests/cli.rs).
* In a `reject` test, `//~ related CODE ROLE` means: some diagnostic with code `CODE`
  reported for this test has a related span of role `ROLE` that starts on this line,
  in this file. Each such marker must be matched. Related spans with no marker are
  not compared, so a test checks only the roles it names.

Columns and message text are not compared. Related spans are compared only where a
`related` marker names them.

## Fix tests

`name.fixed.ingot` next to `name.ingot` is the expected result of `ingot fix` on the
original. Both texts are compared after removing directive lines and marker comments
and putting both in the canonical `ingot fmt` layout, so a fix is not required to
reproduce the layout of the original. The fixed file is also a test of its own and
expects `accept`.

## Rules for writing tests

* One behavior per test. A `reject` test should mark one code, on as few lines as the
  rule allows.
* A test must not trip any other rule. In particular: no unused local bindings, no
  `var` that is never mutated, no unused imports, no shadowing, and every non-`void`
  call result used.
* Prefer no imports. `run` and `trap` tests need `std.Env` for `main`, and concurrency
  tests need what they test. Avoid everything else in `std`, whose API is not settled.
* A `run` test reports failure through `@assert`, not through output.
* A `trap` test must reach its trap through a function parameter, so that the operation
  is not a constant expression (which would be error E0806 at compile time).
* Every code in [the catalog](../docs/impl/diagnostics.md) should have a test, and
  every fix a `.fixed.ingot`.

## What is covered

Count the current cases by expected outcome from the repository root.
Like the runner, this counts a directory with a `main.ingot` once. A
standalone `.fixed.ingot` file counts as its own `accept` case.

```sh
target/release/ingot conformance --list | cut -f1 | sort | uniq -c
```

The table counts explicit diagnostic and trap markers. A `run` case can also check a trap through its expected stderr,
as [stack_exhausted](concurrency/stack_exhausted.ingot) does for T11 and
[mutex_deadlock](concurrency/mutex_deadlock.ingot) does for T13.

| Group | Codes with a test | Codes without one |
|---|---|---|
| E01xx | 3 of 11 | E0101, E0102, E0103, E0106, E0107, E0108, E0110, E0111 |
| E02xx | 7 of 13 | E0202, E0203, E0208, E0211, E0212, E0213 |
| E03xx | 17 of 17 | |
| E04xx | 23 of 23 | |
| E05xx | 23 of 23 | |
| E06xx | 13 of 13 | |
| E07xx | 10 of 10 | |
| E08xx | 13 of 13 | |
| E10xx | 6 of 6 | |
| E11xx | 5 of 5 | |
| E12xx | 6 of 7 | E1207 |
| E13xx | 5 of 5 | |
| E14xx | 10 of 10 | |
| E15xx | 13 of 14 | E1518 |
| E16xx | 5 of 6 | E1605 |
| E17xx | 11 of 12 | E1704 |
| traps | 7 of 17 | T02, T05, T08, T09, T10, T11, T12, T13, T16, T17 |

Markers cover 177 of the 205 active catalog codes. The totals exclude retired
codes E0512 and E0513.

E1701 for a *missing* `ingot.toml` has no conformance test, because the harness supplies
a manifest by convention; `crates/driver/tests/cli.rs` covers it. The other cases of
E1701, E1702 and E1705 have tests in `packages/`, and so do the dependency codes
E1703 and E1708 to E1712.
