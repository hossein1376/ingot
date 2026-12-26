# iserve

Serve one preopened regular file at `/file` over plaintext HTTP/1.1.
Every request uses a fresh connection. The service never turns a
request target into a filesystem path.

## Command-line use

Build the [server](../../examples/iserve/main.ingot) and the
[client](../../examples/ifetch/main.ingot) from the repository root.
Start the server in one terminal and run the client in a second one.

```sh
target/release/ingot build examples/iserve -o target/iserve
target/release/ingot build examples/ifetch -o target/ifetch
target/iserve --bind 127.0.0.1:8080 --connections 1 --file README.md

# Second terminal
target/ifetch 127.0.0.1:8080 /file
```

The only stdout output from `iserve` is the decimal listening port and
a newline. The default bind address is loopback. There is no encryption
or authentication. Anyone who can connect can read the selected file.

| Option | Default | Meaning |
| --- | --- | --- |
| `--file PATH` | required | Open this regular file once. |
| `--bind IPv4:PORT` | 127.0.0.1:0 | Port zero asks the OS for a free port. |
| `--mode MODE` | pooled | Choose `sequential`, `sync` or `pooled`. |
| `--max-clients N` | 256 | Limit concurrent sessions. |
| `--timeout-ms N` | 30000 | Give each admitted connection this much time. |
| `--connections N` | unlimited | Stop accepting after N connections and drain them. |
| `--duration-ms N` | unlimited | Cancel the listener task and sessions after N milliseconds, then wait for cleanup. |

