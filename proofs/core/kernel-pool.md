# Parallel kernel workers

[KernelPool.v](KernelPool.v) models a job published by
[`dispatch_chunks`](../../std/sys/workers.ingot). The caller is
participant zero. Each persistent helper must take one snapshot of
the job under the mutex. A worker can claim only when ready. A claim
below the chunk count starts a callback. Only its return makes that
participant ready to claim again. The final out-of-range fetch and
the subsequent acknowledgement are distinct steps.

## Coverage and the barrier

`participants` accounts for the caller and every helper exactly once
in any finite interleaving. `issued_once` counts each chunk ID across
in-flight and completed calls. Each ID below the lesser of the fetch
counter and the chunk count occurs once. All other IDs occur zero times.

`counters` includes helpers still asleep and helpers between their
terminal fetch and acknowledgement in the outstanding count.
`cannot_underflow` rules out a decrement at zero. With at most 1,024
chunks and 63 helpers, `bounds` limits the fetch counter to 1,088,
including the caller's terminal fetch.

The caller must finish its own loop **and** observe zero outstanding
helpers. `joined` proves that at that point the completed IDs are a
permutation of every chunk and no participant can still access the
job. `quiescent` excludes any further step in that generation. This
is the point at which the caller can clear its stack capture pointer.

`snapshot_once` and `seen_stable` show that a helper's generation check
changes on snapshot and stays matched for the rest of the job. `reuse`
proves that every helper then compares unequal on the next publication,
including when the 64-bit generation wraps. This relies on the barrier
between every pair of jobs.

## Chunk and lane coverage

[KernelRange.v](KernelRange.v) starts after T16 has established
`0 ≤ lo ≤ hi ≤ 2³¹−1` and `hi ≤ len` for each buffer. For `n = hi − lo`,
the [parallel lowering](../../crates/codegen/src/kernel/parallel.rs)
rounds `max(256, ceil(n / 1024))` up to a multiple of four.
`grain_bits` checks the shift and mask. On nonempty input,
`submit_count` proves that dividing `n − 1` by the grain and adding
one gives exactly the ceiling count, between one and 1,024. An empty
range has no chunk IDs or active lanes and bypasses submission.

`chunk_bounds` proves that each submitted chunk is nonempty and ends
at or before `hi`. Every chunk before the last ends at the start of
the next and contains whole batches of either width. The proof permits
any starting offset. `batch_bounds` keeps even inactive tail positions
in signed 64-bit range. Only positions below the chunk end may be
used as indices. Those fit signed 32 bits and fall inside every checked
buffer.

`after_join` uses `KernelPool.joined` to prove that each index in
`[lo, hi)` has exactly one completed chunk, batch and active lane.
`cover` applies the same arithmetic to serial callbacks in ID order.
Completed chunk IDs are distinct and below 1,024. For a reduction with
byte stride `s` and scratch capacity `c` bytes per chunk,
`partial_storage_capacity` proves that slots `[j*s, (j+1)*s)` are
disjoint and fit in `1024*c` bytes whenever `1 ≤ s ≤ c ≤ 32`.
This covers 8, 16 and 32 KiB scratch areas. Even slot 1,023 ends
within the allocation, exactly at its end when `s = c`.
`partial_storage` retains the 8 KiB scalar case. The proof assumes
the lowering chooses the actual storage stride including padding,
reserves enough aligned scratch and accesses at most one stride per slot.

Given one partial value per chunk, `ordered` shows that every slot
read by the caller has been written. The fold starts with slot zero
and combines the remaining slots in ascending ID order for any
completion order. Only an empty fold returns the supplied identity
without reading a slot. This fixes grouping without assuming associativity
or proving floating-point equivalence to a sequential fold.

## Delayed loop exits

[KernelLoop.v](KernelLoop.v) compares two ways to run the code following
a loop. One runs it for each lane as that lane exits. The other waits
until no lane takes a back edge, then runs it under the original mask.
A pass returns both the back-edge decision and the lane state, including
any updates from evaluating the final guard.

`exit_saved` shows that a lane keeps its exit state through arbitrarily
many later sweeps. This includes a guard that fails on the first check.
`delay` proves that the live masks agree after every sweep and that, at
loop completion, the final states agree. The suffix runs once per
entering lane. Inactive tail lanes and lanes excluded at a helper call
never run it.

At a unique unconditional back edge, a local that the suffix cannot read
may already be overwritten in retired lanes. A live exit value needs
separate protection.

The [emitter](../../crates/codegen/src/kernel/simd.rs) can split a local
live at both header and exit when its only write is a whole assignment
at the unique unconditional latch. The loop recurrence and saved exit
value start equal. The recurrence takes the raw assignment, while the
saved value changes only under the back-edge mask. `advance_exact` assumes
a pass without a back edge leaves this local unchanged (`latch_only`).
The final guard can still update other state. Retired lanes never resume,
so their recurrence bits can be arbitrary.

