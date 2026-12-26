# Following append-only logs in Ingot

[`ifollow`](main.ingot) reads one or more regular files from byte zero
and keeps polling the open descriptors for appended bytes. One scoped
task reads each file. A coordinator owns the writer and uses `select`
to wait for data or an idle deadline.

## Command-line use

Build the [CLI](../../examples/ifollow/main.ingot) from the repository root.

```sh
target/release/ingot build examples/ifollow -o target/ifollow
printf 'listening\n' > target/server.log
printf 'rea' > target/worker.log
target/ifollow --poll-ms 20 --idle-ms 2000 target/server.log target/worker.log &
pid=$!
sleep 0.2
printf 'dy\n' >> target/worker.log
wait "$pid"
```

The two output records contain a literal tab after the path. The second
line is `ready` even when a worker saw EOF between `rea` and `dy`.

```text
target/server.log	listening
target/worker.log	ready
```

```text
ifollow [--poll-ms N] [--idle-ms N] [--] FILE...
```

* `--poll-ms` defaults to 100. Without `--idle-ms` the CLI runs until
  interrupted or an error occurs. Both values are positive decimal
  milliseconds up to 9,223,372,036,854. The last occurrence wins.
* `--` or the first operand ends option parsing. `-` is a file name.
  The tag is the operand as supplied. Empty paths and paths containing
  tab or LF are invalid. [`Fs.open_node`](../../docs/std/fs.md) excludes
  directories, special files and final symlinks from the input set.
  Repeating a file follows it once per operand.
* The only delimiter is LF. Empty lines, CR, tabs, NUL and arbitrary
  bytes survive. Each output line is `path TAB content LF`. Order is
  preserved within one source. Across sources, the order depends on
  when messages arrive. An unterminated line stays pending across EOF.
  Normal idle shutdown emits each remaining nonempty fragment once in
  operand order, adding LF. Interrupts and errors can leave partial output.
* Idle time starts when all workers have reported EOF and the coordinator
  has handled their preceding data. A new burst, even without LF, restarts
  the wait after that worker catches up. Empty polls leave it alone.
  Data already queued when the deadline wins takes priority. There is
  no final rescan. Use an idle interval longer than the poll interval.
  An append after the last poll can escape observation.
* Files must be append-only. Rotation, replacement and truncation are
  outside this contract. Reads continue from the same opened file and
  offset. [I/O helpers](../../docs/std/sched.md#file-and-stream-io) let
  other tasks run during a transfer. An outstanding transfer can still
  delay shutdown, so timers provide no hard latency bound.

| Exit | Meaning |
| ---: | --- |
| 0 | Idle shutdown completed |
| 3 | Allocation failed |
| 4 | Invalid arguments |
| 5 | Output error or an input aliases stdout |
| 6 | Open, file type, read, close or cancellation error |

Diagnostics go to stderr. The startup check compares every open input
with the output, including hard links, before any worker may read. Shell
redirection with `>` can truncate a file before the program starts.

## Using the library

Add a path dependency on `packages/ifollow` relative to the caller's
`ingot.toml`. A minimal client can propagate `FollowErr` directly.

```ingot
import std.Env;
import std.time.Duration;
import ifollow.follow;
import ifollow.FollowErr;

pub fn main(env: &Env) -> void ! FollowErr {
    let paths = env.args[1..];
    let poll = Duration.from_nanos(20000000);
    let idle = Duration.from_nanos(2000000000);
    try follow(env.fs, env.clock, env.heap, env.stdout, paths, poll, .some(idle));
}
```

Pass `.none` for the idle argument to keep following. Errors that identify a source carry
its zero-based operand index. Cancellation ends the scoped workers,
including tasks blocked on a full queue or sleeping until the next
poll. Every worker closes its own file. A close error is reported if no
prior error took precedence.

Each worker sends an identity and waits for the coordinator to close
the startup gate. A four-slot channel then carries 8 KiB blocks by value
and an EOF marker at the end of each burst. The coordinator flushes its
16 KiB buffer after a block containing complete records. A caller using a
buffered destination is responsible for flushing that outer writer.
Memory includes the task stacks, the bounded channel and each source's
unfinished line. The coordinator releases fragment buffers larger than
8 KiB when their line ends. There is no fixed line length limit.

The [scheduler](../../docs/std/sched.md#selecting-on-channels) runs
these tasks cooperatively. The [Rocq model](../../proofs/core/channel.md#selecting-receives-and-timers)
covers ownership and registration cleanup for receive and timer rounds.
The file protocol and native code are tested separately.

## Benchmark

```sh
cargo build --locked --release --bin ingot
scripts/bench_ifollow.py
scripts/bench_ifollow.py --poll-ms 50
```

The [benchmark](../../scripts/bench_ifollow.py) builds the optimized
CLI on macOS. A quiet run measures startup through idle exit on empty
files and child CPU time over the same interval. An active run waits for
one start record per file, times a single append to the last file through
receipt on the pipe, then appends 32,768 binary records of 128 bytes
each across the files. Throughput includes the producer, polling and
pipe reader. Exit time runs from receipt of the last record until the
child exits. Peak RSS is for the active child. The driver checks every
byte and each source's order outside the throughput interval.

Local arm64 macOS results are medians of three runs after one warm-up
per file count, with a 250 ms idle interval. All times are in milliseconds.

| Files | Poll | Quiet wall | Quiet CPU | Append to pipe | Input MiB/s | Last record to exit | Peak MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 5 | 256.87 | 4.17 | 6.19 | 260.54 | 250.77 | 1.77 |
| 4 | 5 | 257.23 | 4.58 | 6.13 | 260.08 | 250.67 | 2.23 |
| 16 | 5 | 256.82 | 6.07 | 5.90 | 293.24 | 251.06 | 4.11 |
| 1 | 50 | 259.85 | 2.95 | 50.44 | 63.49 | 254.74 | 1.77 |
| 4 | 50 | 259.44 | 3.86 | 55.01 | 62.45 | 251.59 | 2.23 |
| 16 | 50 | 258.42 | 3.86 | 54.87 | 62.37 | 254.49 | 4.11 |

The probe follows initial output immediately, so it often waits nearly
a full poll interval. At 16 files the longer interval saved 2.21 ms of
quiet CPU and added about 49 ms to the probe. The 4 MiB burst includes
the wait for its first poll, which explains much of the rate difference.
These measurements describe short bursts on a local filesystem.
