# ipack

An independent-block compressor and decompressor in Ingot. The IPK1
format uses literals and backward references within each block. The
decoder needs no dictionary from an earlier block.

## IPK1 format

All multibyte integers are unsigned little-endian. A stream starts
with the four ASCII bytes `IPK1`, followed by zero or more records.
Each record contains a 32-bit raw length, a 32-bit stored length, and
exactly that many stored bytes. The end marker is two zero lengths.
EOF must immediately follow it. An empty stream takes 12 bytes.

A data record requires `1 <= stored <= raw <= 262144`. Equal lengths
mean the payload is verbatim. Shorter payloads are sequences of tokens.

| Tag byte | Following data | Decoded bytes |
| --- | --- | --- |
| 0–127 | `tag + 1` literal bytes | Copy the literal bytes unchanged. |
| 128–255 | A 16-bit distance | Copy `tag - 128 + 4` bytes from that far back. |

The distance must be positive and at most the number of bytes already
decoded in the current block. Copy forward one byte at a time so a match
can repeat its own prefix. For example, `00 61 ff 01 00` produces 132
copies of `a`. The token sequence must consume the entire stored payload
and produce exactly the raw length. The format has no checksum, so
structurally valid changes to payload bytes can go undetected.

## Library

[`encode(src, dst, table)`](main.ingot) accepts one nonempty block and
returns the number of stored bytes. Supply at least `src.len` bytes of
output and 65,536 `u32` scratch entries. The encoder clears the table
per block, looks up the most recent candidate for each four-byte prefix
and checks the bytes before extending the match. It stores the original
bytes whenever token encoding would be as large or larger.

`decode(src, dst)` takes the stored bytes and an output slice of exactly
the advertised raw length. On failure the output may hold a partial
prefix. Both block APIs use caller-supplied storage.

`compress` and `decompress` accept a borrowed reader, a borrowed writer
and two 256 KiB byte buffers. Compression also needs the table, giving
768 KiB of scratch space for compression and 512 KiB for decompression.
The compressor fills each block before encoding, except the last one.
The decoder checks each block before writing it. Earlier output can
remain if a later record fails. Neither call closes the streams.

## Ordered pipeline

[`ipack.pipeline.run`](pipeline.ingot) borrows a positional input and
a writer. It rejects a shared file identity before writing and uses the
size observed at entry. Keep that input stable until return. Short reads
are retried and an unexpected EOF is a read error. The decoder checks
record lengths sequentially so workers only read bounded payloads.

Choose `jobs` from 1 to 64. Each admitted block holds a credit until
its output has been written in order. The window reuses heap buffers
at `sequence % jobs` and allocates them on first use. Payload storage
is at most 768 KiB per credit for compression or 512 KiB per credit
for decompression, independent of input length. The runtime also needs
task storage, channel slots and stacks.

Each worker reads at its own offset, joins the computation borrowing its
slices and sends the owned buffers back once. Even if the writer fails,
the completion queue can hold one result per credit. Scope exit cancels
and drains outstanding work before the queue and window release their
buffers. Output can contain a prefix on error. Invalid records never
contribute output. A writer error can leave part of a valid record.

On success, `blocks` counts emitted records, `peak_live` counts the
largest admitted window, and `peak_reorder` counts the largest number
of received results waiting for an earlier block. The latter stays
below `jobs` even if the very first read stalls.

## Scalar baseline

The [fixture](../../crates/driver/tests/data/ipack_scalar/main.ingot)
and [independent decoder](../../scripts/bench_ipack.py) check the
stream format. The [native vectors](../../crates/driver/tests/test_cmd/ipack.rs)
exercise overlapping matches, the maximum distance, truncated input,
invalid lengths and references across block boundaries.

On an Apple M4 Pro the initial scalar build produced these medians for
8 MiB inputs over three rounds after one warm-up. Times include process
startup, cached input and writing to a temporary file. Rates count raw
bytes in both directions. Stored size includes the header, block lengths
and end marker.

| Input | Stored | Compress MiB/s | Decompress MiB/s |
| --- | ---: | ---: | ---: |
| Repeated text | 2.319% | 779.36 | 1298.96 |
| JSON Lines | 26.535% | 729.18 | 1129.98 |
| Binary records | 63.409% | 589.96 | 946.47 |
| Pseudorandom | 100.003% | 165.58 | 2283.81 |
| Mixed blocks | 65.247% | 260.01 | 1464.59 |

```sh
target/release/ingot test packages/ipack
target/release/ingot test --opt packages/ipack
cargo test --release --locked -p ingot-driver --test test_cmd -- ipack
scripts/bench_ipack.py --rounds 3 --mib 8
```
