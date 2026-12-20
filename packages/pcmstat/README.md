# Streaming SIMD PCM analysis in Ingot

[`pcmstat.analyze`](main.ingot) reads raw mono audio through EOF. Each sample
is a signed 16-bit little-endian integer. Supply the sample bytes directly.
The reader treats every pair of bytes as audio, including any file header.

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
cargo test --release --locked -p ingot-driver --test cli --test test_cmd pcmstat
```
