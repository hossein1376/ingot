# N-body simulation in Ingot

The [library](main.ingot) advances a two-dimensional system under
softened gravity in simulation units. Each step computes all N²
interactions, including a zero self contribution. Positions, velocities
and masses use `f64`.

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
