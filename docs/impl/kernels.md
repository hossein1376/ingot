# CPU kernel dispatch

[Section 27](../04-hardware.md#27-kernels) defines the language contract.
On the M4, `exec.seq` runs an increasing scalar loop and `exec.simd` runs
vector batches on the current task. `exec.par` distributes those vector
batches over native threads. The compiler resolves a generic
`E: Executor` at each instantiation.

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
continuation. On `exec.seq` it packs the arguments once and calls the
checked kernel body with an absolute `i32` position at each iteration.
Returning from the body finishes one index. On `exec.simd` the compiler
widens the checked body and its helpers into vector operations.

## Why the accesses are in bounds

The scalar loop starts at `lo` and maintains `lo ≤ i ≤ hi`. A body runs only
when `i < hi`, so `0 ≤ i < hi ≤ len` on every covered buffer. The
increment satisfies `i + 1 ≤ hi`. Both the position and the next index
fit in signed 32 bits. The checker admits `buf[i]` only with the original
index parameter on a kernel buffer. CFG lowering therefore emits no T01
for that access. With `lo == hi` the body never runs.

An executing iteration also implies `len > 0`. Each `offset` saturates
at the signed `i32` limits. Neighbor reads sign-extend that position.
`at_clamped` clamps it to `[0, len − 1]` of the **full input slice**.
`at_or` selects its default if the original position was negative or at
least `len`. Both methods require a kernel input parameter. A static or
computed slice could be empty even after the caller checked every argument.

## Masked batches

The [SIMD emitter](../../crates/codegen/src/kernel/simd.rs) uses four
lanes for 32-bit values and two when the kernel or a helper needs a
64-bit value, including a nested field or enum tag. It broadcasts
uniforms once and keeps slice descriptors shared across the batch.

For width `W`, batch `k` starts at `b = lo + k * W`. Enter only when
`b < hi`. Lane `r` represents index `b + r` and is active if `b + r < hi`.
These batches partition `[lo, hi)`. T16 covers every active position.
The loop increment and comparison use `i64` because inactive positions
can exceed `i32::MAX`. Inactive positions become zero before narrowing
to `Idx`. A subrange can begin at any element, so its start has only the
element's alignment guarantee.

### Vectors, masks and records

A batch lane represents one invocation. Each component of an explicit
vector spans all `W` invocations. For example, the four components of an
`i32x4` become four LLVM vectors of `W` integers. [Vector operations](../../crates/codegen/src/kernel/simd/vector.rs)
apply the scalar operation to each component. A shuffle rearranges
components within each invocation. A horizontal sum pairs opposite
halves of the source vector in the order specified by §26.2. A kernel
reduction instead combines results across invocations, separately for
each component.

The [representation](../../crates/codegen/src/kernel/simd/composite.rs)
recurses through `copy struct` fields. A payload-free enum uses the
declared tag width, values and signedness. A `boolx4` uses four predicate
vectors in the batch and four bytes per element in memory. Its predicates
control `@select` within the element. The execution mask still controls
which invocations may read, update or return a value.

The emitter computes addresses with the element stride and each field's
layout offset. It gathers and scatters scalar components under the
current mask, skipping padding. A projected store touches only the
selected field. A projected read can fetch sibling fields before
extracting the result. The [guard-page test](../../conformance/kernels/simd_guard_pages.ingot)
checks every subrange of nine elements against sequential execution.
For an equal-size `@bits` conversion that changes shape, the compiler
can store each invocation's bytes in private scratch and read them
back using the new layout. The [component test](../../conformance/kernels/simd_components.ingot)
combines such conversions with shifts, masks, shuffles and math.

### Full batches

For a kernel with buffer arguments, the emitter checks whether the
kernel and all its helpers follow a single straight-line path.
If they do, the emitter generates two versions of the batch.
They share the captured arguments, loop counter and reduction state.
One guard per batch selects the version with ordinary vector loads and
stores for contiguous scalar elements. These accesses use `align 1` in
LLVM IR. Composite elements keep their strided component accesses.

The emitter tracks literal `Idx.offset` steps from the original index
through copies. For each neighbor it can load contiguously, it includes
every partial sum of those steps in a common minimum `L` and maximum `H`.
Both start at zero to include the batch itself. The guard checks
`b + L ≥ 0` and `b + W + H ≤ hi` in `i64`. For example, the horizontal
blur with offsets −1 and +1 needs `b ≥ 1` and `b + 5 ≤ hi` for four lanes.

For every lane `0 ≤ r < W` and displacement `L ≤ d ≤ H`, the guard
implies `0 ≤ b + r + d < hi ≤ len`. Since `hi ≤ i32::MAX`, no intermediate
addition saturates. The final addresses are consecutive and in bounds,
so both `at_clamped` and `at_or` read exactly those elements. Checking
only the final displacement would fail for
`i.offset(2147483647).offset(-2147483647)`, which yields zero for every
nonnegative index.

Dynamic offsets and sums that overflow `i32` keep their gathers. The guard
can also reject a safe neighbor beyond `hi` in a longer input. The masked
version still uses the full slice length for those reads.

### Masked execution

Edges that fail the guard, partial batches and kernels with branches
or loops in the body or a helper use the general masked version.
An `if` splits its incoming mask into lanes taking each branch. A join
keeps values from the predecessor each lane took. A returned lane
contributes its result once and takes no further part in the body.
The emitter visits reachable blocks in reverse postorder. In a loop,
lanes going back to an earlier block carry their local values and masks
into the next pass. The batch finishes when no such lanes remain.
A [looping helper](../../conformance/kernels/simd_loops.ingot) saves
each lane's return value until all its active lanes finish. The caller
then resumes with the mask it had at the call.

Own-index loads and stores use the current mask. Neighbor gathers still
use the full input length. For `at_or` the emitter intersects the current
mask with the lanes in bounds and supplies the default to the other
lanes. The [guard-page case](../../conformance/kernels/simd_masks.ingot)
compares all 210 subranges of 19 elements with `exec.seq`. It places both
slices against inaccessible pages first on the left and then on the
right, catching out-of-bounds accesses even in discarded lanes.

Every arithmetic instruction must also be defined on inactive lanes.
For example, `@div_or` and `@rem_or` replace zero divisors and signed
overflow cases with a safe divisor before the operation, then select the
fallback. The [arithmetic case](../../conformance/kernels/simd_arithmetic.ingot)
also covers saturating multiplication and conversions.

These arguments assume stable descriptors, initialized storage and the
usual loan guarantees. They explain the arithmetic and masks. Native
lowering has no machine-checked proof.

### Single loop with a common exit

The emitter can repeat just the loop when every path from entry reaches
one loop header and all edges leaving the loop target the same block.
It checks each kernel and helper separately. Multiple loops, a path
around the header, distinct exit targets, switches and writes to parts
of a local keep the whole-body sweep. A field update must preserve any
live sibling fields on the other paths.

1. Run the code before the header once with the incoming mask. In a
   helper this can be a subset of the batch.
2. Repeat the guard and body with just the lanes taking back edges.
   Carry the mask and the locals written in the loop that are live at
   the header or the exit. A write to an exit value preserves lanes
   that have already finished, including lanes that failed the first
   guard. At a single unconditional back edge, the emitter can replace
   a local dead at exit without merging inactive lanes. Memory accesses
   still use the current mask.
3. When no lanes continue, run the code after the loop once with the
   incoming mask. Each lane owns its output element and reads neighbors
   only from shared inputs, so other lanes cannot observe this delay.

A local live at both the header and exit can use two values when its
only write in the loop is at the single unconditional back edge. The
emitter counts call destinations as writes too. It initializes both
values from the same incoming local. If the back edge takes lanes `B`
and computes `v`, the next sweep uses `v` directly while the exit gets
`saved = select(B, v, saved)`. A lane that failed the guard keeps its
last saved value and never resumes. This removes a dependency on the
mask from the recurrence without changing any arithmetic or memory
mask. Conditional or multiple writes keep the ordinary masked updates.

The second value costs a register. The emitter chooses this form for
scalar floating-point recurrences and scalar integers likely to feed
the guard. It approximates the latter by operands of copies and binary
operations in the header block. This heuristic affects profitability
only. Both forms preserve each lane's exit value.

In [`mandel`](../../packages/mandel/README.md#benchmark), this keeps
the coordinate divisions and final output store outside the escape
loop in both `exec.simd` and `exec.par`. The [exit test](../../conformance/kernels/simd_loop_exit.ingot)
compares stores, a reduction and a conditional helper call against
`exec.seq`. The [Rocq model](../../proofs/core/kernel-pool.md#delayed-loop-exits)
checks the change in scheduling assuming correct masks, independent
lane state and correct liveness information.

## Parallel dispatch

The M4 compiler lowers `exec.par` using a restricted form of parallel
iteration. The caller performs the same evaluations and T16 checks as
for `exec.simd`. Empty ranges skip the pool. On a nonempty range, a
compiler-generated callback receives a pointer to the captured arguments
and a chunk number. The [runtime](../std/rt.md#41-parallel-kernel-workers)
waits for every callback before returning. Storage borrowed by the
dispatch remains live through this barrier.

For `n = hi - lo`, choose `g` by rounding `max(256, ceil(n / 1024))` up
to a multiple of four. There are `ceil(n / g)` chunks. Chunk `j` runs
the existing SIMD loop over the half-open range

```text
[lo + j * g, min(hi, lo + (j + 1) * g))
```

The compiler computes bounds in `i64`. Each index belongs to exactly
one chunk. A kernel can write only at its own index. The callback keeps
the original slice bases and lengths, so offsets, clamping and neighbor
reads still see the entire input, even across chunk boundaries. All
interior chunks contain whole batches of either two or four lanes.
The [stencil test](../../conformance/kernels/par.ingot) compares repeated
subrange writes and neighboring reads against `exec.seq`.

For a reduction, each callback writes one result to its own slot.
After the barrier, the caller starts with slot zero and combines the
other partials in ascending chunk order. An empty reduction returns
the operator identity. Neither assignment of chunks to workers nor
completion order affects grouping. A floating sum can round differently
from `exec.seq` or `exec.simd`. [Reduction tests](../../conformance/kernels/par_reduce.ingot)
exercise partial batches, an empty range, signed zero and the upper
`i32` index limit.

Each function with parallel reductions reuses one aligned area across
submissions in that frame. The largest result sets the capacity per
chunk, with a minimum of 8 bytes and a maximum of 32. Each dispatch
indexes the area at its own result stride. The barrier and ordered fold
finish before reuse. The [largest case](../../conformance/kernels/par_vector_reduce.ingot)
fills all 1024 slots with four-lane 64-bit results, using 32 KiB.
The [range proof](../../proofs/core/kernel-pool.md#chunk-and-lane-coverage)
relates the worker barrier to unique chunk and lane coverage, checks
the slot bounds and models the ordered fold. It assumes the argument
descriptors and partial values are correct. LLVM emission and floating
point operations are tested separately.

## Reductions

An empty domain returns the [specified identity](../04-hardware.md#271-rules-for-a-kernel).
Otherwise `exec.seq` folds in increasing index order. Integer addition
and multiplication wrap. Vectors combine lane by lane. Floating folds
start with the first result to preserve a single negative zero and avoid
injecting infinity into an all-NaN minimum or maximum. Subsequent minima
and maxima use the same LLVM intrinsics as the vector builtins.

On `exec.simd`, each lane accumulates results spaced `W` indices apart, preserving its
previous accumulator on an inactive tail. At exit, the emitter combines
the lanes that received at least one result in lane order. For an empty
range, lane zero still holds the identity. The first active floating
value seeds each lane. This order can change floating-point rounding
under §27.1. [Reduction cases](../../conformance/kernels/simd_reduce.ingot)
cover empty ranges, partial vectors, early returns and signed zero.
