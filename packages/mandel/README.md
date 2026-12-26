# Mandelbrot rendering in Ingot

The [renderer](main.ingot) computes escape counts in row-major order.
The ordinary scalar loop and the kernel implement the same recurrence
independently. Compare their counts before shading, since multiple
counts can produce the same gray level.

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
