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

## Command-line use

Build the [CLI](../../examples/jsonlcheck/main.ingot) from the repository root.

```sh
target/release/ingot build examples/jsonlcheck -o target/jsonlcheck
printf '{"id":1}\n{"id":2}\n' > target/events.jsonl
printf 'true\n\nnull' > target/flags.jsonl
target/jsonlcheck --jobs 2 target/events.jsonl target/flags.jsonl
```

Each completed file prints a row to stdout with tab-separated path,
total records and invalid records, in argument order.

```text
target/events.jsonl	2	0
target/flags.jsonl	3	1
```

The blank line causes exit 2 and one diagnostic on stderr.

```text
jsonlcheck: target/flags.jsonl: line 2, byte 0: syntax error
```

```text
jsonlcheck [--jobs N] [--] FILE...
```

* `--jobs` accepts a positive decimal `i64` and defaults to 4. The last
  occurrence wins. The first operand or `--` ends option parsing.
* `-` names a file. Empty paths and paths containing tab or LF are
  invalid. The CLI checks repeated paths separately. It rejects
  directories, special files and final symlinks.
* A file error replaces that file's summary and first issue with one
  diagnostic. Validation continues for the other files. A failed
  stdout write stops delivery and can leave a prefix of the output.
* When stdout is a regular file, the CLI checks every input for an
  alias before printing any rows. This includes hard links in later
  batches. It closes the probes, stores failed probes for ordered
  reporting and reopens the remaining paths for validation. Keep paths
  stable during the run. Shell redirection can truncate a file before
  the program starts.

| Exit | Meaning |
| ---: | --- |
| 0 | All inputs valid |
| 2 | At least one invalid record |
| 3 | Allocation failure |
| 4 | Invalid arguments |
| 5 | Output failure or an input aliases stdout |
| 6 | File error, record count overflow or cancellation |

Output failure takes precedence over allocation failure, then file
errors, then invalid records.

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
One dispatcher runs the parsing tasks. [I/O helpers](../../docs/std/sched.md#file-and-stream-io)
can read while another task parses. Opening a file or parsing a very long
record can still delay other tasks.

Run the [library tests](tests.ingot) with a fixed scheduling seed to
repeat a run in either compiler mode.

```sh
target/release/ingot test --seed 42 packages/jsonlcheck
target/release/ingot test --opt --seed 42 packages/jsonlcheck
```

## Benchmark

```sh
cargo build --locked --release --bin ingot
scripts/bench_jsonlcheck.py --rounds 6
```

The [driver](../../scripts/bench_jsonlcheck.py) builds the optimized
CLI, warms each configuration once and rotates the job counts between
rounds. Wall time covers process startup through exit, including file
identity checks, reads from cached files and writes to regular files.
The driver checks exit status, summaries and diagnostics after timing.
It also reports child CPU time and peak resident memory from `wait4`.

These are local arm64 macOS medians over six rounds. Wall times are in
milliseconds. The last two columns compare median peak RSS in MiB.

| Input | Records | 1 job | 4 jobs | 16 jobs | MiB/s at 4 | RSS at 1 | RSS at 16 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| One record per file | 256 | 10.19 | 9.99 | 9.82 | 1.27 | 1.62 | 1.62 |
| Events | 65,536 | 25.34 | 25.24 | 25.36 | 128.75 | 1.59 | 2.30 |
| Objects at depth 64 | 2,048 | 15.93 | 16.09 | 16.07 | 47.70 | 1.64 | 2.83 |
| Three invalid lines in four | 32,768 | 13.93 | 14.17 | 14.20 | 105.89 | 1.64 | 2.81 |
| Uneven files | 1,924 | 22.41 | 22.47 | 22.51 | 537.46 | 1.73 | 2.41 |

Each case after the first uses 16 files. Invalid records cover blank
lines, overflowing exponents and collection depth 65. The uneven set
mixes files containing 32 KiB strings with smaller event files.

At four jobs the event case processed 2.60 million records per second.
Going from one job to sixteen changed elapsed time by less than 4% on
every input. The single worker interleaves tasks on one thread. More
jobs can keep more stacks and buffers live. Peak RSS for deep objects
rose by 1.19 MiB at sixteen jobs.

Separate four-job builds fill each child stack with a known byte before
each new task starts, including on reuse. At task exit, the dispatcher
measures the distance from the stack top to the lowest changed byte.
The maximum observed distance is a lower bound on actual stack use.
Unwritten space and bytes matching the fill pattern can escape detection.
The timed builds omit the probe because it touches every reserved page.

| Input | Fast build, bytes | Optimized build, bytes |
| --- | ---: | ---: |
| One record, events or uneven files | 318,176 | 28,704 |
| Objects at depth 64 | 707,792 | 60,448 |
| Mixed invalid lines | 582,416 | 57,840 |

Both modes completed these workloads with the default 1 MiB task stack.
The depth-64 result leaves little room to reduce that budget in fast
builds. See [task stacks](../../docs/std/sched.md#task-stacks) for the
manifest setting and guard behavior.