`split_saved` proves that after any number of sweeps the saved lane state
equals the ordinary masked state and the recurrence agrees on live lanes.
This preserves the initial value on an immediate exit or a skipped lane.
`split_delay` lifts the result to a batch, including live-mask equality
and agreement with the eager suffix once the mask empties.

The prefix must bring every entering lane to the header once, and all
loop exits must reach the same suffix. Each lane's state includes its
own observable effects and every local needed later. Other lanes must
neither depend on a lane's effects nor change its state. The proof assumes
correct masked evaluation of the guard and body, with defined computations
on inactive lanes. It does not check CFG recognition, liveness analysis,
LLVM emission or termination.

## Indexed par for jobs

[ParRange.v](ParRange.v) partitions the item ordinals of an ordinary
range or slice loop. Empty input issues no jobs. Otherwise, for count
`n` and minimum grain `g` (one for nonpositive requests), use
`k = min(512, max(1, n / g))`. Each chunk gets `n / k` items and the
first `n % k` chunks get one extra item.

`plan` and `chunk_bounds` prove the intermediate product, offsets and
endpoints fit signed 64 bits for every valid count through `i64::MAX`.
Every chunk gets at least the minimum grain unless the entire input
is shorter, in which case a single chunk gets all items. `disjoint`
excludes any mutable item index shared by two different chunks.

`after_join` uses the worker barrier to prove each item belongs to one
completed chunk, its ID occurs once and no participant can still use
this job's captures. `cover` also applies to a serial loop over those
same chunk IDs. The model assumes the item count is correct, ordinals
map to valid range values or distinct logical slice elements, and each
callback visits exactly its own interval. It does not verify address
arithmetic, captures or callback effects.

## Mutable chunks

[ChunksMut.v](ChunksMut.v) uses [ParReduce](ParReduce.v)'s cuts on the
remaining slice of length `n` and positive width `w`. The count is zero
exactly at exhaustion and otherwise `1 + (n − 1) / w`. At the final cut
use `n` directly. Even when the last chunk is short, `bounds` keeps every
evaluated product and count within signed 64 bits for `n ≤ i64::MAX`.
`item` gives the worker a start `j*w` and length `min(w, n − j*w)`.
Every chunk is nonempty and only the last can be short.

`split` uses [SliceSplit](SliceSplit.v) at the computed boundary. The
children have exactly the requested count and its complement, including
at either endpoint. `next` takes the first chunk and reduces the count
by one. A finite tree of these operations keeps every yield live beside
every residual iterator. `ordered` and `exclusive` prove that flattening
them in slice order recovers the original elements and ordinals once
each. These are logical indices even for zero-sized elements.

Eligible workers operate on the remaining subslice after any prefix.
`offset` translates local ordinals and indices back to the original slice.
`workers` joins `exact_item` with the indexed loop and pool proofs.
At most one issued job owns any particular element for writing. At
the barrier every element belongs to one completed job, issued once.
This proves exclusive permission, leaving the actual number of writes
to the callback. The proof uses the same valid exclusive slice, consuming
splits, callback restrictions and worker protocol as above. It does
not verify raw addresses, compiler lowering or the callback body.

## Shared reads beside mutable chunks

[SharedChunks.v](SharedChunks.v) composes the mutable chunk proof with
the [storage permissions](Storage.v). Each captured read lies inside a
live shared grant. The remaining mutable slice lies inside a live
exclusive grant. A read permitted through an exclusive tag alone does
not establish a shared capture.

`same_read` permits two participants to read the same palette element
through the same grant. `separate` derives disjoint ranges for a shared
read and the output, using grant coherence for two views of one allocation
and heap separation for distinct allocations. `concurrent` proves pairwise
compatibility for different running participants. It uses unique job
claims and chunk ownership for writes, reserving the entire element even
when a callback touches only a field.

At normal join, `released` excludes further worker access or steps in
this job. The caller can continue using its original shared loan.
Separately, `end_leaf` proves that a dedicated shared loan with no live
descendants can be revoked, preserving the loan book.

The proof assumes one submitting caller, the pool publication and join
protocol, and checked lifetimes and effects. The caller keeps the grants
valid throughout the job and leaves mutable elements to the workers.
Callbacks may read shared captures and read or write their assigned
output elements. They retain no pointers after return. The byte ranges
assume a positive element stride and a nonempty output. Empty
loops issue no jobs and zero-sized elements have only logical indices.
The proof does not check the compiler, raw addresses or callback bodies.

## Zipping remaining items

