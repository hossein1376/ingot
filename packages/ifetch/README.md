# ifetch

A bounded plaintext HTTP GET client in Ingot. Each request uses one
[IPv4 TCP connection](../../docs/std/net.md). The client accepts an
address and an origin-form request target, including an optional query.
It has no DNS lookup, TLS, redirect following, decompression or connection
pool. Use it with a known plaintext endpoint.

## Library

[`fetch(net, heap, addr, path, limits)`](main.ingot) returns an owned
`List[u8, Heap] ! FetchErr`. The caller must consume a successful body.
The library closes the stream on every path. If closing fails after a
successful transfer, the library releases the body and reports the
network failure.

```ingot
let limits = Limits.{ max_header_bytes: 65536, max_body_bytes: 8388608 };
let body = try fetch(env.net, env.heap, addr, "/data?q=1", limits);
defer { body.deinit(); }
let bytes = body.items();
```

The path must start with `/` and use printable ASCII without spaces or
`#`. The client sends percent escapes as supplied. It writes a GET
request with a numeric Host field, `Accept-Encoding: identity` and
`Connection: close`. It retries only the unwritten suffix after short
writes.

### Response contract

- The supported response versions are HTTP/1.0 and HTTP/1.1. The client
  expects a single final response. It reports a non-2xx status as
  `.status(code)`. It rejects unsolicited partial content (206).
- Status, headers, chunk framing and trailers share a positive
  `max_header_bytes` budget, including CRLFs. The parser rejects
  malformed lines, conflicting or repeated length and transfer fields,
  and unsupported codings. Field names are case-insensitive.
- A 204 response has an empty body. A single decimal Content-Length
  delimits an exact number of bytes. HTTP/1.1 chunked responses use
  hexadecimal chunk sizes, a terminating zero chunk and a complete
  trailer section. Neither framing mode requires the server to close.
  Without framing, EOF terminates the body.
- The decoded body must fit `max_body_bytes`, which can be zero. The
  limit counts payload bytes. Allocation capacity, the reusable 8 KiB
  input buffer and metadata storage are additional memory costs.
  Numeric overflow, a limit violation, a truncated frame, a network
  error or an allocation failure discards the partial result.

The [library tests](tests.ingot) inject fragmentation and errors.
The [native driver tests](../../crates/driver/tests/tcp/ifetch.rs)
use independent loopback servers and verify the request, binary
payloads, response framing and cleanup in both native modes.

```sh
target/release/ingot test packages/ifetch
target/release/ingot test --opt packages/ifetch
cargo test --locked --release -p ingot-driver --test tcp -- ifetch
```
