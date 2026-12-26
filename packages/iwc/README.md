# iwc

Count lines, words and bytes in an arbitrary byte stream. A line counts
one LF. A word is a maximal run of bytes other than ASCII space or
0x09 through 0x0d. NUL and invalid UTF-8 are ordinary word bytes.
There is no locale lookup, decoding or extra LF at EOF.

## Library

All three paths in [main.ingot](main.ingot) return the same `Summary`.

- `scan(data)` makes one scalar pass.
- `partitioned(data, width, scratch)` fills one slot per nonempty chunk
  with `par for`, then merges the slots in input order. It needs
  `ceil(data.len / width)` caller-provided slots.
- `chunked(data, width)` passes `data.chunks(width)`, the empty summary,
  `scan` and a binary combiner to `std.par.map_reduce`.

Both partitioning APIs reject nonpositive widths. A short scratch slice
fails before any slot is written. Neither operation retains input data.

Start with `var total: Summary = @zero;` and append consecutive block
summaries with `try total.merge(next);`. Empty blocks are neutral.
When both sides are nonempty, add the counts and subtract one word
exactly when the left block ends and the right block begins in a
word. Keep the leftmost and rightmost edge bits. The result summarizes
the concatenated bytes, so regrouping adjacent pieces is valid even
when a single word spans every piece. Order matters.

Each count within a slice fits its length. Streaming sums use `u64`
and fail with `.overflow` before changing the total. Merge expects
summaries of actual byte sequences.

Run `ingot test packages/iwc` and `ingot test --opt packages/iwc`.