[ParZip.v](ParZip.v) models a lawful [`Split`](../../std/par.ingot)
by its remaining sequence. Its length is exact, `next` takes one head
when nonempty and a legal split returns the prefix and suffix in order.
Inputs can already have advanced by different amounts.

`ordinal` relates pair `j` to item `j` on both sides. `next` records
the underlying calls after any number of pairs. It calls left then
right once each on success. At exhaustion it calls neither and leaves
both remainders unchanged. `split_at` proves that cutting both inputs at
the same legal boundary gives exactly the two ordered halves of the
paired sequence. Any surplus remains on the right, hidden at exhaustion.

For two chunk sources, the schedule covers as many pairs as the smaller
remaining chunk count. `prefix` ties every participating element to its
unique pair ordinal. Each side uses its own width and short final cut,
so the longer side can stop strictly before its end. `joined` and
`scheduled` give each pair one completed job, exclude assignments for
unmatched ordinals and rule out further worker access after normal join.

`paired` checks simultaneous access to the two views. `concurrent`
uses job uniqueness and disjoint chunk boundaries to cover different
workers, including shared captures. Two mutable inputs must have
disjoint byte ranges even within one allocation. Checking their grants
individually could accept the same exclusive tag twice. `adjacent` checks
nonempty neighboring ranges in either order and rejects duplicate and
overlapping mutable ranges. Shared inputs may overlap. Shared and mutable
grants are separated by heap coherence.

This composition assumes the pool protocol and callback restrictions
above, accurate remaining counts and addresses, and one visit per
assigned ordinal. Byte permissions apply to nonempty views with positive
element strides. Pairing and logical indices are independent of byte size.
The model checks neither user implementations of `Split` nor compiler
lowering or callback effects.

## Numbering remaining items

[ParEnumerate.v](ParEnumerate.v) models [`enumerate`](../../std/par.ingot)
on a lawful `Split`. Its initial base is zero even when its input has
already advanced. `ordered` and `ordinal` prove that the remaining items
keep their order and each receives one distinct index `base + j`.
`next` advances the base only on success. `split_at` preserves both
numbered halves at every legal boundary, including empty halves. These
laws apply again to either child or to the remainder after a successful
pull. `bounds` proves that every base, emitted index and increment fits
signed 64 bits. `final` checks the last possible index, `i64::MAX − 1`,
and stable exhaustion at `i64::MAX`.

For worker plans built from chunks, zip and enumerate, `alignment` checks
direct construction at ordinal `j` against the generic remaining sequence.
Each enumerate uses its own base. Each zip stops at the shorter child.
`worker` checks the assigned ordinal and all computed indices. `joined`
gives each ordinal one completed job and excludes further worker access.

`unchanged` and `preservation` show that erasing every enumerate node
preserves length, job count, ordered slice grants and worker permissions,
including shared captures. `valid` checks each leaf's grants and requires
disjoint mutable views across the two subtrees of every zip. `cross`
and `distinct` lift the two-source compatibility proof to arbitrary
nesting. `concurrent` covers different running workers and their shared
captures. The checked example uses two mutable slices and one shared
slice of the same allocation, with independent bases and a longer first
input.

The model assumes lawful inputs, checked lengths and bases, and the
worker and callback restrictions above. As for zip, byte permissions
cover nonempty views of positive stride. The proof does not verify
recognition, lowering, callback behavior or arbitrary user iterators.

## Fallible traversal

[ParTryEach.v](ParTryEach.v) models one worker batch of
[`try_each`](../../std/par.ingot). The ticket ranges come from
[ParRange](ParRange.v). A ticket advances its own cursor while running,
interleaved with other tickets and pool actions. Each projected event
sequence must follow that ticket's program. Returning the ticket requires
reaching a terminal instruction, including when its first check finds
the batch closed.

Reading the open result tag admits an item **before** construction.
`first_claim` proves that the first successful atomic claim closes
admission. Already admitted items can still be built and handled.
`causality` checks the order from admission through callback exit, failure,
claim and payload store. The store is separate from the claim. `unique`
and `one_owner` exclude repeated events and duplicate item ownership.

At the normal barrier, `finished` pairs every admission with a construction
and completed callback. `outcome` proves either full successful coverage
or a single winning claim with the corresponding stored error. The result
is read only after join. `release` excludes remaining worker access and
checks that the next generation can start with an empty batch history.
`Race.competition` replays a schedule where ticket zero fails first,
ticket one claims first, zero loses before one writes its error, and
ticket two drains without constructing its item.

The proof assumes the pool protocol, bounded counts and grain, faithful
ordinal construction, and sequentially consistent tag loads and claims.
Callbacks must handle their items and finish cleanup on both exits.
The caller keeps grants live until join. Errors must be `Owned`, `Send`
and `Discard` so a winner can transfer its error and losers can discard
theirs. The model checks finite safety and the result conditional on
normal completion. It does not prove callback termination, progress,
payload layout, compiler lowering or rollback of earlier writes.

