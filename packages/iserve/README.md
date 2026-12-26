# iserve

Serve one preopened regular file at `/file` over plaintext HTTP/1.1.
Every request uses a fresh connection. The service never turns a
request target into a filesystem path.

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
cargo test --locked --release -p ingot-driver --test tcp -- iserve
```
