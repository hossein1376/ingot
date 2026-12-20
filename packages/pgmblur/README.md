# Streaming grayscale blur in Ingot

[`pgmblur.blur`](main.ingot) reads one binary PGM image and writes a
blurred image with the same dimensions and maximum sample value. The
scalar filter needs space proportional to the width, independent of height.

## Using the library

For a package under `examples/`, add the dependency to `ingot.toml`.

```toml
[deps]
pgmblur = { path = "../../packages/pgmblur" }
```

```ingot
import pgmblur.BlurErr;
import pgmblur.blur;
import std.Env;

pub fn main(env: &Env) -> void ! BlurErr {
    try blur(env.stdin, env.stdout, env.heap);
}
```

The caller supplies the reader, writer and allocator. The library releases
its row storage on both success and failure.

## Image format

The library accepts a single [Netpbm P5 image](https://netpbm.sourceforge.net/doc/pgm.html)
with one byte per sample. Width and height are positive decimal integers.
Width fits the signed 32-bit index used by Ingot kernels. The sample count
must fit a signed 64-bit integer. The maximum sample value (`maxval`) can
be any integer from 1 to 255.

Header fields accept ASCII whitespace and [Netpbm comments](https://netpbm.sourceforge.net/doc/pbm.html).
Exactly one whitespace byte ends the header. Every following byte belongs
to the raster, including spaces, line breaks, zeros and `#`. For example,
after `255\r\n` the CR ends the header and LF is the first sample.
The output starts with `P5\n<width> <height>\n<maxval>\n` followed by
the blurred rows in order.

## Filter and storage

Each output sample is a weighted average of the nine surrounding samples,
including the center. Coordinates outside the image use the nearest edge
pixel. This also works for a single row, column or pixel.

```text
1  2  1
2  4  2
1  2  1
```

The horizontal pass adds the left sample, twice the center and the right
sample. The vertical pass applies the same weights to three horizontal
sums. Only then does it round with `(sum + 8) >> 4`. A horizontal sum
is at most 1020 and a vertical sum at most 4080, so both fit in `u16`.
The filter operates directly on the stored sample values.

An 8 KiB input buffer spans the header and raster. The allocator supplies
one `u8` row reused for input and output, and three rotating `u16` rows.
The four allocations request seven bytes per column in total, plus any
allocator overhead. No new allocation is needed as the rows advance.

## Errors and partial output

| `BlurErr` variant | Meaning |
|---|---|
| `header` | Missing or malformed P5 header |
| `dimensions` | Zero dimension, width above 2³¹−1 or sample count above 2⁶³−1 |
| `maxval` | Maximum sample value outside 1 through 255 |
| `truncated` | EOF before all raster bytes arrived |
| `sample` | A pixel exceeds the declared maximum |
| `trailing` | Extra data after the image, including another image |
| `read(e)`, `write(e)`, `alloc(e)` | The underlying stream or allocation error |

The library validates the first row and allocates all working rows before
writing the header. It checks for EOF before writing the final row. A
later error can leave a header, complete rows or part of a write in the
output. Discard that output if `blur` fails.

## Focused checks

The [package tests](tests.ingot) exercise short reads, edge handling and
failures. A [separate client](../../crates/driver/tests/data/pgmblur_stream/main.ingot)
uses a 128 KiB fixed buffer. The [driver test](../../crates/driver/tests/cli.rs)
compares the output byte for byte with a direct nine-sample calculation,
including a raster larger than that buffer.

```sh
target/release/ingot check --all-targets packages/pgmblur
target/release/ingot test packages/pgmblur
target/release/ingot test --opt packages/pgmblur
cargo test --release --locked -p ingot-driver --test cli --test test_cmd pgmblur
```