## Parallel sorting

[ParSort.v](ParSort.v) models the three-way partition in
[`std.par`](../../std/par.ingot). The scan accepts any sequence of
comparison answers. Its fuel is the number of unknown elements
`gt − i`, which decreases on every branch. `partition_total` proves
that every swap succeeds, the result is a permutation and the original
pivot ends at `end − 1` inside a nonempty band `[lt, end)`. Until the
final swap, all scan swaps leave the parked pivot untouched.

`progress` translates the relative bounds into parent offsets. Both
children shrink and the smaller child has at most `(n − 1) / 2` items.
`depth` checks the halving loop and bounds its budget by 124 for signed
64-bit lengths. `insertion`, `heap_step` and `descend` check the index
bounds and decreasing loop measures for adjacent swaps and the
[heapsort fallback](../../std/sort.ingot). `leaf` proves that any
sequence of such checked swaps preserves the exact element multiset.

The model keeps retired bands, empty pieces and singletons in slice
order alongside the active descriptors. Only active descriptors receive
tickets. A completed ticket reports a partition or a finished leaf.
`wave` uses the pool barrier to obtain all reports and establish
quiescence before the caller installs them. `frontier` proves that
flattening all pieces still gives the original logical slot sequence
and a permutation of the original elements. `workers` excludes duplicate
tickets and overlapping slots across different descriptors.

After `k` splitting rounds there are at most `2^k` jobs. Each of the
six possible expansions starts with at most 32. `backward` checks that
installing up to two children per descriptor in the suffix of a 64-slot
table leaves every unread descriptor intact. `compact` checks the
forward copy back to the start. The last wave only finishes leaves.
`finish` proves there is no work left and unique ownership survives.

The proof assumes a live exclusive slice, the pool protocol, returning
comparisons that respect their borrows, and faithful execution of the
modeled swaps, reports and descriptor order. It checks loop measures
and safety even for inconsistent comparisons. It does not prove sorted
order, termination of user code, raw pointer operations, implementation
of the descriptor copies or compiler lowering.

## Deterministic map_reduce

[ParReduce.v](ParReduce.v) numbers the remaining items of a
[Chunks iterator](../../std/par.ingot) from zero. Empty input returns
the identity. For every positive length `n`, `canonical` proves there
is exactly one midpoint tree. Each internal node splits its own length
in half, rounding down on the left. `calls` counts exactly `n` maps
and `n − 1` combines.

For any `k = 2^d ≤ min(n, 64)`, `mask` connects the [runtime](../../std/sys/rt.ingot)
test `id & bit` to the corresponding binary digit. Following those bits
from highest to lowest, `subtree` proves that the computed interval
selects a nonempty subtree inside the input. For any positive chunk
width, `reduce_chunks` proves that the worker's subslice has exactly
`hi − lo` chunks. Each boundary within it agrees with the original,
including the end of a short final chunk.

`exclusive` proves that running and completed jobs have distinct slot
IDs below `k`. For any positive stride, `slot_bounds` gives disjoint
byte intervals inside a 64-slot array. Each job writes its own partial
before returning. At the barrier, `after_join` gives initialization
of all `k` active slots, exactly one visit per item across the jobs,
and no remaining worker access.

The caller reads slots `2j` and `2j+1` before writing slot `j`, moving
left to right. `pass` proves that each pair still contains its original
inputs and that the shorter prefix represents the next level up.
`scheduled` reconstructs the exact tree for any completion order,
including serial execution. `deterministic` gives the same value for
arbitrary deterministic map and combine functions, even when combine
is nonassociative.

The model assumes valid shared input, a valid choice of depth,
faithful subtree evaluation and a live, suitably aligned array with
the stated stride. It does not check native addresses, compiler
lowering, callback side effects or their timing.

## Assumptions

The serial shortcut for one participant or one chunk bypasses the pool.
The submitting thread serializes jobs. Helpers start with the initial
generation and the team is fixed. Mutex release and acquisition publish
the job fields and make callback writes visible at completion. Condition
waits recheck their predicates under the mutex, including on spurious
wakes. Each relaxed fetch-add atomically returns the old value and
increments the counter in its modification order. The counter does
not publish captures.

Callbacks must obey their memory and range contracts, finish their
accesses before returning, retain no capture pointer and never dispatch
recursively. Shutdown wakes and joins helpers only while idle. This
model proves safety conditional on reaching the barrier. The arithmetic
model assumes that the [SIMD loop](../../crates/codegen/src/kernel/simd.rs)
steps by the chosen width and honors its masks, and that the descriptors
and storage remain valid. It does not verify code generation, callback
bodies, thread-library behavior or progress.
