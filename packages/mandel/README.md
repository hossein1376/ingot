# Mandelbrot rendering in Ingot

The [renderer](main.ingot) computes escape counts in row-major order.
The ordinary scalar loop and the kernel implement the same recurrence
independently. Compare their counts before shading, since multiple
counts can produce the same gray level.

## Command-line use

Build the [CLI](../../examples/mandel/main.ingot) from the repository root.
Redirect stdout to a file to keep binary pixels out of the terminal.

```sh
target/release/ingot build examples/mandel -o target/mandel
target/mandel --width 2048 --height 2048 --iterations 256 \
    --executor par --workers 4 --timing > target/mandel.pgm
target/mandel --view boundary --executor simd > target/edge.pgm
```

| Option | Default | Accepted values |
| --- | --- | --- |
| `--width`, `--height` | 1024 each | Positive decimal dimensions with at most 2,147,483,647 pixels in total |
| `--iterations` | 256 | 1 through 2,147,483,647 |
| `--view` | `full` | `full`, `interior`, `exterior`, `boundary` |
| `--executor` | `par` | `scalar`, `seq`, `simd`, `par` |
| `--workers` | [Runtime setting](../../docs/std/sched.md#kernel-worker-count) | 1 through 64 including the caller, only with `par` |
| `--timing` | Off | Write `render_ns=N` and LF to stderr after successful output |

Options take separate values. The last occurrence wins. The timing covers
one render, including any lazy worker startup. Allocation, shading and
output are outside that interval. The CLI reserves four bytes per pixel
in an arena and converts the counts in blocks of up to 16 KiB.

The output is one binary PGM image with header `P5\nWIDTH HEIGHT\n255\n`,
then one byte per pixel and no appended newline. The exit status is 0
on success, 3 for image allocation failure, 4 for invalid arguments and
5 for a stdout failure. A failed write may leave a partial image.
Runtime traps, including worker pool initialization failure, exit 101.

## Using the library

Add the dependency to an application's `ingot.toml` under `examples/`.

```toml
name = "client"

[deps]
mandel = { path = "../../packages/mandel" }
```

```ingot
import mandel.Image;
import mandel.RenderErr;
import std.Env;

pub fn main(env: &Env) -> void ! RenderErr {
    let image = try Image.init(193, 129, 128, .full);
    var counts: [24897]i32 = @zero;
    try image.render(.simd, &mut counts[..]);
    let shade = image.gray(counts[0]);
    @assert(shade == 255);
}
```

`Image.init` checks positive dimensions and a product no greater than
2,147,483,647 before multiplication. The iteration limit must also
fit a positive `i32`. `image.len()` gives the number of elements to
allocate. `render` returns `.output` before writing if the supplied
slice is too short. It leaves any extra elements untouched. The caller
can reuse the same storage across renders.

Select `.scalar` for the ordinary loop, `.seq` for scalar dispatch,
`.simd` for masked vector batches or `.par` for
[parallel SIMD chunks](../../docs/impl/kernels.md#parallel-dispatch).
The caller can [configure the worker count](../../docs/std/sched.md#kernel-worker-count)
before the first nonempty parallel dispatch. The [tests](tests.ingot)
run with both native compilation modes.

```sh
target/release/ingot test packages/mandel
target/release/ingot test --opt packages/mandel
```

## Sampling and shading

Each view samples a square region of the complex plane. Row zero has
the smallest imaginary coordinate. Rectangular images stretch the
square to the requested dimensions.

| View | Left | Top | Span | Work per pixel |
| --- | ---: | ---: | ---: | --- |
| `.full` | −2 | −1.5 | 3 | Varies across the set |
| `.interior` | −0.125 | −0.125 | 0.25 | Always reaches the limit |
| `.exterior` | 2 | 2 | 1 | Escapes after one iteration |
| `.boundary` | −0.8 | 0.05 | 0.1 | Magnifies the edge |

For each axis compute `step = span / dimension`, then sample
`origin + (index + 0.5) * step`. All coordinates and operations use
`f32`. Starting with `a = b = 0`, update the pair simultaneously to
`(a*a - b*b + x, 2*a*b + y)` while `a*a + b*b <= 4` and the count is
below the limit. The count records completed iterations.

A pixel that reaches the limit is black, including when the limit is one.
Earlier escape at count `n` gives `255 - floor((n - 1) * 255 / (limit - 1))`.
The renderer uses 64-bit integer arithmetic for this scaling.

## Benchmark

The [cross-language benchmark](../../benchmarks/README.md#simd-and-parallel-execution)
compares this CLI with C++, Rust and Go on the same images, vector width and
worker counts. The Ingot-only benchmark below also isolates render time.

```sh
cargo build --locked --release --bin ingot
scripts/bench_mandel.py --quick
scripts/bench_mandel.py
```

The [driver](../../scripts/bench_mandel.py) builds one optimized CLI
and launches a fresh process for each render. It warms each case once,
then rotates the executor order and reports medians of three runs.
It checks the PGM header and raster size, the expected solid shade for
uniform views and every output byte against the scalar image. The
checks run outside the timed region.

Render time comes from `--timing`. The parallel runs include initial
thread creation, even after the warm-up, because the processes are
independent. The driver also measures launch through exit with output
to a regular file, child CPU time and peak RSS. The latter two come
from Darwin `wait4`. The following results are local measurements on
arm64 macOS with 12 logical CPUs.

### Render time in milliseconds

| View, side, limit | Scalar | Seq | SIMD | Par 1 | Par 2 | Par 4 | Par 8 | Par 12 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| exterior, 4096, 64 | 22.30 | 18.26 | 26.96 | 26.73 | 13.63 | 6.99 | 3.68 | 3.38 |
| interior, 512, 256 | 125.42 | 124.31 | 64.55 | 65.73 | 32.95 | 16.96 | 8.91 | 6.80 |
| full, 2048, 256 | 369.08 | 361.34 | 193.28 | 194.69 | 100.80 | 52.09 | 26.98 | 21.05 |
| boundary, 1024, 256 | 401.27 | 399.65 | 210.80 | 210.16 | 105.34 | 55.00 | 28.90 | 23.57 |
| full, 4096, 64 | 351.49 | 342.97 | 220.04 | 221.28 | 111.21 | 57.41 | 30.68 | 25.95 |
| boundary, 512, 1024 | 392.68 | 394.92 | 197.20 | 194.05 | 98.26 | 50.86 | 26.88 | 22.00 |

Single-thread SIMD beat scalar on five of six inputs, including the
uniform interior. In the exterior view each pixel escapes after one iteration.
The batch still has to compute coordinates, test which lanes continue
and perform a masked store. Sequential dispatch was fastest on one
thread for that view.

### Scaling on the 2048 × 2048 full view

Speedups use render time. Throughput is in millions of pixels per second.
The wall and CPU columns include allocation, shading, file output and
shutdown. CPU time sums work across threads.

| Executor | MPix/s | vs SIMD | vs scalar | Wall ms | CPU ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| scalar | 11.36 | 0.52x | 1.00x | 374.65 | 373.88 | 17.38 |
| seq | 11.61 | 0.53x | 1.02x | 367.03 | 366.28 | 17.38 |
| simd | 21.70 | 1.00x | 1.91x | 199.12 | 198.36 | 17.38 |
| par/1 | 21.54 | 0.99x | 1.90x | 200.51 | 199.72 | 17.39 |
| par/2 | 41.61 | 1.92x | 3.66x | 106.82 | 206.74 | 17.41 |
| par/4 | 80.52 | 3.71x | 7.09x | 57.98 | 213.06 | 17.44 |
| par/8 | 155.43 | 7.16x | 13.68x | 32.88 | 220.33 | 17.55 |
| par/12 | 199.24 | 9.18x | 17.53x | 26.84 | 248.43 | 17.61 |

Four workers reduced render time from 193.28 ms with single-thread SIMD
to 52.09 ms. Going from eight to twelve workers saved 5.93 ms of render
time and cost an additional 28.10 ms of CPU time.

### Effect of SIMD loop lowering

The previous compiler swept the entire kernel again while any lane
continued. On the M4, each sweep executed eight integer divisions for
four pixels and tested the output mask. The [new lowering](../../docs/impl/kernels.md#single-loop-with-a-common-exit)
computes coordinates once per batch, sharing four divisions between
quotients and remainders. The inner loop carries only the active mask,
the two components of the complex number and the iteration count. It
contains no memory accesses or divisions. The batch stores counts once
all active lanes have finished. Floating-point operations retain their
original rounding.

For a separate comparison, we rotated the old SIMD binary (`f927c8f`),
the new SIMD binary and the new scalar path on each input. Both builds
used the same Ingot source and LLVM 22 at `-O2`. Every PGM matched the
old scalar output byte for byte. These render times are medians of three
runs after one warm-up and can differ from the executor comparison above.

| View, side, limit | Old SIMD ms | New SIMD ms | Speedup |
| --- | ---: | ---: | ---: |
| exterior, 4096, 64 | 78.03 | 26.80 | 2.91× |
| interior, 512, 256 | 153.09 | 64.16 | 2.39× |
| full, 2048, 256 | 484.44 | 201.56 | 2.40× |
| boundary, 1024, 256 | 504.84 | 214.75 | 2.35× |
| full, 4096, 64 | 628.51 | 222.38 | 2.83× |
| boundary, 512, 1024 | 464.41 | 195.41 | 2.38× |
