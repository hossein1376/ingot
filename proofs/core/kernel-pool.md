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
model proves safety conditional on reaching the barrier. It does not
prove progress, thread-library behavior, compiler lowering or the
partition of iteration ranges into chunks.
