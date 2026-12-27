# Byte histograms in Ingot

[`bytehist`](main.ingot) counts every byte in a slice, including NUL
and invalid UTF-8. The result owns 256 `u64` counters. `bins[0]` counts
`0x00` and `bins[255]` counts `0xff`. All three counting paths work
without a heap allocator.

## Command-line use

Build the [streaming CLI](../../examples/bytehist/main.ingot) from the
repository root.

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/bytehist -o target/bytehist
target/bytehist < input.bin > counts.tsv
target/bytehist --chunked - < input.bin > chunked.tsv
cmp counts.tsv chunked.tsv
```

`bytehist [--scalar|--partitioned|--chunked] [-]` reads stdin with or
without the optional dash. After successful EOF it prints 256 rows in
ascending byte order. Each row contains the decimal byte value, one tab,
the decimal count and LF. There is no header. An empty input produces
256 zero counts.

The CLI fills a 64 KiB buffer across short reads. At EOF it counts only
the bytes present in the final block. It adds each block to the running
histogram with [checked merging](#combining-inputs). Storage stays
bounded regardless of the length of the stream.

| Mode | How each block is counted |
|---|---|
| `--scalar` (default) | One pass with `count` |
| `--partitioned` | `count_partitioned` with [eight reusable histograms](#choosing-the-scratch-size) |
| `--chunked` | `count_chunked` with [8 KiB chunks](#choosing-the-chunk-width) |

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 2 | A byte count would exceed `u64::MAX` |
| 3 | Missing partition scratch, unreachable with the CLI's eight slots |
| 4 | Invalid arguments, detected before reading stdin |
| 5 | Writing stdout failed |
| 6 | Reading stdin failed |

Diagnostics go to stderr. Only a write failure can leave partial output.
A failed diagnostic write preserves the original exit status.

## Using the library

For a package under `examples/`, add this dependency to `ingot.toml`.

```toml
[deps]
bytehist = { path = "../../packages/bytehist" }
```

```ingot
import bytehist.CountErr;
import bytehist.Histogram;
import bytehist.count;
import bytehist.count_chunked;
import bytehist.count_partitioned;
import std.Env;

pub fn main(env: &Env) -> void ! CountErr {
    var total = count("\0a");
    var scratch: [3]Histogram = @zero;
    let more = try count_partitioned("a\xff\0aa", &mut scratch[..]);
    try total.merge(&more);
    @assert(total.bins[0] == 2);
    @assert(total.bins[97] == 4);
    @assert(total.bins[255] == 1);
    let chunked = count_chunked("\0aa\xff\0aa", 3);
    for i in 0..256 {
        @assert(chunked.bins[i] == total.bins[i]);
    }
}
```

## Choosing the scratch size

`count(data)` makes one scalar pass. `count_partitioned(data, scratch)`
uses one 2 KiB histogram per active partition. The three slots above
take 6 KiB. Each extra active partition adds another 256 bins to
initialize and merge.

Empty input returns zero counts and leaves scratch untouched. Nonempty
input with no slots returns `CountErr.no_scratch`. Otherwise the first
`min(data.len, scratch.len)` slots are overwritten and the rest stay
unchanged. The returned value survives reuse of the scratch.

Partitions cover consecutive bytes. For example, eight bytes and three
slots give `0..3`, `3..6` and `6..8`. The first slots take one extra byte
each until the remainder is exhausted. Each [`par for`](../../docs/03-concurrency.md#19-par-for)
iteration reads the shared input and writes only its own slot. The
caller merges in slot order after the loop. The current runtime runs
the partitions on one thread.

## Choosing the chunk width

`count_chunked(data, width)` uses [`data.chunks(width)`](../../std/par.ingot)
to divide the input into read-only slices. For example, a width of
three splits seven bytes into groups of three, three and one. A width
larger than the input yields a single chunk for nonempty input. Width
must be positive, even for empty input. Invalid widths trap T08.

[`map_reduce`](../../docs/03-concurrency.md#191-deterministic-reductions)
counts each chunk into a private 2 KiB histogram. It splits the chunk
sequence in half recursively and adds the two results at each split.
Empty input returns all zeros. For `n` nonempty chunks there are `n - 1`
merges of 256 bins, so smaller widths cost more work.

The 2 KiB histogram exceeds the [worker limit](../../docs/impl/pipeline.md#worker-eligibility-for-map_reduce)
for small accumulators. This reduction runs inline. It needs no shared lock or
caller scratch. The stack holds partial results along one path through
the tree, with depth logarithmic in the chunk count.

## Combining inputs

A single slice has at most `i64::MAX` bytes. Each bin in `count` starts at
zero and increases at most once per byte, so its `+%` cannot wrap.
See the [performance baseline](../../benchmarks/README.md) for both input
distributions. To combine multiple results, use
`try total.merge(&more)`. It checks all additions before changing any
counter. If any sum exceeds `u64::MAX`, it returns `CountErr.overflow`
and leaves both histograms unchanged.

The [external client](../../conformance/programs/bytehist_client/main.ingot)
checks all three paths against a distinct expected count for every byte.
Run it and the [package tests](tests.ingot) from
the repository root.

```sh
target/release/ingot test packages/bytehist
target/release/ingot test --opt packages/bytehist
target/release/ingot test examples/bytehist
target/release/ingot test --opt examples/bytehist
target/release/ingot conformance conformance/programs/bytehist_client
```

## Benchmark

Run the [benchmark](../../scripts/bench_bytehist.py) with Python 3.9 or
later. It builds one optimized executable and selects the counting
strategy by flag.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_bytehist.py --rounds 6
```

Each input repeats a 1 MiB block and appends its first 8,193 bytes to
exercise a short final chunk. The broad block uses uniformly distributed
pseudorandom bytes with seed 42. The skewed block keeps one byte per
128 from the broad block and sets the rest to zero. Pass `--mib N` one
or more times to choose the sizes before the tail.

The script warms up each mode once per input, then rotates through all
six execution orders. Wall time covers process startup through exit,
including cached file I/O, counting, merging and formatting. Compilation,
input generation, file setup and comparisons are outside the timer. Every
output, including warm-ups, matched Python's `collections.Counter`.

These are median wall times in milliseconds from two runs on an Apple
M4 Pro with macOS 27.3 and LLVM 22.1.8. Each cell covers six timed
invocations.

| Input before tail | Run | Scalar | Partitioned | Chunked |
|---|---:|---:|---:|---:|
| 1 MiB broad | 1 | 3.63 | 3.75 | 3.75 |
| 1 MiB broad | 2 | 3.93 | 4.07 | 4.20 |
| 1 MiB skewed | 1 | 4.87 | 4.83 | 4.90 |
| 1 MiB skewed | 2 | 4.76 | 5.04 | 4.84 |
| 128 MiB broad | 1 | 45.77 | 50.31 | 54.04 |
| 128 MiB broad | 2 | 46.01 | 50.15 | 53.76 |
| 128 MiB skewed | 1 | 225.60 | 229.66 | 231.54 |
| 128 MiB skewed | 2 | 224.44 | 228.87 | 231.25 |

Scalar had the lowest median on both large inputs in both runs. Timings
overlapped on the small inputs. These measurements used one thread, so
partitioning and tree reduction added work without running any counts
concurrently. The input distribution mattered more than the strategy.
The scalar CLI took about five times as long on the large skewed input
as on the large broad input.
