# ipalette

[`ipalette`](main.ingot) maps each RGB pixel to the closest color in a
fixed 16-color palette or one supplied by the caller. It processes one
binary PPM image in bounded batches. It can also expand a raster of
palette indices to a PPM image.

## Command line

Build the [CLI](../../examples/ipalette/main.ingot) from the repository root.

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/ipalette -o target/ipalette
target/ipalette < photo.ppm > basic.ppm
target/ipalette --mode parallel --workers 4 --timing < photo.ppm > parallel.ppm
target/ipalette --palette 000000,ffffff < photo.ppm > monochrome.ppm
target/ipalette --indices --mode parallel --workers 4 < photo.ppm > photo.idx
target/ipalette --decode 1920 1080 --mode parallel --workers 4 < photo.idx > restored.ppm
target/ipalette --dither --palette 000000,ffffff --mode parallel < photo.ppm > dither.ppm
```

```text
ipalette [--indices] [--dither] [--decode WIDTH HEIGHT] [--mode scalar|zip|par-for|parallel] [--workers N] [--chunk PIXELS] [--palette RRGGBB,...] [--timing] [-]
```

The command reads stdin with or without the dash and writes the image
to stdout. Use separate input and output files. Options may appear once.

| Option | Behavior |
|---|---|
| `--indices` | Write one zero-based palette index per pixel in row order. The output has no header or trailing newline. |
| `--decode WIDTH HEIGHT` | [Read raw indices](#decoding-indices) and write P6. Supply the original dimensions and palette. Incompatible with `--indices` and `--dither`. |
| `--dither` | Apply [ordered dithering](#ordered-dithering) before palette lookup for either output format. |
| `--mode` | `scalar` by default. `zip` visits paired chunks sequentially and requires `--indices`, `--decode` or `--dither`. `parallel` uses `try_each` for decoding and `for_each` otherwise. `par-for` uses an indexed parallel loop and requires `--dither`. |
| `--workers` | For `parallel` and `par-for`. Use 1–64 workers including the caller. Defaults to the [runtime setting](../../docs/std/sched.md#kernel-worker-count). |
| `--chunk` | For all modes except `scalar`. Positive pixel count, default 1,024. |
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

## Indexed output

Use `--indices` when the consumer already knows the image dimensions
and palette. For example, with `--palette 000000,ffffff`, black maps to
byte 0 and white to byte 1. Reordering those colors reverses the indices
and changes which color wins a tie.

`indices(pixels, dst, palette, mode)` reads a shared `[]Rgb` and writes a
separate `[]mut u8`. It requires equally long slices and 1–256 colors.
It checks the options and lengths before changing any output and
returns `.length` for mismatched slices. The conversion uses the storage
supplied by the caller.

| `IndexMode` | Traversal |
|---|---|
| `.scalar` | Index both slices directly in a single loop. |
| `.zip(n)` | Iterate over [paired chunks](../../docs/03-concurrency.md#193-pairing-iterators) of up to `n` pixels on the caller. |
| `.parallel(n)` | Give the same pairs to `for_each` with a shared palette capture. |

Checking the lengths matters because `zip` ends at the shorter input.
With equal lengths and the same chunk width, the final pair covers the
same number of pixels on both sides, including a short tail.

For a stream, use `convert_to` and choose `.indices(mode)` or `.rgb(mode)`.
Passing `.none` for the palette selects the 16 basic colors. The stream
converter decodes a batch of `n` pixels into its RGB buffer, then writes
the indices into the first `n` bytes of the input buffer.
The reader can refill that buffer after the workers join and the writer
finishes the batch.

```ingot
import ipalette.PaletteErr;
import ipalette.convert_to;
import std.Env;

pub fn main(env: &Env) -> void ! PaletteErr {
    _ = try convert_to(
        env.stdin,
        env.stdout,
        env.heap,
        .none,
        .indices(.parallel(1024)),
        .none,
    );
}
```

## Decoding indices

For a 1920×1080 image, `--decode 1920 1080` expects exactly 2,073,600
bytes. Each byte selects a color. Reuse the same palette in the same
order to recover the quantized image. An index file carries no dimensions
or palette, so the decoder can check the byte count and index bounds
but cannot detect a different palette order.

Use `decode_indices(src, dst, palette, mode)` with a shared byte slice,
an equally long mutable `Rgb` slice and 1–256 colors. Invalid lengths
or settings leave the destination untouched. An out-of-range byte
returns `.invalid(BadIndex)` with its zero-based pixel `position` and
byte `value`. In this case discard the partially updated destination.

`.scalar` and `.zip(n)` report the earliest invalid byte. `.parallel(n)`
uses [`try_each`](../../docs/03-concurrency.md#195-fallible-traversal)
over numbered pairs of index and pixel chunks. If several calls fail,
the winning error can come from a later chunk. All writes have finished
when control returns.

For streams, use `convert_to` with `.decode((width, height, mode))`.
The reported position counts from the start of the image. A bad index
prevents the converter from writing that batch. If the first batch
fails, the converter also withholds the P6 header. Earlier complete
batches may already have reached the output.

## Ordered dithering

With `--dither`, a solid gray can become a pattern of black and white
pixels. Each pixel uses the rank at its position in this repeating 4×4
Bayer matrix, starting at the top left of the image.

```text
 0   8   2  10
