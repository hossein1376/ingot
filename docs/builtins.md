# Builtin reference

Ingot reserves the names below in the `@` namespace. Use the spelling in
the first column directly, without an import. A signature describes an
expression, including any type or name it takes at compile time. A builtin
cannot itself be stored in a function pointer.

## Reading the tables

* `T` is a type, `I` and `J` are integer scalars and `F` is a float scalar.
  `L` is an integer or float lane. `V` means a supported vector `LxN` and
  `M` its mask `boolxN`. A repeated letter means exactly the same type.
  A bare type argument such as the first argument of `@splat(V, x)` is
  written as a type, for example `@splat(i32x4, 1)`.
* **Const** records both the rule in [§9](01-core.md#9-compile-time-evaluation)
  and current compiler coverage. **Yes** means permitted during evaluation
  with suitable inputs, **always** means determined at compile time and
  **no** means runtime only. **Gap** means §9 permits the operation but the
  current interpreter lacks it. **Partial** names the supported subset.
  Constant evaluation follows executed branches, including calls in generic
  functions. It keeps the usual ownership, access and evaluation limits.
* All operations are **safe** except those marked `unsafe`. **Trap** lists
  checks by [trap code](impl/diagnostics.md). A dash means no trap of the
  operation itself. Arguments, callbacks, resource limits and ordinary
  accesses to a resulting place still have their own behavior. A trap
  during constant evaluation gives E0806. Executing `unsafe`, `@format`
  or `@debug` there gives E0807.
* Value operands are evaluated once, left to right. In particular, both
  choices of `@select` and the fallback of `@div_or` or `@rem_or` are
  evaluated even when the result will not use them. An assertion message
  is evaluated only on failure.

## Numeric operations

Here `A` is a numeric scalar or vector, `D` an integer scalar or vector
and `R` a float scalar or vector. Operations on vectors apply independently
to each lane. There is no implicit broadcast except the scalar shift count.
Untyped numeric literals take their type from a typed operand of the same
parameter type, or from the expected result type when available.

| Signature | Const | Safety | Trap | Result |
|---|---|---|---|---|
| `@abs(x: A) -> A` | yes | safe | — | Signed absolute value with `MIN` mapped to `MAX`. Unsigned identity. Clears the float sign bit. |
| `@min(a: A, b: A) -> A` | yes | safe | — | Lesser value using the type's signedness or the float rule below. |
| `@max(a: A, b: A) -> A` | yes | safe | — | Greater value by the same rule. |
| `@div_or(a: D, b: D, fallback: D) -> D` | yes | safe | — | Quotient truncated toward zero. Use the fallback for zero divisor or signed `MIN / -1`. |
| `@rem_or(a: D, b: D, fallback: D) -> D` | yes | safe | — | Corresponding remainder with the dividend's sign. Same two fallback cases. |
| `@shl(x: D, n) -> D` | yes | safe | — | Shift left, discarding high bits. |
| `@shr(x: D, n) -> D` | yes | safe | — | Shift right, filling with the sign bit for signed types and zeros for unsigned types. |
| `@sqrt(x: R) -> R` | yes | safe | — | IEEE square root. |
| `@fma(a: R, b: R, c: R) -> R` | yes | safe | — | Fused `a * b + c`, rounded once at the operand precision. |
| `@floor(x: R) -> R` | yes | safe | — | Round toward negative infinity. |
| `@ceil(x: R) -> R` | yes | safe | — | Round toward positive infinity. |
| `@round(x: R) -> R` | yes | safe | — | Round to the nearest integer, ties to even, retaining the float type. |
| `@rem(a: F, b: F) -> F` | yes | safe | — | Scalar float remainder of truncated division, with the dividend's sign. |

A shift takes `n: J` for the whole value. When `x` is a vector, the count
may also be a vector of integers with the same lane count. The count type
can have either signedness and a different bit width. Reduce each count
modulo the width of one element of `x`, including negative counts. For
example, shifting an `i32` by `-1` here shifts by 31. The operators `<<`
and `>>` keep their T06 checks.

Float minima and maxima order `-0.0` below `+0.0`. With one NaN they give
the other operand, with two NaNs a NaN. See [§5.3](01-core.md#53-floating-point).
In a generic body `Num` grants absolute value, minimum and maximum. `Int`,
`SInt` and `UInt` also grant the integer-only operations. `Float` grants
all the float operations. These bounds range over scalars. A generic shift
count needs an integer bound of its own.

## Conversions and value construction

| Signature | Const | Safety | Trap | Result |
|---|---|---|---|---|
| `@zero` or `@zero(T) -> T` | partial | safe | — | All-zero value. The short form needs an expected type. |
| `@enum(E, tag: I) -> ?E` | yes | safe | — | `E` must have no payloads and `I` is its tag type. Gives `.some` of the matching variant, or `.none` for an unused tag. |
| `@wrap(I, x: J) -> I` | gap | safe | — | Reduce modulo 2 to the power of the destination width, interpreting the resulting bits as `I`. |
| `@narrow(I, x: J or F) -> I` | partial | safe | T07 | Truncate floats toward zero first. Trap on NaN or an unrepresentable result. Integer sources work in constants. |
| `@sat(I, x: J or F) -> I` | gap | safe | — | Truncate toward zero, clamp to the destination range and give zero for NaN. |
| `@nearest(F, x: I) -> F`, `@nearest(f32, x: f64) -> f32` | gap | safe | — | Nearest representable float, ties to even. |
| `@bits(T, x: U) -> T` | gap | safe | — | Reinterpret the bytes. Both types must be the same size, without padding or borrows, and every pattern must be valid for `T`. |

`@wrap`, `@sat` and `@nearest` also take vector types on both sides, with
the stated lane conversions and equal lane counts. `@bits` needs equal total
size and can change shape. A mask has one byte per lane in memory, each
zero or one, so it cannot be the destination of `@bits`. Construction by
`@bits` and `@zero` respects field visibility.

[§7](01-core.md) gives the types that admit zero. The interpreter supports
numeric scalars, booleans, numeric vectors, arrays, tuples and ordinary
structs of supported fields. Other legal zero values, including masks,
raw pointers, optionals and zero-tag enums, have incomplete interpreter
support. Generic numeric bounds grant `@zero`. Use concrete types for
the conversion builtins of [§5.4](01-core.md#54-conversions).

## Ownership and selection

| Signature | Const | Safety | Trap | Result |
|---|---|---|---|---|
| `@select(c: bool, a: T, b: T) -> T` | yes | safe | — | Return `a` if true, otherwise `b`. Requires `T: Discard` for the other value. Either choice may supply the result's origins. |
| `@select(m: M, a: V, b: V) -> V` | gap | safe | — | Pick from `a` at each true lane, from `b` at each false lane. |
| `@swap(a: &mut T, b: &mut T) -> void` | yes | safe | — | Exchange the contents. The two exclusive borrows must be legal together. |
| `@replace(slot: &mut T, new: T) -> T` | yes | safe | — | Put `new` in the slot and return its previous value. |
| `@forget(x: T) -> void` | yes | safe | — | Consume without cleanup. This may leak resources and appears in `ingot audit`. |

See [§§10–13](02-memory.md) for moves, loans and origins. The eager
`@select` is distinct from a [concurrency `select`](03-concurrency.md).

## Vectors and masks

[§26](04-hardware.md) lists the supported shapes. Indexing a vector as
`v[k]` reads a lane, including during constant evaluation. Indices for
this operation and insertion must be constant in `0..N`, possibly after
substitution of constant generic arguments.

| Signature | Const | Safety | Trap | Result |
|---|---|---|---|---|
| `@lanes(V) -> i64`, `@lanes(M) -> i64` | always | safe | — | Number of lanes. |
| `@splat(V, x: L) -> V` | yes | safe | — | Broadcast `x` to every lane. |
| `@iota(V) -> V` | yes | safe | — | Lanes 0 through `N - 1` in the lane type. |
| `@insert(v: V, k, x: L) -> V` | yes | safe | — | Copy of `v` with lane `k` replaced by `x`. |
| `@shuffle(a: V, idx)`, `@shuffle(a: V, b: V, idx)` | gap | safe | — | `idx` is a constant `[K]i32` array literal. Result `LxK` selects positions from `a` or the concatenation of `a` and `b`. |
| `@lookup(table: u8xN, idx: u8xK) -> u8xK` | gap | safe | — | Table byte at each index, zero if out of range. |
| `@any(m: M) -> bool` | gap | safe | — | Some lane is set. |
| `@all(m: M) -> bool` | gap | safe | — | Every lane is set. |
| `@count(m: M) -> i64` | gap | safe | — | Number of set lanes. |
| `@first(m: M) -> i64` | gap | safe | — | Lowest set lane, or `N` if none. |
| `@mask_bits(m: M) -> u64` | gap | safe | — | Lane zero in bit zero, unused high bits zero. |
| `@reduce_add(v: V) -> L` | gap | safe | — | Wrapping integer sum or float sum in the halving tree below. |
| `@reduce_min(v: V) -> L` | gap | safe | — | Minimum using the `@min` rule. |
| `@reduce_max(v: V) -> L` | gap | safe | — | Maximum using the `@max` rule. |
| `@reduce_and(v: V) -> L` | gap | safe | — | Bitwise AND of all integer lanes. |
| `@reduce_or(v: V) -> L` | gap | safe | — | Bitwise OR of all integer lanes. |

A halving step combines lanes `i` and `i + N/2` for every `i < N/2`.
Repeat on the resulting half until one lane remains. An invalid shuffle
shape or out-of-range constant index is a compile error. The interpreter
supports the lane-wise math builtins above independently of the remaining
gaps in vector operators, comparisons and reductions.

### Vector memory

`s` has elements of the lane type. A read also accepts a mutable slice.
No extra vector alignment is required. `idx` is an `i32xN` or `i64xN`
vector. The bounds below use mathematical integers.

| Signature | Const | Safety | Trap | Access |
|---|---|---|---|---|
| `@load(V, s: []L, i: i64) -> V` | gap | safe | T14 | Read `N` consecutive lanes starting at `i`. Require `0 <= i` and `i + N <= s.len`. |
| `@store(s: []mut L, i: i64, v: V) -> void` | gap | safe | T14 | Same range, write all lanes. |
| `@load_tail(V, s: []L, i: i64) -> V` | gap | safe | T14 | Require `0 <= i <= s.len`. Read up to `N` lanes and zero-fill the rest. |
| `@store_tail(s: []mut L, i: i64, v: V) -> void` | gap | safe | T14 | Same starting bounds, write only the lanes that fit. |
| `@gather(V, s: []L, idx) -> V` | gap | safe | T14 | Read the indicated elements. All indices must be in `0..s.len`. |
| `@scatter(s: []mut L, idx, v: V) -> void` | gap | safe | T14, T15 | Check all bounds first, then require pairwise distinct indices before writing. |

## Compile-time and context-only forms

| Signature | Const | Safety | Trap | Contract |
|---|---|---|---|---|
| `@sizeof(T) -> i64` | always | safe | — | Size in bytes including padding. |
| `@alignof(T) -> i64` | always | safe | — | Alignment in bytes. |
| `@offsetof(T, field) -> i64` | always | safe | — | Byte offset of a visible field in the struct `T`. The field argument is a single identifier. |
| `@target` | always | safe | — | Profile queries only, listed below. |
| `@static_assert(c: bool, msg: []u8) -> void` | always | safe | — | False gives E0810. A dependent condition is checked per reached instance. Use a literal diagnostic message. |
| `@test_env() -> &std.testing.TestEnv` | no | safe | — | In a `test` or `bench` body, outside closures. Returns the environment for that block. |

For `@offsetof`, use a struct type and the name of one of its direct
fields. The name is resolved in that struct, with the same visibility
rules as field access (E0307 for private and E0314 for missing fields).
The compiler checks the field name once in a generic body and computes
the offset from the concrete layout of each instance. For example,
`@offsetof(Pair[T], second)` accounts for the size and alignment of
the actual fields.

`@target.os`, `.arch` and `.cpu` are profile enum selectors used in
`when` comparisons. `.simd_bits`, `.cache_line` and `.page_size` give
`i64`. `.hybrid_cores`, `.smt`, `.gpu_unified` and `.has(.feature)`
give `bool`. See [§24.3](04-hardware.md#243-rules) for names and values.
There is no user-visible standalone target record value.

The compiler also uses internal operations `idx.pos`, `idx.offset`,
`at_clamped` and `at_or`. These are the [§27.1 kernel methods](04-hardware.md#271-rules-for-a-kernel),
with no `@` spelling and no constant evaluation. They are safe and have
no per-access trap. `i.pos() -> i32` gives the index. `i.offset(d: i32) -> Idx`
saturates. For a kernel input `s: []T`, `s.at_clamped(i: Idx) -> T` clamps
the position to the slice and `s.at_or(i: Idx, fallback: T) -> T` uses the
fallback outside it. Domain checks on the enclosing dispatch can trap T16.

## Diagnostics and output

| Signature | Const | Safety | Trap | Contract |
|---|---|---|---|---|
| `@assert(c: bool) -> void`, `@assert(c: bool, msg: []u8) -> void` | yes | safe | T08 | Require `c` in every build. |
| `@panic(msg: []u8) -> never` | yes | safe | T09 | Trap with the supplied message. |
| `@unreachable() -> never` | yes | safe | T10 | Trap if reached. |
| `@debug(literal, args...) -> void` | no | safe | — | Best-effort standard error output. Listed by `ingot audit`. |
| `@format(w: &std.io.Writer, literal, args...) -> void ! std.io.WriteErr` | no | safe | — | Stop at the first write failure and return it. |
| `@format(f: &mut std.fmt.Formatter, literal, args...) -> void` | no | safe | — | Compose output in a custom printer. The formatter retains the first failure for its caller. |

The format string must be a checked string literal. Output arguments are
read without consuming linear values. No form appends a newline. See
[§35](05-tooling.md) for the field grammar, structural and custom output,
padding storage and failure behavior.

## Raw memory and unchecked operations

`P` here is either `*T` or `*mut T`. The pointer's mutability determines
the mutability of the borrow or slice it produces. Forming a raw pointer
does not grant permission to access the storage.

| Signature | Const | Safety | Trap | Contract |
|---|---|---|---|---|
| `@offset(p: P, n: i64) -> P` | gap | safe | — | Add `n * @sizeof(T)` bytes, wrapping the address. |
| `@uninit(T) -> T` | no | unsafe | — | Write before reading the uninitialized storage. |
| `@assume(c: bool) -> void` | no | unsafe | — | The condition must hold. |
| `@borrow_from_raw(p: P) -> &T` or `&mut T` | no | unsafe | — | Create a valid borrow of the pointee. |
| `@slice_from_raw(p: P, len: i64) -> []T` or `[]mut T` | no | unsafe | — | Create a valid slice over `len` elements with `0 <= len <= 2^62`. |
| `@unchecked_index(s, i: i64)` | no | unsafe | — | Array or slice element place of type `T`. Require `0 <= i < s.len`. |
| `@unchecked_slice(s, lo: i64, hi: i64)` | no | unsafe | — | Subslice of the same mutability. Require `0 <= lo <= hi <= s.len` and normal reborrow permission. |
| `@unchecked_add(a: I, b: I) -> I` | no | unsafe | — | Sum must fit. |
| `@unchecked_sub(a: I, b: I) -> I` | no | unsafe | — | Difference must fit. |
| `@unchecked_mul(a: I, b: I) -> I` | no | unsafe | — | Product must fit. |
| `@unchecked_neg(x: I) -> I` | no | unsafe | — | Signed only, exclude `MIN`. |
| `@unchecked_div(a: I, b: I) -> I` | no | unsafe | — | Exclude zero divisor and signed `MIN / -1`. |
| `@unchecked_rem(a: I, b: I) -> I` | no | unsafe | — | Same preconditions as unchecked division. |
| `@unchecked_shl(x: I, n: J) -> I` | no | unsafe | — | Require `0 <= n < bits(I)`. |
| `@unchecked_shr(x: I, n: J) -> I` | no | unsafe | — | Same shift count range. Signed values shift arithmetically. |
| `@unchecked_narrow(I, x: J or F) -> I` | no | unsafe | — | The checked conversion must succeed. |
| `@unchecked_load(V, s: []L, i: i64) -> V` | no | unsafe | — | All `N` lanes of the checked load must be in bounds. |
| `@unchecked_store(s: []mut L, i: i64, v: V) -> void` | no | unsafe | — | All `N` lanes of the checked store must be in bounds. |

For raw borrows and slices the address must be non-null and aligned,
including for an empty slice. The region, values, lifetime, permitted
accesses and exclusivity must satisfy [§§15–16](02-memory.md). A false
assumption, a read before initialization or a violated unchecked
precondition is undefined behavior. None establishes a recoverable error
or authorizes conflicting access.

## Atomic operations

`T: AtomicValue`, `I: Int`. `p` must point to a live aligned value and
the access must respect the atomic and borrowing rules in [§15](02-memory.md).
All read-modify-write operations require mutable pointers. The order types
are `std.sync.LoadOrder` (`LOrd`), `StoreOrder` (`SOrd`) and `AtomicOrder`
(`OrdA`). Load orders are relaxed, acquire and sequentially consistent.
Store orders are relaxed, release and sequentially consistent. Atomic orders
include all these and acquire-release.

| Signature | Const | Safety | Trap | Result |
|---|---|---|---|---|
| `@atomic_load(p: *T or *mut T, order: LOrd) -> T` | no | unsafe | — | Read the value atomically. |
| `@atomic_store(p: *mut T, v: T, order: SOrd) -> void` | no | unsafe | — | Write the value atomically. |
| `@atomic_swap(p: *mut T, v: T, order: OrdA) -> T` | no | unsafe | — | Store `v` and return the previous value. |
| `@atomic_cmpxchg(p: *mut T, expected: T, new: T, success: OrdA, failure: LOrd) -> T ! T` | no | unsafe | — | On equality, exchange and return the old value. Otherwise fail with the observed value. |
| `@atomic_cmpxchg_weak(p: *mut T, expected: T, new: T, success: OrdA, failure: LOrd) -> T ! T` | no | unsafe | — | As above, allowing a spurious failure. |
| `@atomic_add(p: *mut I, v: I, order: OrdA) -> I` | no | unsafe | — | Return previous value and add with wrapping. |
| `@atomic_sub(p: *mut I, v: I, order: OrdA) -> I` | no | unsafe | — | Return previous value and subtract with wrapping. |
| `@atomic_and(p: *mut I, v: I, order: OrdA) -> I` | no | unsafe | — | Return previous value and AND with `v`. |
| `@atomic_or(p: *mut I, v: I, order: OrdA) -> I` | no | unsafe | — | Return previous value and OR with `v`. |
| `@atomic_xor(p: *mut I, v: I, order: OrdA) -> I` | no | unsafe | — | Return previous value and XOR with `v`. |
| `@fence(order: OrdA) -> void` | gap | safe | — | Apply the indicated ordering. A relaxed fence does nothing. |
