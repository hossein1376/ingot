# `isort`

The [library](main.ingot) collects byte lines from one or more streams
and sorts them together in memory. A line ends at LF or at the end of
its input. Empty input contributes no rows, a lone LF contributes one
empty row, and a trailing LF adds no extra row. CR, zero bytes and
invalid UTF-8 are data. Every output row ends in LF.

## Command-line use

```text
isort [-ru] [--mode heap|intro|parallel] [--workers N] [--timing] [--] [FILE ...]
```

```sh
target/release/ingot build examples/isort -o target/isort
printf 'pear\nkiwi\npear' | target/isort -u
# kiwi
# pear
printf 'banana\n' | target/isort -r first.txt - last.txt
target/isort --mode parallel --workers 4 --timing large.txt > sorted.txt
```

The [CLI](../../examples/isort/main.ingot) reads stdin when given no
files. Each `-` operand reads stdin from its current position. Each file
is a separate input. All lines participate in one unsigned byte ordering.

| Option | Effect |
|---|---|
| `-r` | Write in descending order. |
| `-u` | Write each distinct line once across all inputs. |
| `--mode heap` | Use sequential heapsort (default). |
| `--mode intro` | Use introsort on the caller by configuring one worker. |
| `--mode parallel` | Use [introsort with worker support](../../docs/03-concurrency.md#196-sorting-mutable-slices). |
| `--workers N` | Set 1–64 workers including the caller. Requires `--mode parallel`. |
| `--timing` | After output succeeds, write `sort_ns=N` and LF to stderr. |
| `--` | End option parsing. The first operand also ends option parsing. |

Short flags can be combined or repeated. Each long option can appear
once. Use `-- -r` for a file named `-r`
and `./-` for a file named `-`. The sort ignores locale settings and
performs no numeric conversion. All records must fit in memory.

The timer covers the sort, including any initial worker startup and
all batch joins. It excludes input, output and the final walk for
`-r` or `-u`. The parallel mode uses the runtime worker setting if
`--workers` is omitted. It can use the pool from 16,384 rows.

The CLI stops at the first failed input and closes each file it opens.
It starts writing only after every input and close has succeeded.
Output uses a 64 KiB buffer. A write or final flush failure may leave
a prefix on stdout. Diagnostics go to stderr.

| Status | Meaning |
|---:|---|
| 0 | All input and output succeeded. |
| 3 | Allocation failed. This takes precedence over a simultaneous close failure. |
| 4 | Invalid option. |
| 5 | Writing or flushing stdout or writing the timing line failed. |
| 6 | Opening, reading or closing an input failed. |

## Using the library

From a package under `examples/`, add a path dependency.

```toml
[deps]
isort = { path = "../../packages/isort" }
```

```ingot
import isort.Lines;
import std.Env;
import std.mem.Heap;

pub fn main(env: &Env) -> u8 {
    var lines = Lines[Heap].init(env.heap);
    defer { lines.deinit(); }
    lines.read(env.stdin) catch _ => { return 6; };
    // Ascending order, one copy of each distinct line.
    lines.write_sorted(env.stdout, false, true) catch _ => { return 5; };
    return 0;
}
```

- `read(input)` appends one stream through EOF. It copies each line
  before advancing the [line reader](../../docs/std/plan.md#buffered-line-reading).
  Close a file as soon as `read` returns. A missing final LF never joins
  its last line to the next file's first line.
- `len()` counts all stored lines, including duplicates. If `read` fails
  with `LineErr.read` or `LineErr.alloc`, the collection still owns every
  successfully appended line. The reader may have read ahead. Retrying
  from the current position can lose data.
- `write_sorted(output, reverse, unique)` sorts by [unsigned byte order](../../docs/std/str.md#decisions).
  A shorter prefix comes first. Reverse walks the order backwards.
  Unique emits one row from each run of byte-identical lines. Neither
  flag removes any rows, so the caller can write the same collection
  again. A `WriteErr` can leave a prefix in the output. The caller
  finishes any buffered writer.
- To time the steps separately, call `sort_heap()` or `sort_parallel()`,
  then `write(output, reverse, unique)`. Only `sort_parallel()` requires a
  `Send` allocator. The worker specialization supports `Str[Heap]`.
  `write` emits the current order and suppresses only adjacent duplicates
  when `unique` is set. Appending more input can break the order.
- `deinit()` releases each owned string and the list storage, including
  after a partial read or write. Readers and writers belong to the caller.

For `n` rows with `b` bytes of content, the heap holds O(b + n) data.
[Sorting](../../docs/std/plan.md#sorting) takes O(n log n) comparisons.
Heapsort uses constant extra space. Introsort uses O(log n) stack per
participant and at most 64 range descriptors. A comparison can scan the
entire common prefix.
The collection keeps duplicates in memory even when writing unique rows.

```sh
target/release/ingot test packages/isort
target/release/ingot test --opt packages/isort
```

## Benchmarks

The [cross-language comparison](../../benchmarks/README.md#sorting-and-json-parsing)
runs `--mode intro` alongside sequential C++, Rust and Go sorters on seven inputs.

### Parallel sorting

Run the [benchmark](../../scripts/bench_isort.py) from the repository
root with the optimized compiler and Python 3.9 or later.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_isort.py --lines 262144 --rounds 6 --workers 1 2 4 8
```

The script checks worker eligibility in both `ingot cost` and LLVM IR.
It rotates the modes, discards one warm-up per case and starts a fresh
process for each measurement. The sort timer includes worker startup.
Separate runs without `--timing` measure the full command from launch
through exit, including cached input and output to a new file. Every run
checks the status, stderr and all output bytes against Python's
`sorted(bytes)` order. Memory is the largest peak RSS reported by
`wait4` across the six timed command runs.

On an Apple M4 Pro with macOS 27.3.1 and LLVM 22.1.8, the median times
for 262,144 random 16-byte hex keys were as follows.

| Mode | Sort ms | Command ms | Peak KiB |
|---|---:|---:|---:|
| Heap | 59.78 | 73.99 | 18,048 |
| Intro | 32.04 | 46.46 | 18,048 |
| Parallel, 1 worker | 32.08 | 44.59 | 18,032 |
| Parallel, 2 workers | 17.82 | 32.57 | 18,064 |
| Parallel, 4 workers | 11.32 | 27.26 | 18,128 |
| Parallel, 8 workers | 8.80 | 24.02 | 18,256 |

Switching from heap to sequential introsort sped up sorting by 1.87×.
Eight workers gave another 3.64× over sequential introsort for sorting
and 1.93× for the whole command. The one-worker configuration exercises
the same sequential path as `intro`.

The size sweep uses prefixes of the random input. The skewed case
replaces 99 of every 100 keys with the same key. The duplicate case
samples 64 keys. Long lines share 512 bytes before or after their keys.
Binary records include empty lines, NULs and non-UTF-8 bytes. All times
below are medians in milliseconds. Parallel uses eight configured workers.

| Input | Rows | Heap sort | Intro sort | Parallel sort | Heap CLI | Intro CLI | Parallel CLI |
|---|---:|---:|---:|---:|---:|---:|---:|
| Random | 512 | 0.022 | 0.025 | 0.024 | 1.17 | 1.20 | 1.20 |
| Random | 8,192 | 0.638 | 0.604 | 0.600 | 2.23 | 2.18 | 2.16 |
| Random | 16,384 | 1.627 | 1.355 | 0.633 | 3.84 | 3.74 | 2.87 |
| Random | 65,536 | 9.526 | 6.438 | 1.941 | 14.33 | 11.45 | 7.03 |
| Sorted | 262,144 | 26.635 | 1.011 | 0.958 | 40.47 | 14.35 | 13.83 |
| Reversed | 262,144 | 26.073 | 1.171 | 1.180 | 38.92 | 13.62 | 13.75 |
| Skewed | 262,144 | 2.906 | 0.745 | 0.718 | 15.40 | 13.08 | 13.24 |
| Duplicates | 262,144 | 44.539 | 9.085 | 4.428 | 60.68 | 23.60 | 18.76 |
| Common suffix | 16,384 | 2.421 | 1.681 | 0.883 | 14.12 | 13.48 | 13.11 |
| Common prefix | 16,384 | 8.774 | 4.789 | 1.970 | 20.09 | 16.57 | 13.86 |
| Binary | 262,144 | 74.499 | 33.064 | 9.330 | 102.07 | 57.14 | 34.85 |

In a separate trial with a 2,049-row dispatch threshold and a 2,048-row
cutoff for finishing remaining work on the caller, eight workers first
beat sequential introsort on random keys between
4,096 and 6,144 rows. For 64 distinct keys the crossover was between
8,192 and 12,288 rows. The [worker path](../../docs/std/rt.md#sorting-batches)
starts at 16,384 to leave room for cheaper comparisons. Ordered inputs
finish on the caller after a scan and, if needed, a reversal. In the
skewed case the first partition leaves fewer than 4,096 active rows,
so the caller can finish them without starting helpers.

### Native byte comparison

Run the [benchmark](../../scripts/bench_isort.py) from the repository
root on macOS with Python 3.9 or later.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_isort.py --lines 65536 --rounds 12
```

To include an earlier binary, add `--baseline /path/to/old/isort`.
The optimized CLI, any baseline and `/usr/bin/sort` run without flags
under `LC_ALL=C`. All read the same cached file through stdin and write stdout to a fresh
file. Timings include process startup through exit and exclude file setup,
verification and cleanup. There is no `fsync`. Every run checks the exit
status, stderr and every output byte against Python's unsigned byte order.

The first three inputs use the same 65,536 random 16-byte hex keys.
The duplicate workload draws from 64 of those keys. The two long-line
inputs attach 512 identical bytes to the same 4,096 keys. The binary
workload has 65,536 records of length 0–64, with embedded LF replaced by
NUL. The generator uses seed 42.

Results on an Apple M4 Pro, macOS 27.3.1, LLVM 22.1.8. The baseline is
the optimized `isort` from `7120e58`. After one warm-up per command,
twelve rounds covered each ordering of the three commands twice. The
times are medians. Speedup is the median of the baseline time divided
by the new time within each round.

| Input | `sort` ms | Baseline ms | New `isort` ms | Speedup | New MiB/s |
|---|---:|---:|---:|---:|---:|
| Random | 10.84 | 16.99 | 13.04 | 1.30× | 81.5 |
| Sorted | 8.43 | 11.65 | 8.93 | 1.30× | 119.0 |
| Reversed | 8.89 | 12.32 | 8.91 | 1.38× | 119.2 |
| Duplicates | 11.95 | 15.61 | 12.23 | 1.28× | 86.9 |
| Common suffix | 3.68 | 3.95 | 3.76 | 1.04× | 548.9 |
| Common prefix | 5.19 | 19.24 | 5.57 | 3.50× | 370.9 |
| Binary | 14.26 | 19.45 | 18.37 | 1.06× | 112.2 |

The two `isort` builds had similar warm-up peak RSS measured by `wait4`.
Both used 5,696 KiB for random keys, 4,400 KiB with a common prefix and
7,248 KiB for binary data. The small differences in timing for the
common suffix and binary workloads are sensitive to run-to-run variation.

A separate [profiled build](../../docs/impl/tools.md#execution-profiles)
counts `Str.cmp` calls and nonzero `Heap.alloc` requests outside the timed
runs. The random input took 1,894,776 comparisons and 65,553 heap requests.
Both long-line cases took 85,706 comparisons and 4,109 heap requests. The
[native comparison](../../docs/impl/pipeline.md#7-code-generation-requirements)
can resolve differences in the first four bytes inline. When those
bytes match, a bounded `memcmp` handles long common prefixes. The
sorting algorithm, allocation strategy and output buffer are unchanged.
