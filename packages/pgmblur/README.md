# Streaming grayscale blur in Ingot

[`pgmblur.blur`](main.ingot) reads one binary PGM image and writes a
blurred image with the same dimensions and maximum sample value. The
filter uses two masked SIMD kernels and space proportional to the width,
independent of height.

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

Both kernels run on [`exec.simd`](../../docs/impl/kernels.md#masked-batches)
over `0..width`. On the M4 each batch handles four columns. A mask
limits loads and stores in the last batch to the remaining pixels.
Rows need no padding. The horizontal kernel reads its neighbors with `at_clamped`
and adds the left sample, twice the center and the right sample.
The vertical kernel applies the same weights to three horizontal sums.
It rounds once with `(sum + 8) >> 4`. The maximum sums are 1020 and
4080 respectively, so none of the wrapping operations can overflow.

An 8 KiB input buffer spans the header and raster. The allocator supplies
one `u8` row for input and output, three rotating `u32` rows of horizontal
sums and one `u32` scratch row. [Kernel element types](../../docs/04-hardware.md#271-rules-for-a-kernel)
start at 32 bits for integers. The filter widens the input bytes into
scratch, reuses scratch for the vertical result, then narrows back to
bytes. The five allocations request 17 bytes per column plus alignment
and allocator overhead. No new allocation is needed as the rows advance.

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
uses a 192 KiB fixed buffer. The [driver test](../../crates/driver/tests/cli.rs)
compares the output byte for byte with a direct nine-sample calculation
for widths 1 through 9 and larger images, including a raster larger than
that buffer. The [IR test](../../crates/driver/tests/codegen_ir.rs) checks
that both passes use vector arithmetic and masked stores.

```sh
target/release/ingot check --all-targets packages/pgmblur
target/release/ingot test packages/pgmblur
target/release/ingot test --opt packages/pgmblur
cargo test --release --locked -p ingot-driver --test cli --test test_cmd --test codegen_ir pgmblur
```
