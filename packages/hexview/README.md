# Incremental hex rendering

[`hexview.View`](main.ingot) writes a hex dump to a borrowed `std.io.Writer`.
Supply one mutable byte slice as scratch space. Its length sets the number
of input bytes per row. The renderer uses no heap allocation.

## Using the library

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
| `.width` | A constructor received an empty scratch slice. |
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
