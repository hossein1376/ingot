# `std.text`

[Source and tests](../../std/text.ingot) · [Library status](plan.md)

`std.text` works on byte slices. Validation, encoding one scalar and
parsing numbers require no allocator. Printing appends to a caller-owned
[`Str[A]`](str.md) using its allocator. All offsets count bytes from zero
within the supplied slice. No operation retains the input.

## UTF-8

| Call | Result |
|---|---|
| `utf8_end(src, start)` | `i64 ! i64`. Validate one scalar starting at `start` and return the first index after it. |
| `validate_utf8(src)` | `void ! i64`. Validate the entire slice, including any embedded zero bytes. Empty input succeeds. |
| `encode_utf8(cp)` | `?([4]u8, i64)`. For a Unicode scalar, return a four-byte array and the length of its encoded prefix. |

The two validators report the first offending byte, or `src.len` if
the sequence ends early. An out-of-bounds starting index fails with
that index. They reject overlong sequences, encoded surrogates and
code points above U+10FFFF. Encoding returns `.none` for a negative
value, a surrogate or a value above U+10FFFF.

## Decimal numbers

`parse_i64(src)` returns `i64 ! NumberErr`. `parse_f64(src)` returns
`f64 ! NumberErr`. Both consume a whole slice. The grammar uses ASCII
digits, allows either sign and leading zeros, and excludes whitespace.

```text
integer = [+-]?[0-9]+
decimal = [+-]?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?
```

`parse_i64_prefix(src)` returns `(i64, i64) ! NumberErr`. It uses the
same integer grammar and stops at the first non-digit after the number.
The pair holds the value and the byte count, including any sign.
For example, `parse_i64_prefix("-007,42")` returns `(-7, 4)`. The caller
can check the delimiter at byte 4. If the count equals `src.len`, the
number ended at EOF. A sign alone fails at byte 1.
Both integer parsers use the same
[decimal arithmetic](../../proofs/core/slice-operations.md#decimal-prefixes).

`NumberErr.syntax(i)` locates invalid input or a missing digit at EOF.
`NumberErr.range(i)` locates the first overflowing integer digit, or
offset zero for a decimal that rounds to infinity. Binary64 conversion
rounds to nearest with ties to even. Underflow can yield signed zero.
`is_finite(x)` accepts finite values, including both zeros and subnormals.

| Call | Result |
|---|---|
| `append_i64(&mut out, n)` | `void ! AllocErr`. Append the signed decimal representation. |
| `append_f64(&mut out, x)` | `bool ! AllocErr`. Append a round-tripping decimal and return `true`. NaN and infinities return `false` and leave the string unchanged. |

Floating-point output uses the shortest sequence of significant digits
that parses back to the same bits. It uses fixed notation for decimal
exponents from −4 through 15 and lowercase `e` elsewhere. Integral
values in fixed notation keep a decimal point, including `-0.0`.
If allocation fails, the original string contents survive. Capacity
may have grown, so any allocator space consumed by growth can remain in use.

Native formatting without a precision shares this digit generator for
finite `f32` and `f64` values. The rounding interval comes from the
neighbors at the original precision. For example, the nearest `f32`
to 0.1 prints as `0.1`. With an [explicit precision](../05-tooling.md#35-standard-library-outline),
the runtime rounds the exact binary value to the requested number of
decimal places. The same `f32` prints as `0.100000001` with `{:.9}`.
The runtime handles nonfinite spellings separately. The public
`append_f64` contract still excludes nonfinite output.

The [JSON package](../../packages/json/main.ingot) enforces its own number
grammar. For example, `+007` is a valid decimal integer for `std.text` and
invalid JSON. A fraction or exponent selects `parse_f64` even when the
integer prefix overflows. The package translates conversion errors back
to offsets in the full document.
