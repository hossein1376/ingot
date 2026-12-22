# Base64 in Ingot

The [scalar codec](main.ingot) reads and writes byte slices. The
[`b64` CLI](../../examples/b64/main.ingot) uses the same codec to
process standard input with two fixed buffers. Neither needs a heap
allocator.

## Command-line use

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/b64 -o target/b64
target/b64 < input.bin > encoded.txt
target/b64 --decode - < encoded.txt > restored.bin
cmp input.bin restored.bin
```

`b64 [--decode] [-]` reads stdin with or without the final dash. The
default output uses the standard alphabet (`+` and `/`), adds `=` padding
as needed and contains no line breaks. Empty input produces empty output
in either direction.

Decoding rejects whitespace, URL-safe substitutions, incomplete groups,
misplaced or missing padding, bytes after padding and nonzero unused bits.
For example, `YQ==` represents `a`. The decoder rejects `YR==` at byte 1
because the low four bits of the second symbol must be zero.

The CLI fills a 48 KiB raw buffer or a 64 KiB encoded buffer across short
reads. Both hold 16,384 groups. A full unpadded block can be written
immediately. When padding ends a full block, the decoder reads once more
to verify EOF before writing it.

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 1 | Invalid Base64. The diagnostic gives the zero-based byte offset in stdin, or the input length for an incomplete group at EOF. |
| 2 | Invalid Base64 at an offset beyond `u64::MAX` |
| 4 | Invalid arguments, detected before reading stdin |
| 5 | Writing stdout failed |
| 6 | Reading stdin failed |

Diagnostics go to stderr. Discard stdout after an error. The CLI withholds
an invalid block, but earlier blocks may already have been written. A
failed write may also leave part of a block on stdout.

## Using the library

For a package under `examples/`, add the dependency to `ingot.toml`.

```toml
[deps]
base64 = { path = "../../packages/base64" }
```

```ingot
import base64.CodecErr;
import base64.decode;
import base64.encode;
import std.Env;
import std.mem.eq;

pub fn main(env: &Env) -> void ! CodecErr {
    var text: [4]u8 = @zero;
    let n = try encode("\0\xff", &mut text[..]);
    @assert(eq(&text[..n], "AP8="));
    var raw: [2]u8 = @zero;
    let m = try decode(&text[..n], &mut raw[..]);
    @assert(eq(&raw[..m], "\0\xff"));
}
```

Both functions return the number of bytes written to the start of the
destination. Encoding needs four bytes per group of up to three input
bytes. Decoding needs three bytes per complete quartet minus one byte
for each final `=`. The unused destination suffix stays untouched.

The capacity check comes first. `CodecErr.no_space` leaves the entire
destination unchanged. `CodecErr.invalid(i)` gives an offset relative
to the source slice. Earlier complete quartets may have been decoded
into the destination before this error.

## Owned blocks and channels

The [block transform](../../examples/b64/blocks.ingot) exercises the same
codec with two bounded channels. Each job owns one box containing the
48 KiB raw buffer and the 64 KiB text buffer. A call to `step` takes at
most one job and sends the same box back with the byte count or codec
error. A full or closed output channel returns the entire completion to
the caller, so it can retry the send or reclaim the block.

`run_worker` keeps one task alive across jobs. It parks on an empty input
or a full output, drains input on close and closes the results channel
on exit. A failed send leaves the worker responsible for freeing the
unsent block. The blocking test reuses one allocation for 64 full-size
encode/decode cycles on capacity-one channels. A second test closes the
output or cancels the scope while the worker is waiting for output space.
The CLI and benchmark below still use the scalar loop.

```sh
target/release/ingot test examples/b64
target/release/ingot test --opt examples/b64
```

## Benchmark

Run the [benchmark script](../../scripts/bench_b64.py) with Python 3.9+
after building the release compiler.

```sh
python3 scripts/bench_b64.py --rounds 6
```

The script builds one optimized CLI and generates seeded binary data
and its encoding with Python's `base64.b64encode`. Each direction gets
an independent input and expected output. The script checks every byte
after each warm-up and timed run. Pass `--mib N` repeatedly to choose
other raw input sizes.

Two runs on an Apple M4 Pro with macOS 27.3 and LLVM 22.1.8 produced
these medians. Each direction ran once to warm up and six times for
measurement, alternating which ran first. Wall time covers process
startup through exit, including cached file I/O. Build time, data
generation and comparisons are excluded. Both rates use raw bytes.

| Raw size | Run | Encode time | Encode MiB/s | Decode time | Decode MiB/s |
|---|---:|---:|---:|---:|---:|
| 1 MiB | 1 | 2.85 ms | 350.9 | 2.86 ms | 350.1 |
| 1 MiB | 2 | 2.78 ms | 360.2 | 2.85 ms | 351.1 |
| 32 MiB | 1 | 22.21 ms | 1440.9 | 22.59 ms | 1416.7 |
| 32 MiB | 2 | 22.61 ms | 1415.4 | 23.07 ms | 1386.9 |
