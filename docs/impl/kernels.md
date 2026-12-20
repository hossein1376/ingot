# Sequential kernel dispatch

[Section 27](../04-hardware.md#27-kernels) defines the language contract.
On the M4, `exec.seq` runs an increasing loop on the current task. The
compiler resolves a generic `E: Executor` at each instantiation. Native
builds that reach `exec.simd` or `exec.par` report the missing executor.

## Before the first iteration

1. [CFG lowering](../../crates/cfg/src/lower.rs) evaluates the arguments,
   `lo`, `hi` and the executor once, in source order. It copies a shared
   slice descriptor before evaluating later expressions. An output
   passed as a mutable place keeps its original place for the two-phase
   reborrow. The coverage check uses the captured descriptor in both
   cases. A [regression case](../../conformance/kernels/seq.ingot) changes
   a slice variable while computing `hi`.
2. Ordinary borrowing keeps each input readable and each output exclusive
   until dispatch returns. A descriptor copy keeps the origin of its
   storage. It cannot authorize a [conflicting write](../../conformance/kernels/seq_borrow.ingot).
3. The caller checks `0 ≤ lo ≤ hi ≤ 2³¹ − 1` in `i64`, then `hi ≤ len` for
   every slice in argument order. The first failure traps with
   [T16](diagnostics.md) at the dispatch, including for an unused slice
   or an empty range. The cost report attributes one `bounds_check` to
   the dispatch.

The [native emitter](../../crates/codegen/src/kernel.rs) builds a
`KernelPlan` from the resolved kernel, arguments, bounds, reduction and
continuation. It packs the arguments once and calls the checked kernel
body with an absolute `i32` position at each iteration. Reusing the
ordinary CFG preserves control flow, helper calls and early returns.
Returning from the body finishes one index.

## Why the accesses are in bounds

The loop starts at `lo` and maintains `lo ≤ i ≤ hi`. A body runs only
when `i < hi`, so `0 ≤ i < hi ≤ len` on every covered buffer. The
increment satisfies `i + 1 ≤ hi`. Both the position and the next index
fit in signed 32 bits. The checker admits `buf[i]` only with the original
index parameter on a kernel buffer. CFG lowering therefore emits no T01
for that access. With `lo == hi` the body never runs.

An executing iteration also implies `len > 0`. Each `offset` saturates
at the signed `i32` limits. Neighbor reads sign-extend that position and
clamp the load address to `[0, len − 1]` of the **full input slice**.
`at_or` selects its default if the original position was negative or at
least `len`. Both methods require a kernel input parameter. A static or
computed slice could be empty even after the caller checked every argument.

This argument assumes valid, initialized slice storage and the usual
loan guarantees. It justifies the bounds calculation. It is not a
machine-checked proof of native lowering.

## Reductions

An empty domain returns the [specified identity](../04-hardware.md#271-rules-for-a-kernel).
Otherwise `exec.seq` folds in increasing index order. Integer addition
and multiplication wrap. Vectors combine lane by lane. Floating folds
start with the first result to preserve a single negative zero and avoid
injecting infinity into an all-NaN minimum or maximum. Subsequent minima
and maxima use the same LLVM intrinsics as the vector builtins.

Future vector and parallel executors must preserve the checked domain,
buffer captures and indexing rules. They may choose a different reduction
order under §27.1. Masked control flow and the GPU representation remain
separate implementation work.