Numeric limits must be positive. Choose at most one of `--connections`
and `--duration-ms`. A connection counts even if its request fails.
For pooled reads, [`INGOT_IO_WORKERS`](../../docs/std/sched.md#positional-file-reads)
sets the number of I/O helpers independently of the client limit.
Use 1 through 16 helpers. The default is 4. An invalid setting makes
the first pooled read fail, which can truncate a response after the
server has sent its headers.

A normal drain or timed shutdown returns zero. Diagnostics go to stderr.
Exit status 2 indicates an input file error, 3 an allocation failure,
4 invalid usage, 5 an output error, 6 a network error and 7 a close
failure. An individual disconnect or request timeout ends that session.

## Library

[`serve(listener, file, clock, heap, config)`](main.ingot) borrows a
`TcpListener`, a [`ReadAtFile`](../../docs/std/fs.md#positional-reads)
and a clock. The caller closes the listener and file after `serve`
returns. The service queries the file length once at startup. Use a
file whose contents will remain stable.

| `Config` field | Behavior |
| --- | --- |
| `mode` | `.sequential` handles one connection at a time. `.sync` admits concurrent clients with direct reads. `.pooled` admits concurrent clients with task-aware reads. |
| `max_clients` | Positive upper bound on concurrent sessions. Connections may wait in the OS backlog before admission. |
| `connections` | `.some(n)` accepts a positive number of peers, then drains them. `.none` serves until cancellation or a listener failure. |
| `timeout_ms` | Positive deadline in milliseconds for each admitted session, including the request and response. |

The two concurrent modes reuse the [bounded admission design](../iechod/README.md#admission-and-shutdown).
A slow peer retains a slot. Other slots can be reused as their sessions
finish. A session writes each chunk completely before reading more.
Backpressure therefore bounds the amount of file data held per client.
Each transfer uses a 64 KiB payload buffer regardless of the file size.

A timeout cancels the session and waits for its task to finish. The
[pool](../../docs/std/sched.md#positional-file-reads) lets other clients
and timers run during a read. A submitted read must finish before the
session can release its buffer. A synchronous read can delay the entire
scheduler. Deadlines are cooperative.

### Request and response rules

The server accepts one bounded request head with CRLF line endings and
a single Host field. Host accepts ASCII labels with an optional decimal
port from 1 through 65535. A single Content-Length of zero is permitted.
The server rejects Expect and Transfer-Encoding. `GET /file` sends binary
bytes. A query changes the target and receives 404. `HEAD /file` sends
the same Content-Length and no body. Each response includes
`Connection: close`. There is no keep-alive, upload or range support.

| Status | Meaning |
| --- | --- |
| 200 | Exact `/file` target and a supported method |
| 400 | Malformed request, invalid Host, unsupported version or request body framing |
| 404 | A different path |
| 405 | Unsupported method. The Allow field lists GET and HEAD. |
| 431 | Request head exceeds 8192 bytes |

Error responses have zero-length bodies. The length on success is the
startup size. Growth past that length is ignored. If the file shrinks
or a read fails after the server sends its headers, it closes the
connection early. Clients must check the promised byte count.
Concurrent writes can change the bytes within the advertised range.

### Focused checks

The [native tests](../../crates/driver/tests/tcp/iserve.rs) use
independent TCP clients and the [Ingot HTTP client](../ifetch/README.md).
They check exact bytes, incomplete requests, errors, timeouts and
file changes in both native modes.

```sh
target/release/ingot test packages/iserve
target/release/ingot test --opt packages/iserve
target/release/ingot test examples/iserve
target/release/ingot test --opt examples/iserve
cargo test --locked --release -p ingot-driver --test tcp -- iserve
```

## Benchmark

Run [the macOS benchmark](../../scripts/bench_iserve.py) after building
`target/release/ingot`.

```sh
scripts/bench_iserve.py --rounds 9 --workers 4
```

An independent Python client checks response status, Content-Length,
exact bytes and EOF on completed downloads. Each run starts a new
server on loopback. The benchmark rotates the three modes and discards
one warm-up per case and mode. The numbers below are medians of nine
rounds on an Apple M4 Pro with four I/O helpers in pooled mode.

- **Single**, **small** and **bulk** fetch one 8 MiB file, 128 copies
  of a 16 KiB file and 16 copies of a 4 MiB file respectively. Requests
  start concurrently. Recently written files exercise the filesystem cache.
- **Slow** starts an 8 MiB GET and pauses the reader for 100 ms after
  receiving its headers. A second client times HEAD while the first
  transfer is backpressured.
- **Delayed** times HEAD after the first GET enters an 80 ms storage stall.
  **Saturated** starts 32 concurrent 16 KiB downloads with 10 ms per read,
  exceeding the 16 outstanding reads the pool permits.
- **Resets** abandons 256 connections just after headers, then checks a
  complete GET. The server admits up to eight concurrent connections.
  The descriptor samples are taken at requests 16 and 256.
- **Shutdown** sets a 30 ms server deadline during an 80 ms read.
  The timer measurement shows when the dispatcher signals the timer,
  relative to receipt of the port announcement. The connection can stay
  open until the outstanding read returns.

Delayed, saturated and shutdown use a temporary copy of `std` with a
sleep at the first `pread` of each request. Markers on stderr identify
read entry and timer wakeup. These are controlled delays. They do not
estimate the latency of a particular storage device. Other cases use
the ordinary CLI build.

Wall time covers the client workload after port announcement. CPU time
and peak resident memory cover the server process through exit. Rate is
verified payload per wall second. The p50 and nearest-rank p95 columns
measure requests within each round, ending at headers for resets and EOF
for completed downloads. For slow and delayed the single sample is the
HEAD probe. For shutdown it is the timer wakeup.

| Case | Mode | Wall ms | MiB/s | p50 ms | p95 ms | CPU ms | Peak MiB | FDs |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| single | sequential | 2.57 | 3117.64 | 2.43 | 2.43 | 2.75 | 1.56 | — |
| single | sync | 2.57 | 3108.00 | 2.46 | 2.46 | 2.67 | 1.59 | — |
| single | pooled | 2.91 | 2750.48 | 2.79 | 2.79 | 3.89 | 1.69 | — |
| small | sequential | 8.76 | 228.31 | 5.52 | 5.94 | 3.17 | 1.56 | — |
| small | sync | 9.23 | 216.73 | 5.86 | 6.12 | 5.83 | 14.00 | — |
| small | pooled | 9.47 | 211.24 | 6.10 | 6.48 | 7.00 | 14.06 | — |
| bulk | sequential | 14.44 | 4433.07 | 7.90 | 13.67 | 9.27 | 1.56 | — |
| bulk | sync | 17.28 | 3703.16 | 16.45 | 17.02 | 10.01 | 3.47 | — |
| bulk | pooled | 18.28 | 3501.83 | 17.47 | 17.94 | 17.11 | 3.56 | — |
| slow | sequential | 110.94 | — | 107.83 | 107.83 | 7.92 | 1.56 | — |
| slow | sync | 109.43 | — | 0.59 | 0.59 | 8.37 | 1.72 | — |
| slow | pooled | 111.11 | — | 0.61 | 0.61 | 10.15 | 1.83 | — |
| delayed | sequential | 85.70 | — | 84.85 | 84.85 | 3.11 | 1.56 | — |
| delayed | sync | 83.85 | — | 83.04 | 83.04 | 3.20 | 1.59 | — |
| delayed | pooled | 84.82 | — | 0.41 | 0.41 | 3.21 | 1.83 | — |
| saturated | sequential | 395.19 | 1.27 | 204.21 | 380.75 | 6.06 | 1.56 | — |
| saturated | sync | 395.68 | 1.26 | 201.70 | 381.35 | 7.10 | 4.95 | — |
| saturated | pooled | 99.47 | 5.03 | 55.39 | 96.46 | 7.59 | 5.02 | — |
| resets | sequential | 41.19 | — | 0.15 | 0.21 | 8.14 | 1.56 | 6/6 |
| resets | sync | 41.41 | — | 0.15 | 0.22 | 9.69 | 1.59 | 6/6 |
| resets | pooled | 43.43 | — | 0.16 | 0.23 | 12.56 | 1.69 | 6/6 |
| shutdown | sequential | 83.54 | — | 83.12 | 83.12 | 3.07 | 1.59 | — |
| shutdown | sync | 84.98 | — | 84.68 | 84.68 | 3.06 | 1.62 | — |
| shutdown | pooled | 84.96 | — | 31.02 | 31.02 | 3.42 | 1.72 | — |

The two concurrent modes kept the HEAD probe below 1 ms with a slow
network reader. With a stalled file read, only pooled mode did so.
The 30 ms shutdown timer fired after 31.02 ms in pooled mode, but the
connection drained after 84.96 ms. The worker still had to release
the borrowed buffer. Both descriptor samples were six in each mode.

Four helpers finished the saturated workload in about a quarter of the
time of direct reads. On cached bulk transfers the pool delivered 5.4%
less throughput than concurrent synchronous reads and used 71% more
server CPU time. The default favors responsiveness during storage stalls.
