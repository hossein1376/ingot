# ipack

An independent-block compressor and decompressor in Ingot. The IPK1
format uses literals and backward references within each block. The
decoder needs no dictionary from an earlier block.

## Command line

```sh
target/release/ingot build examples/ipack -o target/ipack
target/ipack compress --mode pipeline --workers 4 --stats README.md > target/readme.ipk
target/ipack decompress target/readme.ipk > target/readme.out
cmp README.md target/readme.out
printf 'abcabcabcabc' | target/ipack compress - | target/ipack decompress -
```

```text
ipack compress|decompress [--mode scalar|pipeline] [--workers N] [--jobs N] [--stats] [--] FILE
```

The [CLI](../../examples/ipack/main.ingot) writes binary data to
stdout. Put options before the file, each at most once. Use `--`
before a path beginning with a dash. Scalar mode is the default and
accepts `-` for stdin. Pipeline mode requires a stable regular file
and accepts these additional options.

| Option | Behavior |
| --- | --- |
| `--workers N` | Use 1 for cooperative computation or 2–16 to request that many [CPU helpers](../../docs/std/sched.md#spawn-workers). The default follows `INGOT_TASK_WORKERS`, normally 1. |
| `--jobs N` | Limit the window to N records, from 1 to 64. The default is 16. The I/O and CPU services each have 16 slots shared by all tasks. |
| `--stats` | Write `blocks`, `peak_live` and `peak_reorder` to stderr after successful processing and input close. |

Use a separate destination. Both paths check for an alias between the
open source and stdout. Shell redirection can truncate a file before
the program starts. Check the exit status before keeping any output.

| Exit | Meaning |
| ---: | --- |
| 0 | Success |
| 2 | Invalid IPK1 stream |
| 3 | Allocation failure |
| 4 | Invalid command or options |
| 5 | Output alias, stdout error or failed statistics write |
| 6 | Input open, read or close error, or cancellation |

## IPK1 format

All multibyte integers are unsigned little-endian. A stream starts
with the four ASCII bytes `IPK1`, followed by zero or more records.
Each record contains a 32-bit raw length, a 32-bit stored length, and
exactly that many stored bytes. The end marker is two zero lengths.
EOF must immediately follow it. An empty stream takes 12 bytes.

A data record requires `1 <= stored <= raw <= 262144`. Equal lengths
mean the payload is verbatim. Shorter payloads are sequences of tokens.

| Tag byte | Following data | Decoded bytes |
| --- | --- | --- |
| 0–127 | `tag + 1` literal bytes | Copy the literal bytes unchanged. |
| 128–255 | A 16-bit distance | Copy `tag - 128 + 4` bytes from that far back. |

The distance must be positive and at most the number of bytes already
decoded in the current block. Copy forward one byte at a time so a match
can repeat its own prefix. For example, `00 61 ff 01 00` produces 132
copies of `a`. The token sequence must consume the entire stored payload
and produce exactly the raw length. The format has no checksum, so
structurally valid changes to payload bytes can go undetected.

## Library

[`encode(src, dst, table)`](main.ingot) accepts one nonempty block and
returns the number of stored bytes. Supply at least `src.len` bytes of
output and 65,536 `u32` scratch entries. The encoder clears the table
per block, looks up the most recent candidate for each four-byte prefix
and checks the bytes before extending the match. It stores the original
bytes whenever token encoding would be as large or larger.

`decode(src, dst)` takes the stored bytes and an output slice of exactly
the advertised raw length. On failure the output may hold a partial
prefix. Both block APIs use caller-supplied storage.

`compress` and `decompress` accept a borrowed reader, a borrowed writer
and two 256 KiB byte buffers. Compression also needs the table, giving
768 KiB of scratch space for compression and 512 KiB for decompression.
The compressor fills each block before encoding, except the last one.
The decoder checks each block before writing it. Earlier output can
remain if a later record fails. Neither call closes the streams.

## Ordered pipeline

[`ipack.pipeline.run`](pipeline.ingot) borrows a positional input and
a writer. It rejects a shared file identity before writing and uses the
size observed at entry. Keep that input stable until return. Short reads
are retried and an unexpected EOF is a read error. The decoder checks
record lengths sequentially so workers only read bounded payloads.

Choose `jobs` from 1 to 64. Each admitted block holds a credit until
its output has been written in order. The window reuses heap buffers
at `sequence % jobs` and allocates them on first use. Payload storage
is at most 768 KiB per credit for compression or 512 KiB per credit
for decompression, independent of input length. The runtime also needs
task storage, channel slots and stacks.

Each worker reads at its own offset, joins the computation borrowing its
slices and sends the owned buffers back once. Even if the writer fails,
the completion queue can hold one result per credit. Scope exit cancels
and drains outstanding work before the queue and window release their
buffers. Output can contain a prefix on error. Invalid records never
contribute output. A writer error can leave part of a valid record.

On success, `blocks` counts emitted records, `peak_live` counts the
largest admitted window, and `peak_reorder` counts the largest number
of received results waiting for an earlier block. The latter stays
below `jobs` even if the very first read stalls.

## Scalar baseline

The [CLI](../../examples/ipack/main.ingot)
and [independent decoder](../../scripts/bench_ipack.py) check the
stream format. The [native vectors](../../crates/driver/tests/test_cmd/ipack.rs)
exercise overlapping matches, the maximum distance, truncated input,
invalid lengths and references across block boundaries.

On an Apple M4 Pro the initial scalar build produced these medians for
8 MiB inputs over three rounds after one warm-up. Times include process
startup, cached input and writing to a temporary file. Rates count raw
bytes in both directions. Stored size includes the header, block lengths
and end marker.

| Input | Stored | Compress MiB/s | Decompress MiB/s |
| --- | ---: | ---: | ---: |
| Repeated text | 2.319% | 779.36 | 1298.96 |
| JSON Lines | 26.535% | 729.18 | 1129.98 |
| Binary records | 63.409% | 589.96 | 946.47 |
| Pseudorandom | 100.003% | 165.58 | 2283.81 |
| Mixed blocks | 65.247% | 260.01 | 1464.59 |

## Benchmark

The [benchmark](../../scripts/bench_ipack.py) builds the optimized CLI
and checks that both transforms qualify for worker execution. It uses
deterministic inputs. Mixed files alternate pseudorandom blocks with
text, JSON Lines or binary records. Each encoder must reproduce the
same scalar bytes. Every decoder reads that same independently verified
stream and must reproduce the original input. Verification is untimed.

On a 12-core Apple M4 Pro each 32 MiB file had 128 blocks. The tables
show median wall time in milliseconds over five rounds after a warm-up,
rotating run order. Times include startup, cached file reads, stdout to
a temporary file and process exit. The pipeline also emits statistics
to a separate file. It used 16 jobs and four positional I/O helpers.
The column marked 1 runs computation cooperatively. Columns 2–12 request
that many CPU helpers in addition to the dispatcher.

### Compression

| Input | Stored | Scalar | 1 | 2 | 4 | 8 | 12 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Text | 2.319% | 27.91 | 31.04 | 18.42 | 13.75 | 13.30 | 13.10 |
| JSON Lines | 26.535% | 38.60 | 44.90 | 24.21 | 15.81 | 15.59 | 15.42 |
| Binary | 63.409% | 51.04 | 56.55 | 29.51 | 18.57 | 17.36 | 17.06 |
| Pseudorandom | 100.003% | 207.80 | 211.91 | 107.75 | 58.59 | 36.11 | 33.96 |
| Mixed | 65.346% | 124.26 | 128.47 | 65.69 | 37.32 | 24.84 | 24.50 |

### Decompression

| Input | Scalar | 1 | 2 | 4 | 8 | 12 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Text | 27.42 | 31.54 | 17.36 | 18.83 | 16.49 | 17.17 |
| JSON Lines | 28.59 | 33.43 | 17.89 | 15.87 | 15.53 | 15.74 |
| Binary | 32.98 | 37.88 | 19.31 | 15.37 | 15.74 | 15.59 |
| Pseudorandom | 8.17 | 13.38 | 14.21 | 14.06 | 14.02 | 14.26 |
| Mixed | 18.68 | 23.73 | 14.71 | 14.78 | 14.95 | 14.87 |

The encoder scans random data for matches even when the whole block
ends up stored verbatim. The decoder can just copy it. Scalar decoding
was fastest for these records. More than four helpers gave little
benefit on the other decoding workloads. On a separate 1 MiB mixed
input, 12 helpers saved 0.98 ms encoding and cost 1.24 ms decoding.
The default stays scalar. For large mixed inputs, try four helpers
first and increase the count for compression.

### CPU and memory

For 32 MiB mixed compression, `wait4` measured the following per-process
costs. CPU includes user and system time on all threads. Cores is the
median CPU-to-wall ratio per run. RSS and held records are maxima.

| Mode | Wall ms | CPU ms | Cores | MiB/s | Peak RSS MiB | Held records |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Scalar | 124.26 | 122.27 | 0.98 | 257.52 | 2.19 | — |
| Pipeline 1 | 128.47 | 128.08 | 1.00 | 249.08 | 14.20 | 3 |
| Pipeline 2 | 65.69 | 128.12 | 1.95 | 487.16 | 14.20 | 2 |
| Pipeline 4 | 37.32 | 129.66 | 3.48 | 857.40 | 14.25 | 4 |
| Pipeline 8 | 24.84 | 136.29 | 5.43 | 1288.18 | 14.33 | 12 |
| Pipeline 12 | 24.50 | 142.05 | 5.77 | 1306.38 | 14.41 | 11 |

With 12 helpers, reducing the window from 16 to four jobs cut peak
RSS to 4.98 MiB and raised the median to 59.77 ms. Keeping 16 jobs
and increasing the input to 128 MiB produced the same 14.41 MiB peak
RSS. Up to 13 completed records waited behind an earlier one. Over
three rounds, compression took 80.94 ms versus 485.31 ms scalar.
Decompression took 38.88 ms versus 64.00 ms scalar.

```sh
cargo test --release --locked -p ingot-driver --test test_cmd -- ipack
scripts/bench_ipack.py
scripts/bench_ipack.py --case mixed --mib 1 --workers 4 12
scripts/bench_ipack.py --case mixed --jobs 4 --workers 4 12
scripts/bench_ipack.py --case mixed --mib 128 --rounds 3 --workers 4 12
```

## Cost of a cancellation poll

[The regression benchmark](../../scripts/bench_spawn_poll.py) copies
the package and CLI to temporary directories. It compares the original
encoder with versions that check `task.canceled()` or call `task.yield()`
once per block. It verifies the entire encoded stream against an
independent decoder and requires byte-identical outputs.

Elapsed milliseconds on Apple M4 Pro, 32 MiB mixed data, 16 jobs,
median of five runs after warm-up with rotating order.

| Runtime | Workers | Original | Poll | Yield |
| --- | ---: | ---: | ---: | ---: |
| Before worker polling (`df0b62d`) | 8 | 25.75 | 126.14 | 126.35 |
| With worker polling | 1 | 123.90 | 123.56 | 123.50 |
| With worker polling | 8 | 23.77 | 23.41 | 123.92 |

At eight workers a poll used to keep the encoder cooperative and
cost about 80% of throughput. It now retains baseline throughput
within timing noise. A yield still needs the dispatcher. This
measures **one poll per 256 KiB** with no cancellation requests.

```sh
python3 -B scripts/bench_spawn_poll.py
```
