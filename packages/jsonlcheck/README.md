# Checking JSON Lines in Ingot

The [library](main.ingot) validates a list of regular files. A record is
one JSON value on a physical line. LF ends a line, a final nonempty
fragment counts as a line and a trailing LF adds no extra record. An
empty file has zero records. Blank lines are invalid. CR before LF is
JSON whitespace and remains part of the input for byte offsets.

The [JSON parser](../json/README.md#values) validates UTF-8, permits up
to 64 nested containers, accepts signed 64-bit integers and requires
finite binary64 values for fractional or exponent forms. Each successful
parse releases its tree before reading the next line. A syntax or range
error counts once and validation continues with the next line.

## Using the library

In a caller under `examples/`, add the package to `ingot.toml`.

```toml
name = "client"

[deps]
jsonlcheck = { path = "../../packages/jsonlcheck" }
```

The callback runs on the calling task. Its index starts at zero and
identifies the operand even when the same path occurs several times.

```ingot
import jsonlcheck;
import std.Env;

pub fn main(env: &Env) -> u8 {
    var status: u8 = 0;
    let record = fn [&mut status](i: i64, r: jsonlcheck.Report) -> bool {
        if let .some(_) = r.error {
            status.* = 6;
        } else if r.invalid != 0 && status.* == 0 {
            status.* = 2;
        }
        return true;
    };
    jsonlcheck.check(env.fs, env.heap, env.args[1..], 4, record) catch _ => {
        return 1;
    };
    return status;
}
```

* `Report.total` and `Report.invalid` count classified records. The
  optional `first` issue has a one-based line number, a zero-based byte
  offset within that line and a kind of `.syntax` or `.range`. At an
  unexpected end of line the offset equals the line length.
* `Report.error` describes a failed open, a non-regular file, a read,
  close or per-file allocation failure, or count overflow. Counts and
  the first issue still describe the classified prefix. Later files
  get their own reports.
* `check` rejects nonpositive job counts and accepts an empty path list.
  Failure to allocate the channel or result slots returns `.alloc`.
  Returning false from the callback stops delivery with `.callback`.
  Cancellation can stop a batch with `.canceled`. Earlier callbacks
  remain effective.

## Scheduling and memory

Each batch starts at most `min(jobs, remaining paths)` scoped tasks.
They read through [LineReader](../../std/io.ingot), yield every 64 lines
and send indexed reports through a channel with room for the entire
batch. The caller drains the channel into reusable slots, waits for
scope exit and delivers the batch in input order. A slow file can
delay its batch. Workers close their handles before callbacks begin.
Scope cleanup waits for canceled workers before releasing the channel.

Live storage scales with the batch width and the largest line and parse
tree in each active file. Each task has a [guarded stack](../../docs/std/sched.md#task-stacks).
The scheduler uses one OS thread. A blocking file operation or a very long
record can delay the other tasks.

Run the [library tests](tests.ingot) with a fixed scheduling seed to
repeat a run in either compiler mode.

```sh
target/release/ingot test --seed 42 packages/jsonlcheck
target/release/ingot test --opt --seed 42 packages/jsonlcheck
```
