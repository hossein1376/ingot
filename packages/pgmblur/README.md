# Streaming grayscale blur in Ingot

`pgmblur` reads one binary PGM image and writes a blurred image with the
same dimensions and maximum sample value. It needs space proportional
to the width, independent of height.

## Command-line use

Build the [standalone client](../../examples/pgmblur/main.ingot) from
the repository root. Use shell redirection for files.

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/pgmblur -o target/pgmblur
target/pgmblur < input.pgm > output.pgm
target/pgmblur --simd - < input.pgm > vector.pgm
```

`pgmblur [--scalar|--seq|--simd] [-]` reads stdin with or without the
optional dash. The CLI defaults to `--seq`. Use `--simd` to run the
[fastest mode on the tested M4 Pro](#benchmark).
All three modes produce the same bytes. Only the image goes to stdout.
Diagnostics go to stderr. A failed diagnostic write preserves the exit
status.

| Status | Meaning |
|---|---|
| 0 | Success |
| 1 | Malformed P5 header, truncated raster or trailing input |
| 2 | Invalid dimensions, unsupported maximum value or out-of-range sample |
| 3 | Allocation failed |
| 4 | Invalid arguments, detected before reading stdin |
| 5 | Writing stdout failed |
| 6 | Reading stdin failed |

Discard the output on any failure. A [late error](#errors-and-partial-output)
can leave a partial image.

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
its row storage on both success and failure. [`blur`](main.ingot) keeps
its SIMD default. To select a mode, import `pgmblur.blur_mode` and call
`try blur_mode(env.stdin, env.stdout, env.heap, .seq);`. The other
`pgmblur.Mode` values are `.scalar` and `.simd`.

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

The scalar implementation uses ordinary loops. The other two modes
dispatch the same kernels over `0..width` on `exec.seq` or
[`exec.simd`](../../docs/impl/kernels.md#masked-batches). The latter
handles four columns per batch on the M4. A [batch guard](../../docs/impl/kernels.md#full-batches)
allows direct vector loads for the left, center and right samples in the
interior. Edge batches and partial tails keep their masks. Rows need no
padding.

The horizontal pass adds the left sample, twice the center and the right
sample. Both kernel modes use `at_clamped` at the edges.
The vertical pass applies the same weights to three horizontal sums.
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

## Benchmark

The [benchmark script](../../scripts/bench_pgmblur.py) needs Python 3.9+
and a release build of the compiler. It builds one optimized CLI and
selects each implementation by flag. The scalar baseline uses the same
`u32` scratch space and byte conversions as the kernels.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_pgmblur.py --rounds 12
```

Use `--size WIDTHxHEIGHT` repeatedly to supply other dimensions. The
script generates seeded 8-bit images, warms up each mode and checks every
output byte against the scalar warm-up. The order rotates through all
six permutations every six rounds. Wall time includes process startup,
cached file I/O, parsing, filtering and writing through process exit.
Compilation, input generation, file setup and comparisons are untimed.

Two runs on an Apple M4 Pro with macOS 27.2.1 and LLVM 22.1.8 gave the
following medians in milliseconds with the batch guard enabled. Each
cell covers 12 invocations. All outputs matched.

| Image | Run | Scalar | `exec.seq` | `exec.simd` |
|---|---:|---:|---:|---:|
| 1920×1080 | 1 | 8.14 | 7.93 | 7.40 |
| 1920×1080 | 2 | 7.66 | 7.44 | 6.87 |
| 4096×2160 | 1 | 24.21 | 22.89 | 19.86 |
| 4096×2160 | 2 | 22.15 | 20.93 | 18.97 |
| 4097×2160 | 1 | 21.43 | 19.59 | 17.01 |
| 4097×2160 | 2 | 19.12 | 18.18 | 15.69 |
| 8191×4096 | 1 | 62.49 | 58.05 | 48.86 |
| 8191×4096 | 2 | 62.72 | 57.83 | 48.20 |

`exec.simd` had the lowest median in both runs at all four sizes.
The gap was smallest at 1920×1080, where individual timings overlapped.
The mode names describe the Ingot source. LLVM also generated vector
instructions for the vertical pass in the scalar and sequential paths.

### Effect of the compiler change

A separate comparison ran the same `--simd` source built by the previous
compiler (`83b84b7`) and the compiler with the batch guard. It used the
same inputs and timing method, warmed both binaries and alternated which
ran first across 12 pairs per size. Every result matched the previous
binary's scalar output. Times are medians in milliseconds. Speedup is
the median of the 12 within-pair ratios.

| Image | Previous SIMD | Guarded SIMD | Speedup |
|---|---:|---:|---:|
| 1920×1080 | 9.84 | 6.96 | 1.41× |
| 4096×2160 | 31.58 | 19.00 | 1.64× |
| 4097×2160 | 28.15 | 16.11 | 1.76× |
| 8191×4096 | 93.50 | 48.16 | 1.95× |

In the M4 machine code, each pass uses three 128-bit loads and one
128-bit store for a full interior batch. The horizontal loads start
four bytes before the center, at the center and four bytes after it.
The previous compiler tested individual lanes even in the interior.
These timings include both passes and I/O. They measure the combined
effect of the changes on this machine.

## Focused checks

The [package tests](tests.ingot) exercise short reads, edge handling and
failures. A [separate client](../../crates/driver/tests/data/pgmblur_stream/main.ingot)
uses a 192 KiB fixed buffer. The [driver test](../../crates/driver/tests/cli.rs)
compares the output byte for byte with a direct nine-sample calculation
for widths 1 through 9 and larger images, including a raster larger than
that buffer. The [IR test](../../crates/driver/tests/codegen_ir.rs) checks
that both kernels have separate sequential and masked SIMD implementations.

```sh
target/release/ingot check --all-targets packages/pgmblur
target/release/ingot test packages/pgmblur
target/release/ingot test --opt packages/pgmblur
target/release/ingot check --all-targets examples/pgmblur
target/release/ingot test examples/pgmblur
target/release/ingot test --opt examples/pgmblur
cargo test --release --locked -p ingot-driver --test cli --test test_cmd --test codegen_ir pgmblur
```
