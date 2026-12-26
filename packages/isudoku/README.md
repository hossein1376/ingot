# isudoku

The [Ingot library](main.ingot) classifies 9×9 Sudoku puzzles.
Pass `solve(line)` exactly 81 ASCII bytes in row-major order. Digits
1–9 are givens. Both `0` and `.` represent empty cells. Whitespace
inside the record is significant.

| Report status | Meaning |
| --- | --- |
| `invalid` | Wrong length, invalid byte or repeated given in a row, column or box |
| `unsolvable` | The givens pass those checks but have no completion |
| `unique(grid)` | Exactly one solution, returned as 81 ASCII digits |
| `multiple` | At least two solutions |

`Records.init(input)` borrows a reader. `next()` accepts LF, CRLF
and a final unterminated record. An empty line is invalid. A terminal
LF does not add a record. The reader retains only an 8 KiB buffer and
up to 83 record bytes, sufficient to reject overlong lines even after
removing a CR. Consume the borrowed line before advancing the reader.

## Command line

```sh
cargo build --release --locked --bin ingot
target/release/ingot build examples/isudoku -o target/isudoku
target/isudoku puzzles.txt
target/isudoku --mode parallel --workers 4 --stats < puzzles.txt
```

```text
isudoku [--mode scalar|parallel] [--workers N] [--stats] [--] [FILE|-]
```

The [executable](../../examples/isudoku/main.ingot) reads stdin if
the path is omitted or `-`. Use `--` before a filename beginning
with a dash. It finishes each record before starting the next and
writes exactly one line per record, in order. A unique solution is
`unique`, a space and 81 digits. Other lines are `invalid`,
`unsolvable` or `multiple`. All four classifications count as
success. An invalid record does not stop the stream.

