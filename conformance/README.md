# Conformance tests

Small programs, each with an expected outcome. A compiler conforms if every test here
behaves as its header says. The suite is the shared reference for anyone implementing
Ingot: two implementations that pass it agree on everything it covers.

The first cases predate the compiler. When a test disagrees with the
[specification](../docs/README.md), the specification wins and the test is fixed.

## Baseline before the redesign

On `aarch64-macos-m4` with LLVM 22.1.8, the R2 compiler with contextual `scope`
and `spawn` (`cd6052d`) passes **748 of 753 cases**, with five failures and no skips.

| Failing cases | Missing behavior |
|---|---|
| [dot](simd/dot.ingot), [mask_count](simd/mask_count.ingot), [load_out_of_bounds](simd/load_out_of_bounds.ingot) | B4 vector and mask code generation, including the T14 bounds trap |
| [saxpy](kernels/saxpy.ingot) | The back end stops at a check marked B4. Executing the dispatch also needs B5 kernel lowering and `exec.simd`. |
| [format_specs](format/format_specs.ingot) | The baseline had no writer or result type for `@format`. The [standard output milestone](../docs/std/plan.md#standard-output-and-formatting) resolved this. |

`ingot conformance` exits 1 while any case fails. [The verification script](../scripts/verify.sh)
prints this result for information. The [ratchet test](../crates/driver/tests/conformance.rs)
compares the passing cases with [expected_pass.txt](../crates/driver/tests/expected_pass.txt).
A lost pass, a new pass absent from the list or a skipped case fails verification.
The [§12 reservation cases](../proofs/core/borrowing/reservation/README.md)
add eleven passing cases to this baseline. The [loop](borrows/reservation_loop.ingot),
[live alias](borrows/reservation_loop_alias.ingot) and [list growth](borrows/reservation_loop_growth.ingot)
cases cover repeated reservations.

The [JSON client](programs/json_client/main.ingot) imports the independent
[library](../packages/json/) by path. It tests ownership across packages,
different tree and string allocators, swapping owned subtrees and retry
after serialization fails.
The [representation checks](packages/reject_json_representation/main.ingot)
reject unchecked construction of a float and mutation of a string's
private storage. The [package tests](../packages/json/tests.ingot) cover
Unicode escapes, duplicate keys, binary64 round trips and cleanup at
every allocation failure. The [driver](../crates/driver/tests/test_cmd.rs)
runs them under both native pipelines.

The nested payload cases cover
[valid transfers](ownership/nested_payload_consumed.ingot),
[leaks](ownership/nested_payload_leaked.ingot) and
[overwrites](ownership/linear_overwritten_through_borrow.ingot).
The `match` cases check [moves and linear cleanup](ownership/match_else.ingot)
and [borrow conflicts](borrows/match_else.ingot) in `else` arms.
The [format checks](format/format_specs.ingot) accept a borrowed
writer and a handled result. The [field width example](format/format_width.ingot)
checks the exact bytes emitted by `@format` and `@debug` in both native
pipelines. The [negative cases](format/format_writer.ingot)
reject an invalid writer, unhandled write errors and calls to the
package-private constructor. The [standard input cases](errors/read_stdin.ingot)
reject direct construction of a reader, an immutable or still-borrowed
destination and an unhandled result. The [JSON CLI tests](../crates/driver/tests/cli.rs)
also supply pipes and redirected files to the compiled program.

The [integer](arith/nontrapping_builtins.ingot) and
[scalar float](simd/float_scalar_math.ingot) cases compare constant
evaluation with native results. [Unchecked arithmetic](unsafe/unchecked_arithmetic.ingot)
compares valid inputs with checked reference values. Separate checks
reject [missing unsafe blocks](unsafe/needs_unsafe_unchecked.ingot) and
[constant evaluation of unsafe code](consteval/not_constant_unsafe.ingot).

[Structural hashing](types/builtin_hash.ingot) checks the bytes contributed
by generated methods and nested user implementations. Other cases cover
[borrowed keys](types/borrowed_key.ingot), [float rejection](types/builtin_hash_reject.ingot)
and [distinct methods with the same name](types/interface_method_names.ingot).

The [`linefreq` client](programs/linefreq_client/main.ingot) forces 32
different keys to probe from the same slot through repeated growth.
The [borrow checks](packages/reject_linefreq_borrow/main.ingot) reject
mutation and destruction while a borrowed entry key is still in use.
They also reject resetting an allocator still borrowed by a table
returned from `count_lines`.

Both native builds now run [mask counting](simd/mask_count.ingot) and
report [T14 for a short vector load](simd/load_out_of_bounds.ingot).
The [store tests](simd/store.ingot) cover unaligned vector writes,
unchecked access and every tail length up to a guard page.
[Gather and scatter](simd/gather_scatter.ingot) exercise both index widths.
The [range](simd/scatter_out_of_bounds.ingot) and [duplicate](simd/scatter_duplicate.ingot)
cases check T14 before T15. The [borrow cases](simd/memory_borrow.ingot)
reject competing writes, including through an unchecked operation.
The [vector calls](simd/vector_values.ingot) cover signed and unsigned
comparisons, floating-point NaNs, mask bytes and PCM rail counts.
The [borrow case](simd/load_borrow.ingot) rejects conflicting mutation
of the source while evaluating the index of either kind of load.
The [cost case](cost/load_has_no_check.ingot) checks that a loop guarded
by `@lanes` removes the matching bounds check and keeps a wider one.

[Lane operations](simd/lanes.ingot), [shuffles](simd/shuffle.ingot) and
[byte lookup](simd/lookup.ingot) run with constant generic indices and
mixed vector widths. The [conversion cases](simd/vector_conversions.ingot)
check narrowing, signedness, NaNs, infinities and ties to even.
[Native-width aliases](types/simd_aliases.ingot) are checked against the
target profile. [Eager selection](types/eager_select.ingot) evaluates both
choices, [preserves their possible origins](borrows/select_origins.ingot)
and [rejects dropping a linear choice](ownership/select_linear.ingot).

Both builds run the [dot product](simd/dot.ingot). The
[arithmetic case](simd/arithmetic.ingot) checks integer wrapping and
saturation, signed widening, floating-point reduction order, fused
rounding, NaNs and signed zeros. The [tail case](simd/load_tail.ingot)
ends a slice at an inaccessible page and tests every remaining length
from zero through 65 bytes with a 64-lane load.

[Sequential dispatch](kernels/seq.ingot) covers nonzero ranges, neighbor
reads and argument evaluation order. Separate cases check [alias
conflicts](kernels/seq_borrow.ingot) and [reductions](kernels/seq_reduce.ingot).

[SAXPY](kernels/saxpy.ingot) now runs on `exec.simd`. The [mask case](kernels/simd_masks.ingot)
compares all subranges of two guard-page-backed slices with `exec.seq`.
Further cases exercise [loops and early exits](kernels/simd_loops.ingot),
[arithmetic](kernels/simd_arithmetic.ingot) and [reductions](kernels/simd_reduce.ingot).

[Vectors and masks](kernels/simd_vectors.ingot), [signed enum tags](kernels/payload_enum_uniform.ingot),
[nested records](kernels/simd_structs.ingot) and [component conversions](kernels/simd_components.ingot)
run on all three CPU executors. [Guard pages](kernels/simd_guard_pages.ingot)
check subrange writes and masked reads of padded records. [Parallel vector
reductions](kernels/par_vector_reduce.ingot) exercise all 1024 partial
slots, an empty range and reuse across result widths.

The [`bytehist` client](programs/bytehist_client/main.ingot) checks 256
distinct expected frequencies across three counting paths.
[Chunks](concurrency/chunks.ingot) tests splits of a partially consumed
iterator. [Parallel iteration](concurrency/par_for_chunks.ingot) covers
global indices, generics and cleanup. A [custom `Split`](concurrency/par_for_split.ingot)
yields linear items and checks that `map_reduce` consumes each exactly once.
[Floating-point addition](concurrency/map_reduce.ingot) tests the grouping
of a reduction after one item has been consumed. [Callback bounds](concurrency/map_reduce_bounds.ingot)
reject mismatched signatures, unsafe captures and borrowed accumulators.
[E1406](concurrency/par_for_not_splittable.ingot) rejects an ordinary
iterator and a similarly named user interface.

[Native selection](concurrency/select_ready.ingot) checks direct,
indirect and spawned waits, `else`, chosen errors, argument order and
arms with borrowed and linear results.
[Task completion](concurrency/task_wait.ingot) exercises repeated waits
and multiple arms borrowing the same handle. [Linear handle checks](concurrency/task_wait_linear.ingot)
reject losing an unjoined handle or waiting after joining.
[Channel transfer](concurrency/channel_transfer.ingot) exchanges boxes in a
canceled scope and drains a closed channel. [Bounds](concurrency/channel_bounds.ingot)
and [ownership](concurrency/channel_ownership.ingot) cover element and allocator
constraints, lost values and early reuse of backing storage.
[Cancellation](concurrency/channel_cancel.ingot) interrupts a woken sender
and a parked receiver. [Competing senders](concurrency/channel_waiters.ingot)
retry on a single slot across several waves of tasks. The
[root receive](concurrency/channel_deadlock.ingot) and
[nested mutex](concurrency/mutex_deadlock.ingot) cases check T13 wait lists.

[File transfer](ownership/file_transfer.ingot) checks that read and write
handles can outlive their paths. [Ownership](ownership/file_handle.ingot)
and [borrow](borrows/file_reader.ingot) cases reject leaks, repeated close,
read after close and readers or writers that would survive their owners. Other cases
protect [file construction](names/file_construction.ingot) and
[runtime entries](names/runtime_entries.ingot). A [variadic C call](decls/variadic_scalars.ingot)
passes mixed integers, a pointer and a double to `snprintf`.

[Positional reads](concurrency/read_at_file.ingot) let two scoped tasks
share a file. [Ownership checks](ownership/read_at_file.ingot) reject
premature close, an escaping borrow and retrying a failed close.
The [cost case](cost/park_read_at.ingot) distinguishes a task-aware
read and its callers from a synchronous read or size query.

The [line reader loop](borrows/line_reader_loop.ingot) releases each
borrow before advancing. [Live aliases](borrows/line_reader_advance.ingot)
prevent advancing and [live views](borrows/line_reader_owner.ingot)
prevent early cleanup of the wrapper or file.

The [directory loop](borrows/directory_loop.ingot) borrows each entry
until its last use. [Live names](borrows/directory_entry.ingot) block
advancing or closing the cursor. A [directory handle](ownership/directory_handle.ingot)
is task-local and must be closed exactly once.

The [`igrep` client](programs/igrep_client/main.ingot) reuses a binary
pattern on a fixed allocator while rewriting the candidate buffer.
[Borrow checks](packages/reject_igrep_borrow/main.ingot) protect the
pattern and allocator and reject retaining a callback's line slice.

The [`hexview` client](programs/hexview_client/main.ingot) moves a partial
row, reuses the input buffer and renders a 16-digit offset in the minimum
line buffer. [Borrow checks](packages/reject_hexview_borrow/main.ingot)
reject overlapping buffers, mutation of borrowed storage, returning a
view of local storage and use of a moved view.

The [nested output example](format/buffered_writer.ingot) checks flush
ordering, moves and discard. The [borrow cases](borrows/buffered_writer.ingot)
protect the scratch slice and live writer aliases. The [ownership cases](ownership/buffered_writer.ingot)
check task locality and consumption on success and failure.

The [byte comparison case](types/byte_slice_compare.ingot) checks
unsigned ordering and equality for all one-byte pairs, then compares
shared slices ending at an inaccessible page to test the read bounds.

The [mutable slice example](programs/split_at_mut.ingot) splits nested
subranges and reuses their parents after the last child access.
[Rejection cases](borrows/split_at_mut.ingot) cover a live alias,
overlapping swaps, a local escaping through one half and retained loans.

The [passing list](../crates/driver/tests/expected_pass.txt) now includes
all **878 cases**.
The determinism check runs `ingot check --json` three times on 835 entries,
excluding standalone fix results.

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
| `//! expect: cost` | `ingot check` reports nothing, and `ingot cost` reports exactly the marked cost items |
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
* In a `cost` test, `//~ KIND` means: `ingot cost` reports an item of that kind whose
  span starts on this line. Every kind `ingot cost` reports is compared, and the set
  must be equal.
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

The 878 cases comprise 174 `accept`, 483 `reject`, 148 `run`, 11 `trap` and 62 `cost`.
Of the 44 fix results, 43 are separate `accept` cases. The remaining fix result
belongs to a directory test.

The table counts explicit diagnostic and trap markers, including those in cases
that still fail. A `run` case can also check a trap through its expected stderr,
as [stack_exhausted](concurrency/stack_exhausted.ingot) does for T11 and
[mutex_deadlock](concurrency/mutex_deadlock.ingot) does for T13.

| Group | Codes with a test | Codes without one |
|---|---|---|
| E01xx | 2 of 11 | E0101, E0102, E0103, E0106, E0107, E0108, E0109, E0110, E0111 |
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

Markers cover 176 of the 205 active catalog codes. The totals exclude retired
codes E0512 and E0513.

E1701 for a *missing* `ingot.toml` has no conformance test, because the harness supplies
a manifest by convention; `crates/driver/tests/cli.rs` covers it. The other cases of
E1701, E1702 and E1705 have tests in `packages/`, and so do the dependency codes
E1703 and E1708 to E1712.
