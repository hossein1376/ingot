# `hexview`

The [CLI](../../examples/hexview/main.ingot) streams a hex dump to stdout.
The [library](main.ingot) renders the same rows to any borrowed `std.io.Writer`
without heap allocation.

## Command-line use

```sh
target/release/ingot build examples/hexview -o target/hexview
printf 'Ingot!\0' | target/hexview -w 4
target/hexview --buffered examples/hexview/ingot.toml
```

```text
hexview [--direct|--buffered|--specialized] [-w N] [--] [FILE|-]
```

Read from stdin with no operand or `-`, or supply one file. Use `--`
before a path starting with a dash. Options precede the operand. Specify
the rendering mode and width at most once each. `-w` takes an unsigned
decimal byte count from 1 through 256, defaulting to 16.

| Mode | How a row reaches stdout |
|---|---|
| `--direct` | Write fields directly with native `@format` and `write_all`. |
| `--buffered` | Send the same field writes through a 32 KiB `BufferedWriter`. |
| `--specialized` (default) | Assemble the row in Ingot and send it to the same buffer with one `write_all`. |

Each mode reads up to 32 KiB at a time. Complete rows reach stdout after
each read, even if the next read blocks. A short read can leave a partial
row for the next chunk. Only EOF emits that final row. A read error
discards it and a write error can leave a visible prefix.

Diagnostics go to stderr. Success exits with 0, offset overflow with 2,
invalid arguments with 4, output failure with 5 and input or file failure
with 6. The CLI closes a named file even on a streaming error. If closing
also fails, it reports both errors and keeps the first status.

## Using the library

Supply a mutable byte slice as row scratch. Its length sets the number
of input bytes per row. The CLI's width limit applies only to its own
fixed-size storage.

For a package under `examples/`, add this dependency to `ingot.toml`.

```toml
[deps]
hexview = { path = "../../packages/hexview" }
```

```ingot
import hexview.View;
import hexview.ViewErr;
import std.Env;

pub fn main(env: &Env) -> void ! ViewErr {
    var row: [4]u8 = @zero;
    var view = try View.init(env.stdout, &mut row[..]);
    try view.feed("In");
    try view.feed("got!\0");
    try view.finish();
}
```

The first row spans the two calls to `feed`. The last row appears only
when `finish` runs.

```text
00000000  496e676f  |Ingo|
00000004  742100    |t!.|
```

`View.init` starts at byte offset zero. Use `View.init_at(writer, row, offset)`
to display a subrange starting at a particular `u64` offset. Neither
constructor reads from a file or seeks. The caller supplies the bytes.

`View.init_specialized(writer, row, line, offset)` also borrows a separate
mutable byte slice for the output line. Supply at least `3 * row.len + 23`
bytes for two hex digits and one character per input byte, up to 16 offset
digits and seven separator bytes including LF. The view retains exclusive
access to both slices until its last use. Each line takes one `write_all`
call, which can still require multiple system calls.

## Row format

Each line starts with the first byte's lowercase hex offset, zero-padded
to at least eight digits. Two spaces separate it from the hex column.
Each input byte contributes two lowercase hex digits. Missing bytes in
a short row contribute two spaces each.

Two more spaces precede the character column. Between the vertical bars
the renderer preserves bytes `0x20` through `0x7e`, including spaces and
vertical bars, and replaces every other byte with a dot. Only actual
input bytes appear in that column. Each line ends in LF. Empty input
produces no output.

## Streaming and errors

`feed(bytes)` writes each full row before returning. The input may be
empty, span many rows or contain part of a row. Its borrow ends at the
call, so a read loop can reuse one input buffer. The view holds an
exclusive borrow of the scratch row and overwrites its contents. You can
move the view with a partial row and reuse the scratch after its last use.

Call `finish()` to emit any pending bytes. Repeating it after success
does nothing. Abandoning an unfinished view discards its pending row.
The caller retains ownership of the writer.

