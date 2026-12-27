# ipalette

[`ipalette`](main.ingot) maps each RGB pixel to the closest color in a
fixed 16-color palette or one supplied by the caller. It processes a
single binary PPM image in bounded batches. The output dimensions match
the input.

## Command line

Build the [CLI](../../examples/ipalette/main.ingot) from the repository root.

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/ipalette -o target/ipalette
target/ipalette < photo.ppm > basic.ppm
target/ipalette --mode parallel --workers 4 --timing < photo.ppm > parallel.ppm
target/ipalette --palette 000000,ffffff < photo.ppm > monochrome.ppm
```

```text
ipalette [--mode scalar|parallel] [--workers N] [--chunk PIXELS] [--palette RRGGBB,...] [--timing] [-]
```

The command reads stdin with or without the dash and writes the image
to stdout. Use separate input and output files. Options may appear once.

| Option | Behavior |
|---|---|
| `--mode` | `scalar` by default. `parallel` distributes pixel chunks among native workers. |
| `--workers` | Parallel only. Use 1–64 workers including the caller. Defaults to the [runtime setting](../../docs/std/sched.md#kernel-worker-count). |
| `--chunk` | Parallel only. Positive pixel count, default 1,024. |
| `--palette` | Supply 1–256 colors using six hexadecimal digits per entry, separated by commas. Order breaks ties. Omit for the 16 basic colors below. |
| `--timing` | Print `quantize_ns=N` and LF to stderr on success. This sums the pixel processing intervals across all batches, including worker startup and joins. |

Exit status is 0 on success, 1 for malformed image data, 2 for invalid
dimensions or an unsupported maximum, 3 for allocation failure, 4 for
invalid arguments, 5 for output failure and 6 for input failure.
Argument errors are detected before reading stdin.

## Library

From a package under `examples/`, add this dependency to `ingot.toml`.

```toml
[deps]
ipalette = { path = "../../packages/ipalette" }
```

```ingot
import ipalette.convert;
import ipalette.PaletteErr;
import std.Env;

pub fn main(env: &Env) -> void ! PaletteErr {
    try convert(env.stdin, env.stdout, env.heap);
}
```

`convert` borrows a reader and writer and uses the supplied allocator.
It releases its buffers on success and on every error path. The caller
owns the streams and is responsible for flushing and closing them.

For optional timing, `convert_stream(reader, writer, alloc, palette, mode, clock)`
accepts an optional palette and an optional borrowed clock. It returns the
number of nanoseconds spent quantizing, or zero when no clock is supplied.

Use `quantize(pixels)` to transform a mutable slice of `Rgb` in place.
For a single pixel, `nearest(pixel, palette)` accepts a nonempty slice
of colors. Each channel is a byte. The squared distance
`dr*dr + dg*dg + db*db` fits in an `i32` even at the maximum of 195,075.
A tie selects the first matching entry. For example, `400000` is equally
far from black and maroon and maps to black in the default palette.

The default entries in order, as hexadecimal RGB triples, are

```text
000000 800000 008000 808000 000080 800080 008080 c0c0c0
808080 ff0000 00ff00 ffff00 0000ff ff00ff 00ffff ffffff
```

## Parallel conversion

Use `ipalette.Mode.parallel(1024)` to request chunks of 1,024 **pixels**.
The caller can set [the worker count](../../docs/std/sched.md#kernel-worker-count)
before the first nonempty dispatch. It includes the calling thread.
For example, to select four workers for a stream, use these imports and
entry point in place of the scalar example.

```ingot
import ipalette.convert_mode;
import ipalette.PaletteErr;
import std.Env;
import std.par.set_kernel_workers;

pub fn main(env: &Env) -> void ! PaletteErr {
    @assert(set_kernel_workers(4));
    try convert_mode(env.stdin, env.stdout, env.heap, .parallel(1024));
}
```

`quantize_mode(pixels, mode)` works on an existing mutable slice.
Both functions also accept `.scalar` and reject nonpositive chunk sizes
with `.chunk` before modifying pixels or touching either stream.
Each `for_each` call joins all workers before the converter serializes
the batch. Only the caller reads and writes the streams. A short final
chunk or a chunk larger than the batch needs no padding.

Check the [worker route](../../docs/impl/tools.md#split-loop-cost-details)
with `ingot cost --fast --fn ipalette.quantize_mode packages/ipalette`.
The named callback should report `route=pool-eligible reason=compute`.

## User palettes

`quantize_palette(pixels, colors, mode)` borrows a slice of 1 to 256
`Rgb` values. `convert_palette(reader, writer, alloc, colors, mode)`
does the same for a stream. Both return `.palette` for an empty or
overlong palette before touching the image. For example, to convert
to black and white, use

```ingot
import ipalette.PaletteErr;
import ipalette.Rgb;
import ipalette.convert_palette;
import std.Env;

