# Mutable slices and byte operations

## Splitting and swapping

[SliceSplit.v](SliceSplit.v) follows [the slice methods](../../std/core.ingot)
after a successful bounds check. With length `n` and split point `m`,
`split_indices` proves that left index `i` names original slot `i` and
right index `j` names slot `m + j`. Together the two ranges cover exactly
`[0,n)` and cannot name the same slot. This holds at either endpoint and
for zero-sized elements even when all pointers coincide.

`split_storage` assumes valid address bounds and a nonnegative stride
that is a multiple of the alignment. It proves alignment, provenance,
address bounds and compatibility of the two exclusive byte ranges.
The empty tail keeps the parent pointer, avoiding a wrap at the limit
of the address space. For two nonempty byte ranges, `sibling_loans`
delegates both from one exclusive root in the [loan book](Loans.v).
It checks both are usable and the parent resumes only after the second
revocation in the modeled sequence. Empty ranges require no byte grant.

`swap_checked` checks both signed indices before handling equality.
`exchange_exact` exchanges the lower position with the head of the
right half, preserving the prefix, middle and suffix. The elements
are arbitrary whole values. The resulting permutation preserves
uniqueness of any associated owner IDs (`swap_preserves_owners`).

These results assume exclusive custody and live backing storage where
bytes are present. The compiler must retain the parent loan through
both halves and their aliases via [`from self`](../../docs/02-memory.md#131-from-where-a-returned-borrow-comes-from),
and transfer each element with its retained loans. The proofs do not
verify origin analysis, raw slice construction or generated stores.

## Comparing byte slices

[ByteCompare.v](ByteCompare.v) specifies lexicographic order by the first
unequal unsigned byte, with a shorter equal prefix first. `ord_correct`
proves that the sign returned for the common prefix and the length
tie-breaker give that order. `eq_correct` proves exact list equality.
The equality path skips the call on unequal lengths. Both operations
skip it for an empty prefix.

`compare_slices` connects these algorithms to a stable [heap](Storage.v).
Every nonempty slice names a live allocation with a readable grant,
and its cells contain the stated unsigned bytes. Empty slices may use
non-null sentinels without backing storage. `guards`, `prefix_access`
and `prefix_readable` justify the requested lengths, offsets and exact
initialized contents of the prefixes. The two inputs may overlap.

When at least four bytes are available from both inputs, `fast_correct`
also justifies the early ordering decision. `first_word` reads four
bytes with no word-alignment requirement, reverses their order and
decodes an unsigned 32-bit word using [the byte model](Bytes.v).
`big_order` proves this comparison agrees with the order of equal-length
byte strings. Different words decide the result. Equal words and shorter
inputs take the guarded path above.

The external `memcmp_contract` assumes the signed result has the sign
of the first unequal pair's difference, or zero if the prefixes agree.
No particular magnitude is required. The proof assumes a read-only call
and a correct ABI. It does not verify libc, symbol resolution, the Rust
emitter, LLVM or the target machine.

## Byte histograms

[ByteCounts.v](ByteCounts.v) projects [`std.mem.byte_counts`](../../std/mem.ingot)
onto any one bin. `window` bounds each eight-byte group and its lane indices.
Each bank starts at zero and receives at most one hit per group. At most
65,535 groups run before a flush, so even repeated identical bytes fit in
`u16` (`bank_exact`). Summing all eight banks advances the serial count by
exactly those groups (`merge_exact`). The model takes a modulus after each
addition. `addition_fits` bounds each intermediate sum under the same
limits as `no_wrap`, including the `u64` merges and scalar tail.

`byte_counts_exact` and `serial_equivalent` cover every nonnegative `i64`
length, including the scalar path below 4,096 bytes and repeated flushes.
They assume stable input bytes and independent array cells. The proof
covers counting one slice, excluding machine lowering and merges of
separately supplied histograms.

## Decimal prefixes

[ParseI64.v](ParseI64.v) checks the arithmetic in
[`std.text.parse_i64_prefix`](../../std/text.ingot). After `n` decimal
digits, including leading zeroes, the accumulator lies in `[1 - 10^n, 0]`.
For the first 18 digits, `step_safe` proves that both the product by ten
and the subtraction fit signed 64 bits. `threshold` uses division toward
zero to justify the checked guard for either sign.

`prefix_exact` equates the wrapping and checked folds with ordinary
negative decimal accumulation. `checked_suffix` shows that continuing
with the checked loop preserves its result, including a range failure.
`first_digit` checks the parser's specialization. Seeding with the first
digit negated fits `i64` and permits up to 17 further wrapping steps
before continuing with that same checked suffix.
The proof assumes the parser supplies the same sign and digit sequence.
It does not check scanning, error offsets or machine lowering.
