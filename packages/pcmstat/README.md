# Streaming SIMD PCM analysis in Ingot

[`pcmstat.analyze`](main.ingot) reads raw mono audio through EOF. Each sample
is a signed 16-bit little-endian integer. Supply the sample bytes directly.
The reader treats every pair of bytes as audio, including any file header.

## Command-line use

Build the [standalone client](../../examples/pcmstat/main.ingot) from the
repository root. Both `pcmstat` and `pcmstat -` read standard input.

```sh
target/release/ingot build examples/pcmstat -o target/pcmstat
printf '\000\100\000\300' | target/pcmstat
# samples=2 peak=0.5 rms=0.5 rail_hits=0
target/pcmstat - < audio.pcm
```

Use headerless mono PCM. After reading the entire input successfully,
the CLI writes one LF-terminated line in the order shown. Peak and RMS
use [round-tripping decimal text](../../docs/std/text.md#decimal-numbers).
Empty input produces `samples=0 peak=0.0 rms=0.0 rail_hits=0`.

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 2 | A trailing byte at EOF leaves an incomplete sample |
| 3 | The sample count would exceed the `u64` maximum |
| 4 | Invalid arguments, detected before reading stdin |
| 5 | Writing to stdout failed |
| 6 | Reading stdin failed |

Argument and analysis errors leave stdout empty. A failed write can
leave a partial line. Diagnostics go to stderr when available. A failed
diagnostic write preserves the original status.

## Using the library

For a package under `examples/`, add the dependency to its `ingot.toml`.

```toml
[deps]
pcmstat = { path = "../../packages/pcmstat" }
```

```ingot
import pcmstat.AnalyzeErr;
import pcmstat.analyze;
import std.Env;
import std.io.WriteErr;

enum Err {
    input: from AnalyzeErr,
    write: from WriteErr,
}

pub fn main(env: &Env) -> void ! Err {
    let s = try analyze(env.stdin);
    try @format(
        env.stdout,
        "{} {} {} {}\n",
        s.samples,
        s.peak,
        s.rms,
        s.rail_hits,
    );
}
```

The returned `Stats` value is a copy with four public fields.

| Field | Type | Meaning |
|---|---|---|
| `samples` | `u64` | Number of complete samples |
| `peak` | `f64` | Largest absolute sample divided by 32768 |
| `rms` | `f64` | Square root of the mean squared sample, divided by 32768 |
| `rail_hits` | `u64` | Number of samples equal to −32768 or +32767 |

Empty input returns four zeros. For example, the bytes `00 40 00 c0`
encode +16384 and −16384. Both peak and RMS are 0.5, with no rail hits.
A single +32767 counts as a rail hit even though its peak is just below 1.

## Streaming and precision

The analyzer reuses an 8 KiB buffer without allocating. If a read ends
halfway through a sample, its low byte stays in the buffer for the next
read. A trailing byte at EOF returns `AnalyzeErr.truncated`. A read error
returns `AnalyzeErr.read(e)` even with a byte pending. If the count would
exceed the `u64` maximum, analysis fails with `AnalyzeErr.overflow`.
Failures leave the input consumed up to the last read and return no stats.

The analyzer loads 16 bytes at a time. On Ingot's little-endian targets,
`@bits(i16x8, raw)` gives eight signed samples. The last partial block
uses `@load_tail` on the complete byte pairs. Zero-filled lanes contribute
no energy or rail hits. The sample count comes from the byte length.

Widening to `i32x8` before squaring keeps even (−32768)² exact. The largest
square determines the peak. Each buffer contains at most 4096 samples,
so the sum of squares is at most 2⁴². Neither the `i64x8` accumulators
nor their reduction can wrap.

The sum for a whole stream fits in 94 bits. The analyzer adds each buffer's
subtotal exactly in two `u64` words so read boundaries cannot affect the
result. At EOF it converts the sum and sample count separately to `f64`,
rounding to nearest with ties to even, then divides, takes the square
root and scales by 1/32768.

## Benchmark

The [benchmark script](../../scripts/bench_pcmstat.py) needs Python 3.9+
and the scalar revision `2d97b4c` in the local Git history. It builds
both versions in temporary directories with the same optimized compiler
and CLI. Only the analyzer package changes. The script reads the scalar
source with `git show`, leaving the working tree in place.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_pcmstat.py --mib 128 --pairs 8
```

Each input contains 128 MiB plus five samples for a partial final vector.
The mixed input repeats a seeded 1 MiB block containing both rails.
The other input is silence. Both processes read the same regular file
via stdin. After one warm-up per version, the script alternates which
version runs first in each pair. Every run must succeed with empty
stderr and byte-identical stdout for the same input.

Two runs on an Apple M4 Pro with macOS 27.2.1, LLVM 22.1.8 and Ingot
`30be451` gave these results. Times are medians of eight invocations
per version. For each pair, the script divides the scalar time by
the SIMD time. The table reports the median of those ratios.

| Input | Run | Scalar | SIMD | Paired speedup |
|---|---:|---:|---:|---:|
| Mixed | 1 | 62.25 ms | 25.00 ms | 2.46× |
| Mixed | 2 | 64.68 ms | 24.38 ms | 2.65× |
| Silence | 1 | 64.00 ms | 24.31 ms | 2.55× |
| Silence | 2 | 64.16 ms | 24.08 ms | 2.61× |

Wall time includes process startup, cached file reads, analysis, formatting
and output. Compilation and input generation happen outside the timer.
Short inputs give the analyzer less time to offset the fixed costs.
With `--mib 1 --pairs 16` on the same machine the median paired speedup
was 1.17× for mixed PCM and 1.15× for silence. Slower input sources
can also limit the speedup.

## Focused checks

The [package tests](tests.ingot) compare every final vector length and
short read width against a scalar reference, including the exact peak
and RMS bits. They also exercise split samples and failures.
A [separate client](../../crates/driver/tests/data/pcmstat_stream/main.ingot)
reports the floating-point bits for comparison with a
[Rust reference](../../crates/driver/tests/cli.rs) using a `u128` sum.

```sh
target/release/ingot check --all-targets packages/pcmstat
target/release/ingot test packages/pcmstat
target/release/ingot test --opt packages/pcmstat
target/release/ingot check --all-targets examples/pcmstat
target/release/ingot test examples/pcmstat
target/release/ingot test --opt examples/pcmstat
cargo test --release --locked -p ingot-driver --test cli --test test_cmd pcmstat
```