pub fn main(env: &Env) -> void ! PaletteErr {
    let colors = [2]Rgb.{
        Rgb.{ r: 0, g: 0, b: 0 },
        Rgb.{ r: 255, g: 255, b: 255 },
    };
    try convert_palette(env.stdin, env.stdout, env.heap, &colors[..], .parallel(1024));
}
```

The closure in `quantize_palette` captures a shared slice. The generic
`apply` function forwards it to `for_each`. Workers can read the same
palette entry while writing [disjoint pixel ranges](../../proofs/core/kernel-pool.md#shared-reads-beside-mutable-chunks).
`ingot cost --fast --json --fn ipalette.apply packages/ipalette`
shows the selected route and the concrete caller symbol.

## Stream contract

The input starts with `P6`, positive decimal width and height, and
`255`. The raster length `3 * width * height` must fit in a signed
64-bit integer. ASCII whitespace and `#` comments separate header
fields. The first whitespace byte after the maximum value ends the
header. A comment in that position ends at its first CR or LF.
Every subsequent byte, including a space, LF or `#`, is raster data.
The output starts with `P6\nWIDTH HEIGHT\n255\n`, then RGB triples in
row order, with no trailing bytes.

The converter holds at most 65,536 pixels per batch, independent of
image width or height. It rejects malformed headers, unsupported
dimensions or maximum values, short rasters and trailing input.
A late error can leave a prefix on the output stream. Discard that
output if conversion fails.

Run the package tests with `target/release/ingot test packages/ipalette`
and `target/release/ingot test --opt packages/ipalette`.

## Benchmark

```sh
python3 scripts/bench_ipalette.py --rounds 5
python3 scripts/bench_ipalette.py --size 1920x1080 --chunk 4096 --workers 1 2 4
```

The [benchmark](../../scripts/bench_ipalette.py) builds one optimized CLI
and checks that `ingot cost` reports both callbacks as eligible for the
worker pool. It exercises the named callback with the default colors and the closure
with the same colors passed explicitly. It checks the header and sampled
pixels against a separate calculation, then compares every output byte
against the scalar result. One warm-up per case precedes the timed
rounds, which alternate order.

The command time covers process launch through exit using cached files.
The pixel time comes from `--timing` and excludes allocation, parsing,
packing RGB triples and stream I/O. Throughput uses command time.

### Results

Median command time in milliseconds on an Apple M4 Pro running macOS,
with five measured runs per case and 1,024 pixels per chunk. The worker
count includes the caller. Each output matched the scalar image byte for byte.

| Image | Palette | Scalar | 1 worker | 2 workers | 4 workers | 8 workers |
|---|---|---:|---:|---:|---:|---:|
| 64×64 | Built-in | 2.655 | 2.649 | 2.930 | 2.681 | 2.715 |
| 64×64 | Captured | 2.788 | 2.811 | 2.920 | 2.894 | 2.930 |
| 257×257 | Built-in | 3.770 | 3.715 | 3.240 | 3.153 | 3.205 |
| 257×257 | Captured | 3.653 | 3.864 | 3.403 | 3.363 | 3.637 |
| 1920×1080 | Built-in | 24.645 | 24.308 | 14.883 | 10.412 | 8.805 |
| 1920×1080 | Captured | 26.257 | 26.377 | 16.015 | 10.884 | 9.814 |
| 4097×2160 | Built-in | 95.547 | 93.772 | 52.989 | 32.551 | 26.931 |
| 4097×2160 | Captured | 101.052 | 101.430 | 56.945 | 34.137 | 26.941 |

At 64×64 the scalar kernel took just 0.040 ms with the built-in palette.
Launching helpers cost more than they saved. At 1920×1080, eight workers
cut pixel time from 20.168 to 4.120 ms and sped up the whole command by
2.80×. With the same colors captured, the command sped up by 2.68×.

We also timed the same 1920×1080 image in a local four-vCPU Linux
container running the x86-64 baseline build through Rosetta. Over five
runs the median command time fell from 47.799 to 30.586 ms with four
workers for the built-in palette and from 72.945 to 36.629 ms for the
captured palette. These measurements include translation overhead.
