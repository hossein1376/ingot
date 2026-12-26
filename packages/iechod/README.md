# iechod

A binary TCP echo server using [linear streams](../../docs/std/net.md)
and Ingot's [cooperative scheduler](../../docs/std/sched.md#tcp-readiness).
One OS thread dispatches the tasks. A waiting peer suspends only its
own task. There is no framing, decoding or delimiter handling.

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
