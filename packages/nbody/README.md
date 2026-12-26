# N-body simulation in Ingot

The [library](main.ingot) advances a two-dimensional system under
softened gravity in simulation units. Each step computes all N²
interactions, including a zero self contribution. Positions, velocities
and masses use `f64`.

## Command-line use

Build the [CLI](../../examples/nbody/main.ingot) from the repository root.

```sh
target/release/ingot build examples/nbody -o target/nbody
target/nbody --bodies 4096 --steps 8 --mode par --workers 4 --timing > target/bodies.tsv
target/nbody --bodies 4096 --steps 8 --mode scalar > target/scalar.tsv
cmp target/scalar.tsv target/bodies.tsv
```

| Option | Default | Accepted values |
| --- | --- | --- |
| `--bodies` | 1024 | Positive count fitting two frames in a signed 64-bit byte size |
| `--steps` | 10 | Nonnegative count through `i64::MAX`. Zero prints the initial state |
| `--mode` | `par` | `scalar` or `par` |
| `--workers` | [Runtime setting](../../docs/std/sched.md#kernel-worker-count) | 1 through 64 including the caller, only in `par` mode |
| `--timing` | Off | Report `simulate_ns=N` on stderr after successful output |

Use separate flag and value arguments and unsigned decimal digits.
The last value of a repeated option wins. The CLI reserves 80 bytes
per body for two frames, rounded up to a page. Large valid counts can
still exceed available memory. The force calculation takes quadratic
time in the body count for each step.

Stdout starts with the tab-separated header `x\ty\tvx\tvy\tmass`.
Each subsequent line contains the five decimal values for one body in
the original order. Lines end with LF. Output uses a 64 KiB buffer.
The optional timer includes worker startup, all steps and any final
frame copy. Initialization, allocation and output are outside the timer.

The CLI exits with 0 on success, 3 on allocation failure, 4 on invalid
arguments and 5 on a stdout error. A stdout error can leave partial
output. A runtime trap, including worker startup failure, exits with
101.

## Using the library

For an application in `examples/`, add the package to `ingot.toml`.

```toml
[deps]
nbody = { path = "../../packages/nbody" }
```

```ingot
import nbody.Body;
import nbody.SimErr;
import nbody.initialize;
import nbody.simulate;
import std.Env;

pub fn main(env: &Env) -> void ! SimErr {
    var bodies: [257]Body = @zero;
    var scratch: [257]Body = @zero;
    initialize(&mut bodies[..]);
    try simulate(&mut bodies[..], &mut scratch[..], 10, .par);
}
```

`initialize` generates the same rotating cloud for a given length.
You can also supply your own bodies. Use finite coordinates, velocities
and masses in a range where intermediate arithmetic remains finite.
`simulate` alternates between the two caller-owned slices. It copies
the last frame back to `bodies` only for odd step counts and performs
no heap allocation for the frames. Extra scratch elements stay untouched.

A negative step count returns `.steps`. Zero steps or an empty system
need no scratch. Otherwise a scratch slice shorter than `bodies` returns
`.scratch`. Both errors leave the slices unchanged.

## Stepping rule

The gravitational constant is one. For each destination, start with its
old velocity. Visit source bodies in ascending index order using the old
positions throughout. For displacement `(dx, dy)`, compute

```text
r2 = dx*dx + dy*dy + 0.01
k  = (0.001 * source.mass) / (r2 * sqrt(r2))
vx = vx + k*dx
vy = vy + k*dy
```

Softening keeps the force finite for coincident positions. After the
last source, advance the position by 0.001 times the new velocity
(semi-implicit Euler). Mass stays constant. Both `.scalar` and `.par`
preserve the order of these updates for each destination.

Run the [tests](tests.ingot) from the repository root.

```sh
target/release/ingot test packages/nbody
target/release/ingot test --opt packages/nbody
```

## Benchmark

```sh
cargo build --locked --release --bin ingot
scripts/bench_nbody.py --quick
scripts/bench_nbody.py --rounds 5
```

The [driver](../../scripts/bench_nbody.py) builds one optimized executable.
It launches a fresh process per measurement and rotates the mode order.
It checks the scalar header, row count, finite fields and positive masses,
then compares every TSV byte against the scalar result for that input.
The [driver tests](../../crates/driver/tests/cli.rs) also compare all five
fields with an independent Rust calculation for 97 bodies and three steps.

The M4 [compiler](../../docs/impl/pipeline.md#worker-eligibility-for-par-for)
can send this ordinary `par for` body to [native workers](../../docs/std/rt.md#indexed-worker-batches).
Each chunk updates at least 32 destinations when the frame is large
enough. Workers share the previous frame. The barrier at the end of
each step makes the new frame available to all readers in the next step.

### Simulation time in milliseconds

Local medians of five measurements after one warm-up per mode and input
on arm64 macOS with 12 logical CPUs. The parallel counts include the
calling thread. Each timed process starts with a cold pool.

| Bodies | Steps | Scalar | Par 1 | Par 2 | Par 4 | Par 8 | Par 12 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 256 | 256 | 13.14 | 13.14 | 8.18 | 5.17 | 8.69 | 12.59 |
| 1024 | 64 | 52.34 | 52.18 | 27.22 | 14.21 | 9.98 | 9.42 |
| 4096 | 8 | 105.13 | 104.30 | 53.37 | 27.13 | 14.09 | 12.39 |
| 8192 | 4 | 209.19 | 211.69 | 106.51 | 53.79 | 27.80 | 24.58 |

With 256 bodies the grain produces eight chunks per step. Four workers
finished fastest. The simulation pays for 256 barriers and cannot keep
twelve participants busy. With 8192 bodies and four barriers, four
workers delivered 3.89× scalar throughput and twelve delivered 8.51×.

### Scaling at 4096 bodies and eight steps

Throughput counts billions of ordered body pairs per second, including
self pairs. Speedups use the simulation timer. Wall time runs from
launch through exit with TSV output to a regular file. Darwin `wait4`
reports total CPU time across threads and peak resident memory.

| Mode | Gpairs/s | vs scalar | vs par/1 | Wall ms | CPU ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| scalar | 1.277 | 1.00x | 0.99x | 126.87 | 126.19 | 1.80 |
| par/1 | 1.287 | 1.01x | 1.00x | 125.63 | 125.01 | 1.80 |
| par/2 | 2.515 | 1.97x | 1.95x | 75.37 | 127.78 | 1.81 |
| par/4 | 4.947 | 3.88x | 3.84x | 48.61 | 128.60 | 1.88 |
| par/8 | 9.523 | 7.46x | 7.40x | 35.89 | 130.69 | 1.95 |
| par/12 | 10.834 | 8.49x | 8.42x | 34.05 | 158.13 | 2.00 |

Four workers reduced simulation time from 105.13 ms to 27.13 ms.
At twelve workers it took 12.39 ms. End-to-end time fell from 126.87 ms
to 34.05 ms, a 3.73× speedup including initialization and TSV output.
