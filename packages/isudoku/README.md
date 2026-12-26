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
It checks classifications and unique grids. The native tests exercise
invalid bytes, split CRLF, recovery after long lines and exact counts
on small puzzles.

```sh
cargo test --release --locked -p ingot-driver --test test_cmd -- isudoku
scripts/bench_isudoku.py --rounds 5
```

The initial scalar run on Apple M4 Pro processed 160 records and
81,526 nodes in 15.36 ms (median of five optimized runs after warm-up).
This includes process startup, reading the input and writing reports.
Both native modes produced identical output.