12   4  14   6
 3  11   1   9
15   7  13   5
```

Add `8 * rank - 60` to each RGB channel, clamp to 0–255 and choose
the closest palette entry as usual. The dithered P6 path expands the
indices to RGB in reverse order in the same buffer, keeping unread
indices intact.

Use `dither_indices(pixels, dst, palette, width, offset, mode)` for a
contiguous part of an image. The slice lengths must match. Pass the
positive image width and the zero-based position of the first pixel
in the full raster. Both `offset` and `offset + pixels.len` must fit
nonnegative `i64`. For a stream, pass `.dither_rgb(mode)` or
`.dither_indices(mode)` to `convert_to`.

| `DitherMode` | How the traversal finds pixel positions |
|---|---|
| `.scalar` | Visit pixels directly starting at `offset`. |
| `.zip(n)` | Iterate over [numbered](../../docs/03-concurrency.md#194-numbering-remaining-items) pairs of input and output chunks on the caller. |
| `.par_for(n)` | Take the chunk number from `par for i, pair in zip(...)`. |
| `.parallel(n)` | Pass the chunk number with each pair through `for_each(enumerate(zip(...)), visit)`. |

For chunk `i` and pixel `j` within it, the absolute position is
`p = offset + i * n + j`. The column is `p % width` and the row is
`p / width`. For example, the [257×257 test](tests.ingot) starts its
second batch at column 1 of row 255. The pattern continues across
the boundary even though the next enumeration starts at zero.

## Stream contract

Except in `--decode` mode, input starts with `P6`, positive decimal width and height, and
`255`. The raster length `3 * width * height` must fit in a signed
64-bit integer. ASCII whitespace and `#` comments separate header
fields. The first whitespace byte after the maximum value ends the
header. A comment in that position ends at its first CR or LF.
Every subsequent byte, including a space, LF or `#`, is raster data.
The default output starts with `P6\nWIDTH HEIGHT\n255\n`, then RGB triples in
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
python3 scripts/bench_ipalette.py --indices --rounds 5
python3 scripts/bench_ipalette.py --dither --indices --rounds 5
python3 scripts/bench_ipalette_decode.py --pixels 2073600 --chunk 1024 --rounds 9
```

The [benchmark](../../scripts/bench_ipalette.py) builds one optimized CLI
and checks that `ingot cost` reports all six dispatch sites as eligible
for the worker pool. The P6 benchmark exercises the named callback with the
default colors and the closure with the same colors passed explicitly.
`--indices` compares a direct scalar loop, sequential `zip` and parallel
`zip` with the same explicit palette. Add `--dither` to either output
format to compare the four dither modes with that palette.
The script checks sampled pixels against a separate calculation and
compares every output byte against the scalar result. It also translates
the indices back to colors and compares all channels with the P6 output.
One warm-up per case precedes the timed rounds, which alternate order.

The command time covers process launch through exit using cached files.
The pixel time comes from `--timing` and excludes allocation, parsing,
packing RGB triples and stream I/O. Throughput uses command time.

### Indexed decoding and cancellation

The [decoder benchmark](../../scripts/bench_ipalette_decode.py) times
[`decode_indices` in memory](../../crates/driver/tests/data/ipalette_decode/main.ingot).
Each worker count gets a fresh process. After one warm-up, the benchmark
rotates the three modes and reuses the same buffers and worker pool.
It checks each written pixel, validates any returned index and runs a
valid decode after competing errors. The table gives median call times
in microseconds for nine rounds on an Apple M4 Pro with 2,073,600 indices,
16 colors and 1,024 pixels per chunk.

| Input | Scalar | Sequential `zip` | `try_each`, 8 workers |
|---|---:|---:|---:|
| Invalid at position 17 | <1 | <1 | 47 |
| Invalid at position 2,073,597 | 828 | 1,159 | 253 |
| Invalid every 1,024 positions starting at 1,036,799 | 407 | 566 | 169 |
| Valid | 861 | 1,241 | 246 |

On valid input, eight workers reached 8,429 million pixels per second,
3.50× the scalar throughput. An early failure leaves little computation
to offset dispatch and join costs. The failure timings include all work
from call entry through return, including the wait for admitted callbacks.

The `beyond` and `max` columns count the median and maximum number of
pixels written past the earliest bad input position. This includes work
performed before the failure was discovered. With competing errors, eight
workers wrote a median of 1,022 such pixels and a maximum of 3,066. The
reported error position ranged from 1,036,799 to 1,040,895. Every following
valid call decoded the full image.

In the local four-vCPU x86-64 Linux container under Rosetta, the same
valid workload took 1,683 µs scalar and 525 µs with four workers.
The parallel early failure returned in 34 µs.

### Dithered indices

Median command time in milliseconds on an Apple M4 Pro running macOS.
Each case used five measured runs and 1,024 pixels per chunk. Both
parallel traversals used eight workers including the caller. Every
output matched the scalar indices byte for byte.

| Image | Scalar | Sequential `enumerate` | Indexed `par for` | `for_each` with `enumerate` | `for_each` vs scalar |
|---|---:|---:|---:|---:|---:|
| 64×64 | 2.568 | 2.396 | 2.813 | 2.635 | 0.97× |
| 257×257 | 3.857 | 3.959 | 3.156 | 3.285 | 1.17× |
| 1920×1080 | 35.300 | 35.245 | 9.587 | 9.641 | 3.66× |
| 4097×2160 | 139.671 | 139.064 | 34.171 | 33.490 | 4.17× |

The two worker traversals finished within 1 ms of each other on both
large images. At 64×64 there are only four chunks to share. Starting
helpers cost more than the time saved on pixel processing.

### Indexed results

Median command time in milliseconds on an Apple M4 Pro running macOS,
with five measured runs per case and 1,024 pixels per chunk. The worker
count includes the caller. Each output matched the scalar indices byte for byte.

| Image | Scalar | Sequential zip | 1 worker | 2 workers | 4 workers | 8 workers | 8 vs scalar |
|---|---:|---:|---:|---:|---:|---:|---:|
| 64×64 | 2.025 | 2.047 | 1.898 | 2.072 | 2.066 | 2.207 | 0.92× |
| 257×257 | 2.802 | 2.814 | 2.740 | 2.554 | 2.551 | 2.495 | 1.12× |
| 1920×1080 | 20.511 | 20.468 | 20.666 | 12.335 | 7.906 | 6.535 | 3.14× |
| 4097×2160 | 81.204 | 80.894 | 80.746 | 45.406 | 26.836 | 20.793 | 3.91× |

At 1920×1080, the direct loop spent 17.464 ms mapping pixels and
sequential `zip` took 17.416 ms. At 4097×2160 they took 74.472 and
74.515 ms respectively. The difference was below 0.3% for both images.
Eight workers reduced mapping time to 3.186 and 13.635 ms respectively.
At 64×64 the overhead of starting helpers outweighed the savings.

The [workspace test](tests.ingot) supplies a fixed 393,216-byte allocator
for a 65,537-pixel image. All three modes fit the two reusable buffers,
including the final one-pixel batch. This measures conversion storage,
excluding caller-owned streams and worker stacks.

### P6 results

The same setup produced these median command times in milliseconds
when emitting P6 images. Each output matched the scalar image byte for byte.

| Image | Palette | Scalar | 1 worker | 2 workers | 4 workers | 8 workers |
|---|---|---:|---:|---:|---:|---:|
| 64×64 | Built-in | 2.515 | 2.521 | 2.430 | 2.474 | 2.655 |
| 64×64 | Captured | 2.528 | 2.744 | 2.610 | 2.540 | 2.667 |
| 257×257 | Built-in | 3.493 | 3.236 | 2.978 | 3.019 | 2.845 |
| 257×257 | Captured | 3.233 | 3.327 | 2.932 | 2.939 | 3.092 |
| 1920×1080 | Built-in | 23.420 | 23.268 | 14.055 | 9.608 | 7.889 |
| 1920×1080 | Captured | 22.409 | 22.250 | 13.838 | 9.441 | 7.837 |
| 4097×2160 | Built-in | 92.270 | 91.667 | 52.415 | 32.201 | 23.618 |
| 4097×2160 | Captured | 85.175 | 85.060 | 48.414 | 29.289 | 22.746 |

### Local Linux results

The local four-vCPU Linux container ran the x86-64 baseline build
through Rosetta. These 1920×1080 command times in milliseconds include
translation overhead. We used the same input and chunk width, timed
five runs with Bash after a warm-up and compared each output with the
macOS scalar result.

| Output | Scalar | Sequential zip | 4 workers |
|---|---:|---:|---:|
| Indices | 38.086 | 38.082 | 25.062 |
| P6, built-in | 45.316 | — | 28.978 |
| P6, captured | 44.138 | — | 29.625 |

For dithered indices at the same size, scalar took 54.919 ms and
sequential `zip` took 54.690 ms. With four workers, indexed `par for`
took 29.360 ms and `for_each` over `enumerate(zip(...))` took 29.236 ms.