Scalar is the default. Only parallel mode accepts `--workers`. Set
it to 1 for cooperative execution or 2–16 to request that many CPU
helpers in addition to the dispatcher. Omitting the count uses the
[scheduler setting](../../docs/std/sched.md#spawn-workers), normally 1.

`--stats` writes one line to stderr on success. Each field is a
decimal `name=value`. The first five fields count records and each
classification. The rest sum [visits and branch counters](#parallel-search)
over all records. `stops` counts early stop requests. `drain_ns` is
their total drain time. The counters saturate at the `u64` maximum.

Exit status 3 means allocation failed, 4 means usage, 5 means output
failure or an input/stdout file alias, and 6 means input failure
(including close) or external cancellation. Earlier reports may
already have been written. The CLI checks for aliases after the shell
has opened the descriptors, so redirecting with `>` can still truncate
an input file before the CLI starts.

## Scalar search

The solver tracks nine-bit digit masks for each row, column and box.
At each node it chooses the empty cell with the fewest legal digits,
breaking ties in row-major order. Zero choices reject that branch.
Each level of the explicit stack records the cell and remaining
candidates. Search tries digits in ascending order and undoes each
placement on backtracking. The first solution is saved until either
the search finishes or a second solution establishes ambiguity.

`Report.nodes` counts the valid starting board and one visit per
attempted placement. This includes forced moves, contradictions and
completed boards. Invalid records count zero. Counts saturate at
the maximum `u64`. The scalar search has fixed storage and performs
no heap allocation.

## Parallel search

`solve_parallel(line, heap, clock)` returns a `ParallelReport` or a
`SolveErr`. Pass `.none` for the clock to skip timing. Its `report`
has the same classification and unique grid as `solve`.

The coordinator follows forced moves and expands a board into one
child per legal digit at a branch. Each completion belongs to exactly
one child because they disagree at that cell. Breadth-first splitting
stops at a frontier of at most 16 boards. A puzzle decided without a
fork needs no spawned tasks.

A cooperative task per branch owns its scratch arrays and lends them
to the numeric search until join. [CPU helpers](../../docs/std/sched.md#spawn-workers)
can run these searches. Each polls on entry and every 32 visits.
The coordinator reserves one channel slot for each branch, so a task
can always deliver its final report even after cancellation. A search
that observes cancellation reports interruption separately from a
branch with zero solutions.

The coordinator requests cancellation once reports establish two
solutions and some reports remain outstanding. It waits for the
whole scope and drains late reports before returning. Otherwise it
needs every branch to establish uniqueness or impossibility. No
schedule can select a different unique grid. An interrupted caller
gets `.canceled`, and a failed allocation returns `.alloc`.

* `report.nodes` includes the splitter and all searches. Counts can
  vary with scheduling on ambiguous boards.
* `started` counts branches, including jobs run cooperatively.
  `interrupted` counts searches that observed cancellation.
  `interrupted_nodes` counts **all** visits in those searches,
  including work done before cancellation.
* `stop_requested` indicates an early stop. With a clock, `drain_ns`
  measures the time from the request through collection of all
  reports. An outstanding branch may already have finished. A stop
  can therefore record zero interrupted searches.

## Verification

The [independent reference](../../scripts/bench_isudoku.py) solves an
exact-cover problem with 729 possible placements and 324 constraints.
It checks all 160 generated and fixed cases against both the scalar
and parallel CLI in fast and optimized builds. It also compares the
entire ordered output of every timed run. The [native tests](../../crates/driver/tests/test_cmd/isudoku.rs)
exercise invalid bytes, split CRLF, oversized lines, aliases, write
and close errors, scheduling and reuse. The Ingot tests check visit
counts, cancellation and counter saturation.

```sh
cargo test --release --locked -p ingot-driver --test test_cmd -- isudoku
scripts/bench_isudoku.py --rounds 5
```

## Measuring one search

```sh
target/release/ingot asm packages/isudoku/main.ingot --fn isudoku.solve
target/release/ingot bench packages/isudoku --filter backtracking --iterations 100
```

The [benchmark block](tests.ingot) solves the same backtracking puzzle
on each call. Timing includes verifying all 81 output bytes and the
2,232 visited nodes. It excludes process startup, parsing a file of
records and writing results. To inspect the recursive search itself,
use `--fn isudoku.search`.

## Benchmark

Apple M4 Pro, macOS, optimized CLI. Each cell is the median elapsed
time in milliseconds over five fresh processes after warm-up. The
benchmark rotates the order of configurations and includes startup,
file input, output and `--stats`. Columns 1–12 use parallel mode.
One worker runs all branches cooperatively.

| Input | Records | Scalar | 1 | 2 | 4 | 8 | 12 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Hard unique | 64 | 68.03 | 68.69 | 40.78 | 29.16 | 27.17 | 26.72 |
| Hard multiple | 64 | 100.73 | 110.90 | 50.63 | 34.18 | 28.67 | 28.40 |
| Empty grids | 128 | 4.02 | 16.23 | 14.58 | 15.05 | 15.18 | 14.70 |
| Forced moves | 512 | 4.61 | 4.44 | 4.59 | 4.58 | 4.56 | 4.55 |
| Mixed | 2,560 | 187.43 | 252.72 | 162.66 | 138.13 | 130.13 | 130.24 |

Each set repeats 16 times. The two hard sets each contain four
generated puzzles selected for high scalar work. The forced set
removes the diagonal of 32 solved grids. The mixed set includes all
160 reference cases, of which 62 are invalid. These are synthetic
workloads. The shortest measurements include substantial startup cost.

All configurations visited 473,056 nodes on hard unique boards.
Eight helpers improved throughput from 941 to 2,356 puzzles/s on
that set and from 635 to 2,233 puzzles/s on hard multiple boards.
At eight helpers, the mixed input improved from 13,658 to 19,672
records/s. It also used 311 ms of CPU time and 2.12 MiB peak RSS,
up from 186 ms and 1.48 MiB scalar. Twelve helpers added little.

### Cancellation and extra work

The table shows medians at eight helpers. Drain time is the mean
per stop within each run, then the median across runs. It includes
the scheduler and late reports. It gives no upper bound on latency.

| Input | Scalar nodes | Parallel nodes | Stops | Interrupted branches | Visits in interrupted branches | µs per stop |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Hard multiple | 745,904 | 718,304 | 30 | 102 | 86,784 | 13.50 |
| Empty grids | 11,776 | 104,749 | 128 | 7 | 384 | 2.25 |
| Mixed | 1,304,416 | 1,588,583 | 686 | 298 | 116,576 | 3.57 |

Search order can save work on hard ambiguous puzzles. On empty
grids, nine short branches usually finished before the coordinator
could stop them. The solver visited almost nine times as many nodes
as the scalar search. Forced boards launched no branches. Use scalar
for inexpensive puzzles and try four or eight helpers for hard ones.
