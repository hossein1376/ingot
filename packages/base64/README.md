# Base64 in Ingot

The [scalar codec](main.ingot) reads and writes byte slices. The
[`b64` CLI](../../examples/b64/main.ingot) calls it directly by default
or runs it in a scoped worker with `--pipeline`. Both modes stream stdin
to stdout with bounded storage.

## Command-line use

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/b64 -o target/b64
target/b64 < input.bin > encoded.txt
target/b64 --decode - < encoded.txt > restored.bin
cmp input.bin restored.bin
target/b64 --pipeline < input.bin > encoded.txt
target/b64 --decode --pipeline < encoded.txt > restored.bin
cmp input.bin restored.bin
```

`b64 [--decode] [--pipeline] [-]` reads stdin with or without the final
dash. Each flag may appear once, in either order. The
default output uses the standard alphabet (`+` and `/`), adds `=` padding
as needed and contains no line breaks. Empty input produces empty output
in either direction.

Decoding rejects whitespace, URL-safe substitutions, incomplete groups,
misplaced or missing padding, bytes after padding and nonzero unused bits.
For example, `YQ==` represents `a`. The decoder rejects `YR==` at byte 1
because the low four bits of the second symbol must be zero.

The CLI fills a 48 KiB raw block or a 64 KiB encoded block across short
reads. Both hold 16,384 groups. A full unpadded block is written
immediately. When padding ends a full block, the decoder reads once more
to verify EOF before writing it.

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 1 | Invalid Base64. The diagnostic gives the zero-based byte offset in stdin, or the input length for an incomplete group at EOF. |
| 2 | Invalid Base64 at an offset beyond `u64::MAX` |
| 3 | Pipeline buffer or channel allocation failed |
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

The scalar loop uses stack buffers. The [pipeline](../../examples/b64/blocks.ingot)
allocates two boxes and two capacity-one channels once per invocation.
Each box holds 24 KiB of raw data and 32 KiB of text. Both modes use
112 KiB of payload storage. The pipeline also needs the channel slots,
task record and [worker stack](../../docs/std/sched.md#single-worker-parking).

The main task owns stdin and stdout. For each block it hands both boxes
to the same codec task in order, splitting only between complete groups.
The worker returns each box with a byte count or an error. The main task
recovers both boxes and checks both results before writing either half.
If padding ends a full half, a one-byte read checks for trailing data.
Otherwise a full block reaches stdout before the next read, so a pipe
producer can wait for its output with stdin still open.

On success the main task closes the work channel and joins the worker.
On failure it also cancels the scope and closes the results channel.
A rejected send returns the unsent completion to the worker for cleanup.
The channels are destroyed after the join.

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

Three runs on an Apple M4 Pro with macOS 27.3.1 and LLVM 22.1.8 used
one warm-up and six timed rounds per strategy and direction. Each round
paired the strategies on the same files. Both the direction and strategy
order reversed each round. Wall time covers startup through exit, including
cached file I/O. It excludes compilation, data generation and verification.

Times are medians in milliseconds. Rates use raw MiB per second in both
directions. The last column takes the median of the six paired time ratios
(pipeline divided by scalar). A value above 1 means the pipeline took longer.

| Raw size | Direction | Run | Scalar ms | Pipeline ms | Scalar MiB/s | Pipeline MiB/s | Paired ratio |
|---|---|---:|---:|---:|---:|---:|---:|
| 1 MiB | Encode | 1 | 2.89 | 2.93 | 345.7 | 341.3 | 1.018 |
| 1 MiB | Encode | 2 | 3.02 | 3.07 | 331.1 | 326.0 | 1.050 |
| 1 MiB | Encode | 3 | 2.72 | 2.80 | 367.8 | 357.5 | 0.993 |
| 1 MiB | Decode | 1 | 3.07 | 3.11 | 326.2 | 321.7 | 1.048 |
| 1 MiB | Decode | 2 | 3.01 | 2.94 | 332.5 | 340.7 | 0.973 |
| 1 MiB | Decode | 3 | 2.74 | 3.04 | 365.2 | 328.9 | 1.089 |
| 32 MiB | Encode | 1 | 21.92 | 23.73 | 1459.8 | 1348.5 | 1.063 |
| 32 MiB | Encode | 2 | 21.67 | 23.75 | 1476.9 | 1347.1 | 1.091 |
| 32 MiB | Encode | 3 | 20.92 | 23.34 | 1529.4 | 1371.1 | 1.121 |
| 32 MiB | Decode | 1 | 22.44 | 24.82 | 1425.8 | 1289.2 | 1.111 |
| 32 MiB | Decode | 2 | 21.99 | 24.63 | 1455.3 | 1299.0 | 1.115 |
| 32 MiB | Decode | 3 | 21.94 | 24.42 | 1458.8 | 1310.2 | 1.115 |

The 1 MiB results varied in both directions. At 32 MiB scalar won in
every run. The pipeline adds channel transfers, stack switches and
smaller I/O requests, and the single worker executes the stages serially.
Scalar remains the default.
