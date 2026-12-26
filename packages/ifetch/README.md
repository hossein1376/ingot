# ifetch

A bounded plaintext HTTP GET client in Ingot. Each request uses one
[IPv4 TCP connection](../../docs/std/net.md). The client accepts an
address and an origin-form request target, including an optional query.
It has no DNS lookup, TLS, redirect following, decompression or connection
pool. Use it with a known plaintext endpoint.

## Command-line use

Build the [CLI](../../examples/ifetch/main.ingot) and supply an IPv4
address with a nonzero port and a path. These examples assume local
HTTP servers serving the same resource.

```sh
target/release/ingot build examples/ifetch -o target/ifetch
target/ifetch --timeout-ms 3000 127.0.0.1:8080 /data.json
target/ifetch --mirror 127.0.0.1:8081 127.0.0.1:8080 /data.json
```

| Option | Default | Meaning |
| --- | --- | --- |
| `--timeout-ms N` | 30000 | One positive time budget for connection, request and response across all sources. |
| `--max-header-bytes N` | 65536 | Positive metadata budget per response. |
| `--max-body-bytes N` | 8388608 | Maximum decoded bytes per response. Zero permits only an empty body. |
| `--mirror IPv4:PORT` | none | Start one more request for the same path immediately. |

Both servers receive the request path and query when racing. A mirror
can supply different content. Use interchangeable sources you trust.
The program writes only the first complete successful body selected,
without a newline or progress output. An error from one source lets
the other continue within the original deadline. If both fail, the
primary error determines the diagnostic. When several arms are ready
together, `select` can choose any of them, including the deadline.

The parent [waits for completion](../../docs/std/sched.md#selecting-on-task-completion)
and joins each child once. After success or timeout it cancels any
remaining work. A losing task may already own a complete body. The
parent releases that list as well. Budget memory for both responses
and their allocation capacity. The deadline is cooperative. Cleanup
and synchronous stdout writes can extend the process wall time.

| Exit | Meaning |
| ---: | --- |
| 0 | Wrote the complete response body |
| 2 | HTTP status, unsupported response, invalid framing, truncation or size limit |
| 3 | Allocation failure |
| 4 | Invalid invocation |
| 5 | Output failed, possibly after writing a prefix |
| 6 | Network failure or cancellation |
| 7 | Deadline expired |

Errors go to stderr. No response bytes reach stdout on a failed fetch.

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
target/release/ingot test examples/ifetch
target/release/ingot test --opt examples/ifetch
cargo test --locked --release -p ingot-driver --test tcp -- ifetch
```

## Benchmark

Run [the benchmark](../../scripts/bench_ifetch.py) on macOS with
`scripts/bench_ifetch.py --rounds 21` after building `target/release/ingot`.
It builds the CLI once, starts independent loopback servers and checks
the exact stdout, stderr and exit code of every invocation. Each mode
gets one warm-up per case. Measured rounds alternate which mode goes first.

Small and bulk serve 8 KiB and 1 MiB immediately. In the other cases,
the primary sends half of a 64 KiB body, then pauses for 50 ms, closes
early or waits for cancellation. The mirror waits 5 ms after sending
its headers before sending the body. The client has 200 ms in each case.

These results are from an Apple M4 Pro. Wall time includes process
launch, writing to a temporary file and exit. The p95 column uses the
nearest rank. Other measurements are medians. CPU time and peak resident
memory cover the client process. Throughput counts bytes written to
stdout per wall second. Sent estimates duplicate traffic by counting
payload submitted by both servers after successful writes, in multiples
of one body. It excludes headers and TCP overhead and can include data
the client never reads.

| Case | Mode | Result | p50 ms | p95 ms | CPU ms | Peak MiB | MiB/s | Sent |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Small | Single | OK | 2.63 | 4.76 | 1.27 | 1.48 | 2.97 | 1.00× |
| Small | Mirror | OK | 2.63 | 4.06 | 1.38 | 1.52 | 2.97 | 2.00× |
| Bulk | Single | OK | 3.13 | 3.33 | 1.76 | 3.52 | 319.12 | 1.00× |
| Bulk | Mirror | OK | 3.69 | 3.93 | 2.23 | 4.86 | 270.85 | 2.00× |
| Delayed | Single | OK | 56.50 | 58.04 | 2.72 | 1.70 | 1.11 | 1.00× |
| Delayed | Mirror | OK | 11.11 | 12.57 | 2.86 | 1.70 | 5.63 | 1.50× |
| Truncated | Single | Exit 2 | 3.35 | 3.81 | 1.60 | 1.59 | — | 0.50× |
| Truncated | Mirror | OK | 9.04 | 9.61 | 1.71 | 1.69 | 6.91 | 1.50× |
| Stalled | Single | Exit 7 | 207.37 | 211.04 | 3.63 | 1.56 | — | 0.50× |
| Stalled | Mirror | OK | 12.58 | 14.97 | 3.55 | 1.72 | 4.97 | 1.50× |

The mirror cut median latency by 80% for the delayed primary and
recovered both failed transfers. Neither single-source failure wrote
partial data. For a healthy 1 MiB response, racing took 18% longer,
raised median peak memory by 1.34 MiB and doubled the submitted
payload. The CLI uses a single source by default.