| `ViewErr` | Behavior |
|---|---|
| `.width` | The row is empty or the specialized line buffer is too short. |
| `.overflow` | The offset immediately after the proposed input would exceed `u64`. The whole feed is rejected before any writes or state changes. A smaller feed or `finish()` is still possible. |
| `.write(error)` | A write failed. A prefix may have reached the destination. Further calls to `feed` and `finish` return `.closed` to prevent replay. |
| `.closed` | The caller fed a finished view or used a view after a write failure. |

The [external client](../../conformance/programs/hexview_client/main.ingot)
shows how a pending row survives a move. The [streaming test client](../../crates/driver/tests/data/hexview_stream/main.ingot)
reads from stdin in chunks independent of the row width and output capacity.

## Buffered output

Pass `buffer.writer()` to `View.init` to combine small writes. The row
holds input bytes. The [output buffer](../../docs/std/plan.md#buffered-output)
holds formatted bytes, so the two need separate storage.

```ingot
import hexview.View;
import hexview.ViewErr;
import std.Env;
import std.io.BufferedWriter;

pub fn main(env: &Env) -> void ! ViewErr {
    var output: [4096]u8 = @zero;
    let buffer = BufferedWriter.init(env.stdout, &mut output[..]);
    {
        errdefer { buffer.discard(); }
        var row: [16]u8 = @zero;
        var view = try View.init(buffer.writer(), &mut row[..]);
        try view.feed("Hello, Ingot!\n");
        try view.finish();
    }
    try buffer.finish();
}
```

Finish the view first to render any short row. Then finish the writer
to deliver pending output. A write error can surface at either step.
Call `buffer.flush()` between feeds if the reader needs to see complete
rows before supplying more input. Flushing the writer leaves any partial
input row in the view.

## Rendering benchmark

Run the [benchmark](../../scripts/bench_hexview.py) from the repository
root on macOS with Python 3.9 or later.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_hexview.py
python3 scripts/bench_hexview.py --kib 2048 --width 256
```

The script appends 13 input bytes to each requested size to exercise a
short last row at the widths below. It runs one optimized executable in
all three modes, with cached regular files for stdin and stdout. Each
mode gets one warm-up, then six timed runs covering all six orders.
The timer includes process launch through exit. The script checks status,
stderr and every output byte against a Python reference outside the timer.

These medians are from an Apple M4 Pro running macOS 27.3.1 with LLVM
22.1.8. Throughput counts input bytes. A separate build counts stdout
`write(2)` attempts in a temporary copy of `std`. Peak RSS comes from
`wait4` on the uninstrumented warm-up.

| Input bytes | Width | Mode | Median ms | MiB/s | Writes | Peak KiB |
|---:|---:|---|---:|---:|---:|---:|
| 65,549 | 16 | Direct | 33.81 | 1.85 | 28,680 | 1,456 |
| 65,549 | 16 | Buffered | 1.45 | 43.04 | 9 | 1,472 |
| 65,549 | 16 | Specialized | 1.36 | 45.92 | 9 | 1,472 |
| 2,097,165 | 16 | Direct | 1,046.20 | 1.91 | 917,512 | 1,472 |
| 2,097,165 | 16 | Buffered | 8.41 | 237.91 | 257 | 1,472 |
| 2,097,165 | 16 | Specialized | 5.92 | 338.00 | 257 | 1,472 |
| 2,097,165 | 256 | Direct | 100.84 | 19.83 | 81,935 | 1,472 |
| 2,097,165 | 256 | Buffered | 4.13 | 484.76 | 257 | 1,472 |
| 2,097,165 | 256 | Specialized | 4.42 | 452.60 | 257 | 1,472 |

Buffering accounts for the largest gain. At the default width, assembling
each row in scratch improved throughput by 42% on the larger fixture at
the same write count. That result motivates the specialized default. At
256 bytes per row, buffered native formatting was faster. The CLI keeps
both options available. Startup weighs heavily on the small fixture,
and a terminal or slow pipe can change the balance.
