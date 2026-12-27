# ipalette

[`ipalette`](main.ingot) maps each RGB pixel to the closest color in a
fixed 16-color palette or one supplied by the caller. It processes a
single binary PPM image in bounded batches. The output dimensions match
the input.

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
