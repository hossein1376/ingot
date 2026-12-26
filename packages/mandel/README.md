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
| exterior, 4096, 64 | 21.79 | 17.48 | 74.29 | 73.45 | 38.21 | 19.93 | 11.30 | 9.98 |
| interior, 512, 256 | 125.07 | 125.02 | 147.14 | 147.70 | 76.27 | 39.21 | 20.42 | 18.05 |
| full, 2048, 256 | 361.96 | 359.74 | 462.70 | 460.89 | 238.79 | 121.41 | 63.08 | 55.88 |
| boundary, 1024, 256 | 395.29 | 391.84 | 485.00 | 482.45 | 250.51 | 127.35 | 65.80 | 58.10 |
| full, 4096, 64 | 339.79 | 331.04 | 610.40 | 605.45 | 313.21 | 158.62 | 82.11 | 72.57 |
| boundary, 512, 1024 | 387.20 | 386.52 | 454.24 | 452.39 | 234.32 | 117.72 | 60.85 | 53.90 |

### Scaling on the 2048 × 2048 full view

Speedups use render time. Throughput is in millions of pixels per second.
The wall and CPU columns include allocation, shading, file output and
shutdown. CPU time sums work across threads.

| Executor | MPix/s | vs SIMD | vs scalar | Wall ms | CPU ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| scalar | 11.59 | 1.28x | 1.00x | 368.05 | 365.99 | 17.38 |
| seq | 11.66 | 1.29x | 1.01x | 365.46 | 363.28 | 17.38 |
| simd | 9.06 | 1.00x | 0.78x | 468.21 | 465.74 | 17.38 |
| par/1 | 9.10 | 1.00x | 0.79x | 466.90 | 464.30 | 17.39 |
| par/2 | 17.56 | 1.94x | 1.52x | 244.89 | 480.25 | 17.41 |
| par/4 | 34.55 | 3.81x | 2.98x | 127.15 | 489.36 | 17.47 |
| par/8 | 66.49 | 7.33x | 5.74x | 69.09 | 507.58 | 17.55 |
| par/12 | 75.06 | 8.28x | 6.48x | 61.82 | 631.68 | 17.61 |

Four workers reduced render time from 462.70 ms on SIMD to 121.41 ms.
At twelve workers the render took 55.88 ms, while total CPU use rose
to 631.68 ms. Going from eight to twelve workers saved 7.20 ms of render
time and cost an additional 124.10 ms of CPU time.

The scalar loop beat single-thread SIMD in all six cases. Even on the
uniform interior, SIMD took 147.14 ms against 125.07 ms scalar. Divergence
alone cannot explain the difference. For the cheap exterior view,
sequential dispatch finished in 17.48 ms, ahead of four workers at
19.93 ms. Executor choice matters when pixels escape quickly.
