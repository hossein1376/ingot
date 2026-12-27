# ipalette

[`ipalette`](main.ingot) maps each RGB pixel to the closest color in a
16-color palette. It processes a single binary PPM image in bounded
batches. The output dimensions match the input.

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
