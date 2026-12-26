# iwc

Count lines, words and bytes in an arbitrary byte stream. A line counts
one LF. A word is a maximal run of bytes other than ASCII space or
0x09 through 0x0d. NUL and invalid UTF-8 are ordinary word bytes.
There is no locale lookup, decoding or extra LF at EOF.

## Command-line use

Build the [Ingot CLI](../../examples/iwc/main.ingot) from the repository root.

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/iwc -o target/iwc
printf 'one two\nthree' | target/iwc
# 1 3 13
target/iwc --workers 4 --timing input.txt
target/iwc --words --bytes -- --file-starting-with-a-dash
```

Read one file, or stdin when the path is absent or `-`. The default
output is `lines words bytes` with one space between fields and a
final LF. Select a subset with `--lines`, `--words` and `--bytes`.
The order stays the same. Use `--` to end option processing.

| Option | Meaning |
| --- | --- |
| `--mode chunked` | Default. Reduce shared chunks using `std.par.map_reduce`. |
| `--mode partitioned` | Fill explicit partial summaries with `par for`, then merge in order. |
| `--mode scalar` | Scan each window on the caller. |
| `--chunk BYTES` | Positive decimal `i64`. The default is 65536. |
| `--workers N` | Set the worker count from 1 through 64, including the caller. |
| `--timing` | Print `count_ns=N` to stderr on success. |

The mode names also work as `--scalar`, `--partitioned` and `--chunked`.
For repeated settings the last value wins. Scalar validates the chunk
and worker options but uses neither. Without `--workers` the parallel
paths follow the [shared worker setting](../../docs/std/sched.md#kernel-worker-count).

The CLI fills a 4 MiB window across short reads, processes only valid
bytes, then reuses the storage. Explicit partitions use batches of at
most 1024 slots. The default reduction uses [at most 64 partials](../../docs/std/rt.md#deterministic-reduction-batches)
per window. The running summary joins the last word of one window
with the first word of the next when needed.

| Status | Meaning |
| ---: | --- |
| 0 | Success |
| 2 | Count overflow |
| 3 | Allocation failed |
| 4 | Invalid arguments |
| 5 | Writing stdout failed |
| 6 | Opening, reading or closing the input failed |

A named input must close successfully before any counts are printed.
Diagnostics go to stderr.

## Library

All three paths in [main.ingot](main.ingot) return the same `Summary`.

- `scan(data)` makes one scalar pass.
- `partitioned(data, width, scratch)` fills one slot per nonempty chunk
  with `par for`, then merges the slots in input order. It needs
  `ceil(data.len / width)` caller-provided slots.
- `chunked(data, width)` passes `data.chunks(width)`, the empty summary,
  `scan` and a binary combiner to `std.par.map_reduce`.

Both partitioning APIs reject nonpositive widths. A short scratch slice
fails before any slot is written. Neither operation retains input data.

Start with `var total: Summary = @zero;` and append consecutive block
summaries with `try total.merge(next);`. Empty blocks are neutral.
When both sides are nonempty, add the counts and subtract one word
exactly when the left block ends and the right block begins in a
word. Keep the leftmost and rightmost edge bits. The result summarizes
the concatenated bytes, so regrouping adjacent pieces is valid even
when a single word spans every piece. Order matters.

Each count within a slice fits its length. Streaming sums use `u64`
and fail with `.overflow` before changing the total. Merge expects
summaries of actual byte sequences.

Run `ingot test packages/iwc` and `ingot test --opt packages/iwc`.

## Benchmark

```sh
scripts/bench_iwc.py --quick
scripts/bench_iwc.py --rounds 5
```

The [script](../../scripts/bench_iwc.py) builds one optimized CLI and
starts a fresh process for each run. It checks every output against
counts derived from Python's ASCII byte splitting and LF count on
the repeating input pattern. The inputs cover mixed text, one long
word, mostly whitespace and every byte value. Each file is 13 bytes
short of the listed size to exercise partial chunks.

These are local medians of five runs after one warm-up per configuration
on arm64 macOS with 12 logical CPUs. The files were warm in the OS
cache. Each process starts with a cold worker pool. The script rotates
execution order and counts the calling thread as one worker.

### Counting time in milliseconds

The `--timing` clock surrounds counting and ordered merging for each
window. It includes worker startup and synchronization, excluding input
reads, the window allocation and printing. Part uses `par for` and
Chunk uses `map_reduce`. Speedups compare Chunk to scalar using the
unrounded medians.

| Input | MiB | KiB/chunk | Scalar | Part 4 | Chunk 4 | Part 12 | Chunk 12 | 4 vs scalar | 12 vs scalar |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| text | 1 | 64 | 0.35 | 0.12 | 0.11 | 0.19 | 0.17 | 3.11x | 2.09x |
| text | 16 | 64 | 5.64 | 1.41 | 1.37 | 0.89 | 0.88 | 4.11x | 6.44x |
| word | 16 | 64 | 5.48 | 1.41 | 1.44 | 1.16 | 0.85 | 3.81x | 6.45x |
| space | 16 | 64 | 5.44 | 1.44 | 1.46 | 0.86 | 1.16 | 3.72x | 4.68x |
| binary | 128 | 64 | 42.16 | 11.38 | 11.14 | 6.35 | 6.37 | 3.78x | 6.62x |
| text | 256 | 64 | 86.62 | 22.25 | 22.41 | 12.31 | 12.29 | 3.86x | 7.05x |
| text | 16 | 4 | 5.52 | 1.48 | 1.45 | 1.13 | 1.00 | 3.82x | 5.52x |
| text | 16 | 256 | 5.42 | 1.44 | 1.46 | 0.94 | 0.91 | 3.72x | 5.99x |

With 64 KiB chunks, each full window has 64 jobs. A 1 MiB input has
only 16. For that input, counting took 0.11 ms with four workers and
0.17 ms with twelve. A single large word crosses every window and
chunk boundary and still contributes exactly one word.

### Scaling on 256 MiB of text with 64 KiB chunks

Throughput uses counting time. Wall time includes launch through exit.
Darwin `wait4` reports CPU time across threads and peak resident memory.

| Mode/workers | Count ms | GiB/s | Count speedup | Wall ms | Wall speedup | CPU ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| scalar | 86.62 | 2.89 | 1.00x | 101.85 | 1.00x | 101.19 | 5.42 |
| partitioned/1 | 79.86 | 3.13 | 1.08x | 94.74 | 1.08x | 94.02 | 5.45 |
| chunked/1 | 80.56 | 3.10 | 1.08x | 95.25 | 1.07x | 94.53 | 5.42 |
| partitioned/2 | 40.72 | 6.14 | 2.13x | 55.72 | 1.83x | 94.91 | 5.47 |
| chunked/2 | 40.82 | 6.12 | 2.12x | 55.90 | 1.82x | 94.80 | 5.44 |
| partitioned/4 | 22.25 | 11.23 | 3.89x | 37.59 | 2.71x | 101.25 | 5.53 |
| chunked/4 | 22.41 | 11.15 | 3.86x | 38.35 | 2.66x | 102.09 | 5.48 |
| partitioned/8 | 12.86 | 19.44 | 6.74x | 29.93 | 3.40x | 107.89 | 5.61 |
| chunked/8 | 13.06 | 19.14 | 6.63x | 30.02 | 3.39x | 109.16 | 5.59 |
| partitioned/12 | 12.31 | 20.31 | 7.04x | 29.42 | 3.46x | 131.34 | 5.73 |
| chunked/12 | 12.29 | 20.34 | 7.05x | 29.25 | 3.48x | 128.08 | 5.67 |

The two parallel modes finished within 1% of each other on counting
time at four and twelve workers on this input. Going from eight to
twelve workers reduced the default mode's wall time by 0.77 ms while
using 18.92 ms more CPU time. The largest gain came from distributing
the scan. Input and process overhead limit end-to-end scaling.
