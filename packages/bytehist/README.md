# Byte histograms in Ingot

[`bytehist`](main.ingot) counts every byte in a slice, including NUL
and invalid UTF-8. The result owns 256 `u64` counters. `bins[0]` counts
`0x00` and `bins[255]` counts `0xff`. Neither counting path needs a
heap allocator.

For a package under `examples/`, add this dependency to `ingot.toml`.

```toml
[deps]
bytehist = { path = "../../packages/bytehist" }
```

```ingot
import bytehist.CountErr;
import bytehist.Histogram;
import bytehist.count;
import bytehist.count_partitioned;
import std.Env;

pub fn main(env: &Env) -> void ! CountErr {
    var total = count("\0a");
    var scratch: [3]Histogram = @zero;
    let more = try count_partitioned("a\xff\0aa", &mut scratch[..]);
    try total.merge(&more);
    @assert(total.bins[0] == 2);
    @assert(total.bins[97] == 4);
    @assert(total.bins[255] == 1);
}
```

## Choosing the scratch size

`count(data)` makes one scalar pass. `count_partitioned(data, scratch)`
uses one 2 KiB histogram per active partition. The three slots above
take 6 KiB. Each extra active partition adds another 256 bins to
initialize and merge.

Empty input returns zero counts and leaves scratch untouched. Nonempty
input with no slots returns `CountErr.no_scratch`. Otherwise the first
`min(data.len, scratch.len)` slots are overwritten and the rest stay
unchanged. The returned value survives reuse of the scratch.

Partitions cover consecutive bytes. For example, eight bytes and three
slots give `0..3`, `3..6` and `6..8`. The first slots take one extra byte
each until the remainder is exhausted. Each [`par for`](../../docs/03-concurrency.md#19-par-for)
iteration reads the shared input and writes only its own slot. The
caller merges in slot order after the loop. The current runtime runs
the partitions on one thread.

## Combining inputs

A single slice has at most `i64::MAX` bytes, so even a repeated byte
fits in one `u64` bin. To combine multiple results, use
`try total.merge(&more)`. It checks all additions before changing any
counter. If any sum exceeds `u64::MAX`, it returns `CountErr.overflow`
and leaves both histograms unchanged.

The [external client](../../conformance/programs/bytehist_client/main.ingot)
reuses scratch across two input slices and checks a distinct expected
count for every byte. Run it and the [package tests](tests.ingot) from
the repository root.

```sh
target/release/ingot test packages/bytehist
target/release/ingot test --opt packages/bytehist
target/release/ingot conformance conformance/programs/bytehist_client
```
