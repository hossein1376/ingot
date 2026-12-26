# TCP connections, listeners and streams

The [network capability](../../std/net.ingot) in [`Env`](env.md)
opens IPv4 TCP listeners and outgoing streams. A normal process supplies the address
explicitly. [Test environments](env.md) allow only loopback (127/8),
including when the process has other interfaces. The public API has
no platform descriptor types.

## Opening and closing

`Ipv4Addr` holds four IP octets in address order and a numeric `u16`
port. `Ipv4Addr.loopback(port)` selects 127.0.0.1. Pass port zero to
ask the OS to choose a port, then use `listener.local_addr()` to find
the bound address.
`Ipv4Addr.parse(bytes)` accepts four decimal octets followed by a
colon and a decimal port in 0 through 65535. Leading zeros are decimal.
The parser returns `.none` for malformed input, signs, hostnames or
components outside their ranges.

```ingot
let listener = try env.net.listen(Ipv4Addr.loopback(0));
defer {
    listener.close() catch _ => {};
}
let port = listener.local_addr().port;
```

Both `TcpListener` and `TcpStream` are linear. Each successful accept
creates a separate stream that remains valid independently of its
listener. A successful `env.net.connect(addr)` also returns a linear
`TcpStream`. Move a handle into one task or transfer it to another owner.
The checker rejects sharing a handle between tasks. Calling `close`
consumes the handle even on error. Retrying a failed close could affect
a different socket after descriptor reuse.

The [transfer case](../../conformance/ownership/tcp_transfer.ingot)
moves a stream into a scoped task. The [negative cases](../../conformance/ownership/tcp_handles.ingot)
cover leaks, double close, use after close and sharing.

## Nonblocking operations

| Operation | Successful result |
| --- | --- |
| `listener.try_accept()` | `.some(stream)` or `.none` when no peer is ready |
| `stream.try_read(buf)` | `.some(n)` bytes placed in the prefix of `buf`, or `.none` when reading would block |
| `stream.try_write(bytes)` | `.some(n)` bytes accepted from the prefix, or `.none` when writing would block |

An empty buffer returns `.some(0)`. For a nonempty read, `.some(0)`
means the peer has finished sending. Both reads and writes can make
short progress. Advance by the returned count and retry only the
remaining bytes. A failure leaves the borrowed handle with its owner.

The [sequential fixture](../../crates/driver/tests/data/tcp_echo/main.ingot)
exercises the low-level operations against a real loopback client.

## Task-aware operations

`env.net.connect(addr)` starts one nonblocking connection. It can
finish immediately or park for write readiness. On macOS and Linux the runtime
then checks `SO_ERROR` to distinguish success from a pending error
such as `.refused`. A pending connection stays private to the call.
Failure or cancellation closes its descriptor. A caller that needs a
deadline can select on a child task's [completion](sched.md#selecting-on-task-completion)
and a timer. After canceling, always join and handle the result,
including a successful stream if the child already finished.

`listener.accept()` returns one owned stream. `stream.read(buf)` and
`stream.write(bytes)` return an `i64` count, with the same short-transfer
and EOF rules as the nonblocking methods. All three return errors through
`NetErr`. When a call would block, the [scheduler](sched.md#tcp-readiness)
parks the calling task. Other tasks can run, including timers.

Readiness only permits a retry. No socket operation consumes data on
behalf of a parked task. The call checks cancellation before the first
attempt and on retry and returns `.canceled` for a canceled scope. Bytes
transferred by previous calls remain transferred. Close is unconditional
and consumes the handle even in a canceled scope.

These are ordinary calls.
[Section 21](../03-concurrency.md#21-shared-state-and-communication) excludes direct I/O
arms from `select`. The [cancellation test](../../crates/driver/tests/data/tcp_park.ingot)
returns a stream from a canceled child and uses it in a fresh scope.
