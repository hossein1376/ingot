# iechod

This binary TCP echo server uses [linear streams](../../docs/std/net.md)
and Ingot's [cooperative scheduler](../../docs/std/sched.md#tcp-readiness).
One OS thread dispatches the tasks. In concurrent mode a waiting peer
suspends only its own task. The server echoes bytes without framing,
decoding or delimiter handling.

## Command-line use

Build the [CLI](../../examples/iechod/main.ingot) with the release
compiler. Start a server that accepts one connection and echoes until
the client closes its sending side.

```sh
target/release/ingot build examples/iechod -o target/iechod
target/iechod --connections 1
```

The server prints the bound port followed by a newline on stdout.
From another terminal, `printf 'hello\n' | nc -w 2 127.0.0.1 9000`
sends one line and displays the echo. Use `--listen 127.0.0.1:0`
to ask the OS for a free port and substitute the announced number
for `9000`.

| Option | Meaning |
| --- | --- |
| `--listen IPv4:PORT` | Four decimal octets and a port from 0 to 65535. Defaults to `127.0.0.1:9000`. |
| `--mode concurrent\|sequential` | Defaults to cooperative concurrent serving on a single worker. |
| `--max-clients N` | At most this many active sessions in concurrent mode. Defaults to 256. |
| `--yield-bytes N` | Explicitly yield after echoing this many bytes. Defaults to 65536. |
| `--connections N` | Stop accepting after N sessions and let them finish. |
| `--duration-ms N` | Cancel admission and open sessions at a cooperative deadline, then join the tasks and close the listener. |

Numeric limits are positive decimal `i64` values. Durations must fit
in nanoseconds, up to 9223372036854 ms. The last occurrence of an
option wins. Choose at most one of `--connections` and `--duration-ms`.
Without either, the server runs indefinitely. A deadline can interrupt
a partially echoed stream.

A drained run or an expected deadline exits 0. Diagnostics go to stderr.
Exit statuses are 3 for allocation failure, 4 for usage, 5 for the port
announcement, 6 for listener or admission failure or unexpected
cancellation, and 7 for a reported close failure.

## Library

[`serve(listener, heap, config)`](main.ingot) borrows a `TcpListener`
for the duration of the service. The caller still owns the listener
and closes it after the call. Each successful accept transfers a
`TcpStream` into exactly one session. Both modes use the same echo loop.

| `Config` field | Contract |
| --- | --- |
| `mode` | `.sequential` finishes one peer before accepting the next. `.concurrent` runs one scoped task per admitted session. |
| `max_clients` | Positive limit on concurrent sessions. A TCP handshake can finish in the OS backlog before admission. |
| `connections` | `.some(n)` accepts exactly `n > 0` peers on success and drains them before returning. `.none` runs until cancellation or failure. |
| `yield_bytes` | Positive number of echoed bytes between explicit yields. Parking on I/O can let peers run sooner. |

Each session retains one 8192-byte buffer and writes the entire valid
prefix before reading again. A backlogged write bounds how far the
server can read ahead. EOF, a read failure or a write failure ends only
that session. The session closes its stream even when canceled. The
caller can cancel the enclosing scope to interrupt both admission and
active sessions.

### Admission and shutdown

In concurrent mode each accepted peer reserves one slot until the
parent receives its completion. A completed session can release a slot
while older peers remain active. At any instant the number of active
sessions plus unread completions is bounded by the capacity. The queue
has exactly that many slots, so even during cancellation a closing
worker can publish its one result without waiting for the parent.
The parent releases the queue only after the scope has joined every
worker. Finite runs cap the capacity by the total requested count.

Invalid configuration fails before admission. Allocation or listener
errors stop the server. A reset during accept can be retried without
counting a new session. On normal drain the server reports any stream
close failure. Cancellation returns `.canceled` after cleanup.

The [driver tests](../../crates/driver/tests/tcp.rs) check admission,
reuse, draining, disconnects and cancellation with live local clients
in both native modes. Run them with
`cargo test --locked --release -p ingot-driver --test tcp`.

## Benchmark

Run [`scripts/bench_iechod.py --rounds 5`](../../scripts/bench_iechod.py)
after building `target/release/ingot`. The script compiles the CLI
and starts a fresh process on an ephemeral loopback port for each run.
The full benchmark needs room for over 256 open descriptors per process.
`--quick` skips the two 256-client checks. Repeated stress runs can
temporarily exhaust local ephemeral ports while sockets are in `TIME_WAIT`.

The figures below are local medians on an Apple M4 Pro running macOS.
Each mode had one warm-up and five measured runs in alternating order.
An independent Python asyncio client verifies the payload and EOF of
each normal session. Wall time includes client connections, transfers
and teardown after the server announces its port. CPU time and peak
resident memory come from Darwin `wait4` for the entire server process.
Client overhead and the local TCP stack affect these results.

### Binary round trips

Each run sends 1,024 tagged 16 KiB requests divided equally among the
clients. A client waits for the full echo before its next request. Rate
counts 16 MiB of payload once. Latency measures from write to full echo
and excludes connection setup. The table gives medians of the per-run
median and nearest-rank 99th percentile.

| Clients | Mode | Wall ms | MiB/s | p50 ms | p99 ms | CPU ms | Peak MiB |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | sequential | 44.27 | 361.44 | 0.040 | 0.059 | 8.04 | 1.44 |
| 1 | concurrent | 42.96 | 372.45 | 0.038 | 0.061 | 7.91 | 1.48 |
| 16 | sequential | 43.90 | 364.48 | 0.039 | 13.457 | 7.76 | 1.44 |
| 16 | concurrent | 13.44 | 1190.85 | 0.183 | 0.291 | 8.38 | 1.95 |
| 256 | sequential | 62.31 | 256.79 | 0.057 | 22.912 | 10.49 | 1.44 |
| 256 | concurrent | 25.77 | 620.82 | 1.765 | 3.916 | 13.98 | 5.06 |

A simultaneous burst of 256 connections sometimes overflowed the
sequential listener's 128-entry backlog. Both modes limit the number
of clients waiting for their first echo to 96. Wall time includes this
queue. A separate untimed check holds 256 sessions open on the concurrent
server, verifies a second echo on every stream and then closes them.

Sequential mode serves an admitted peer exclusively, so most of its
requests finish quickly. Other clients pay the wait on their first
request. With 256 clients, sharing the worker increased median latency
and peak memory while raising throughput 2.42× and cutting p99 by 83%.

### Reconnects and slow clients

Sixteen clients each open 32 sessions. Every fourth session forces a
reset after a verified echo. Both modes completed all 512 sessions,
including the 128 abrupt disconnects, with the server limited to 64
file descriptors. This exercises descriptor reuse and recovery.

| Mode | Sessions/s | p50 ms | p99 ms | CPU ms | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| sequential | 11911 | 1.057 | 1.561 | 8.12 | 1.44 |
| concurrent | 16471 | 0.217 | 0.488 | 11.18 | 1.95 |

The last two cases confirm the first session with a handshake echo.
That client stays idle or queues 8 MiB and delays reading. A second
client sends a probe 100 ms before the first is released. The slow
reader also verifies the entire delayed echo.

| First peer | Mode | Probe ms | CPU ms | Peak MiB |
| --- | --- | ---: | ---: | ---: |
| Idle | sequential | 101.007 | 4.57 | 1.44 |
| Idle | concurrent | 0.131 | 4.24 | 1.52 |
| Slow reader | sequential | 108.256 | 9.50 | 1.44 |
| Slow reader | concurrent | 0.137 | 9.45 | 1.52 |
