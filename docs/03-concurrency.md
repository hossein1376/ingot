# Ingot v1 specification, part 3: concurrency

## 17. The model

* The unit of concurrency is the **task**: a function call running on its own stack,
  scheduled by the runtime onto a fixed set of worker threads, one per core.
* Concurrency is **structured**. A task is always started inside a `scope` and the scope
  does not end until the task has. A task can therefore borrow from the stack frames
  around its scope, and there are no detached tasks.
* Tasks are **stackful**. Any function may block: on a join, a channel, a lock, a timer
  or I/O. Blocking parks the task and frees the worker. There is no `async`/`await` and
  functions are not split into two colors.
* **Data races are compile errors.** The exclusivity rule of section 12 applies across
  tasks without change, together with the `Send` and `Sync` properties of section 20.
* The runtime is part of the standard library, is written in Ingot, and is linked only
  into programs that contain `scope`, `par for` or a blocking standard-library call.

## 18. `scope` and `spawn`

```ingot
fn fib(n: i64) -> i64 {
    if n < 20 { return fib_seq(n); }
    scope s {
        let left = spawn fib(n - 1) in s;      // Task[i64]
        let right = fib(n - 2);                // runs on this task
        return left.join() + right;
    }
}

fn serve(listener: &Listener, db: &Db) -> void ! NetErr {
    scope s {
        loop {
            let conn = try listener.accept();
            spawn handle(conn, db) in s;       // statement form: no handle
        }
    }
}
```

* `scope name { ... }` introduces `name`, a `&Scope`: a shared borrow of the block's
  scope, which is declared just outside the block's own variables. It can be passed to
  functions, so a callee can spawn into its caller's scope. Like any borrow of a local
  it holds a loan on the scope, so `name`, a copy of it, and anything a function
  returns `from` it cannot be returned from the block (E1203) or kept in a place that
  is used after the block (E1105).
* `spawn call in s` evaluates the callee and every argument **now**, on the current
  task, then starts the call as a new task in scope `s`.
  * As an expression it gives a `Task[R]`, where `R` is the call's result type.
    `Task[R]` is linear and is a view of the scope, so it cannot leave the block. It is
    consumed by `join()`, which blocks until the task is done and returns `R`. If `R`
    is `T ! E`, the result is handled like any other.
  * As a statement it gives no handle. The call must return `void`, so a fallible task
    handles its own errors.
* **When the block ends** by any path, including `return`, `fail` or `break`, the scope
  first waits for every task spawned in it. Deferred blocks inside the scope run before
  that wait, in the usual order. If the block is left because the function is failing,
  the scope is canceled before the wait (section 22), so that the remaining tasks stop
  at their next blocking call and an error does not hang behind a task that never ends.
* **What a task may be given.** Every argument, and the result type, must be `Send`.
  Spawning stores the arguments in the scope: the origins of every argument are added to
  the origin set of `s`, exactly as for a parameter declared `into s` (section 13.2),
  and they stay there until the scope ends. Joining a handle early does not release
  them. A nested scope does.
* **`s` outlives the block's own variables.** It is live until the wait at the end of
  the block is over, and the block's locals are gone before that wait. So every loan
  held by `s` must be on a place declared outside the `scope` block. That makes these
  two programs errors:

  ```ingot
  scope s {
      var count: i64 = 0;
      spawn bump(&mut count) in s;     // error: `count` is declared inside the scope
  }

  var total: i64 = 0;
  scope s {
      spawn bump(&mut total) in s;
      spawn bump(&mut total) in s;     // error: `total` is already exclusively borrowed
  }
  ```

* **Spawning into a scope received as a parameter** is a store through that parameter,
  so the signature says so:

  ```ingot
  import std.task.Scope;

  fn start_worker(s: &Scope, jobs: &Queue into s, stats: &mut Stats into s) {
      spawn work(jobs, stats) in s;
  }
  ```

  The caller then knows that `jobs` and `stats` stay borrowed until its scope ends.
  Without `into s` the `spawn` is an error, and the fix adds the clause. A loan on one
  of `start_worker`'s own locals can never be given to the task.
* A trap in any task ends the process, as everywhere else.

## 19. `par for`

```ingot
fn scale(xs: []mut f32, k: f32) {
    par for x in xs { x.* = x.* * k; }
}

fn histogram(data: []u8, bins: &[256]Atomic[i64]) {
    par for chunk in data.chunks(64 << 10) {
        var local: [256]i64 = @zero;
        for b in chunk { local[b as i64] += 1; }
        for i in 0..256 { _ = bins[i].add(local[i], .relaxed); }
    }
}
```

* `par for` is a `for` loop whose iterations may run at the same time, in any order, on
  any worker. It ends when every iteration has.
* The iterated expression must be a range, a slice, or an iterator implementing
  [`std.par.Split`](../std/par.ingot). Its item is `Iter.Item`. An optional
  index counts from zero across the entire iteration, including after a split.

  ```ingot
  pub interface Split: Iter {
      fn len(self: &Self) -> i64;
      fn split_at(self: Self, mid: i64) -> (Self, Self) from self;
  }
  ```

  `len()` counts the items remaining. For `0 <= mid <= len()`, `split_at`
  consumes the iterator and returns its first `mid` remaining items and
  the rest as two iterators in the original order. Both can borrow from
  the original source. See the [runtime contract](std/rt.md#4-par-for).

  Both slice iterators yield consecutive, nonoverlapping views. Parallel
  iteration has the following requirements on the element type.

  | Source | Iterator | Item | Bound |
  |---|---|---|---|
  | `[]T.chunks(width)` | `Chunks[T]` | `[]T` | `T: Sync` |
  | `[]mut T.chunks_mut(width)` | `ChunksMut[T]` | `[]mut T` | `T: Send` |

  Width counts elements. The loop index and grain count chunks. Only
  the last chunk can be short. Empty input yields no chunks. A nonpositive
  width or an out-of-range split index traps T08. Splitting after a call
  to `next` partitions only the remaining chunks. Each mutable chunk
  [keeps exclusive access](02-memory.md#12-borrows) to its own elements.
  Neither iterator requires the elements to be `Copy` or `Discard`.

  A `Split` used in `par for` must be `Send` so a part can move to a task,
  and `Discard` because the final `next` leaves an exhausted iterator.
  Each item must be `Send` even if the loop ignores it. A linear item
  needs a binding and must be consumed on every path.
  A generic loop can express both requirements with
  [`S: Split + Send + Discard, S.Item: Send`](01-core.md#8-generics).
  Ignoring the item also requires `S.Item: Discard`.
* The body is checked as a closure that is `Sync` and is called once per item: it may
  read outer variables through shared borrows of `Sync` types, and it may not assign to,
  move or exclusively borrow anything declared outside the loop. Each item (`x`,
  `chunk`) must be `Send` and is owned by its iteration, which is how disjoint mutable
  access is expressed.
* `continue` on the parallel loop runs the iteration's deferred cleanup.
  `break`, `continue` to an outer loop, `return` and `try` are not allowed in the body.
  `fail` is not allowed either. Use [`par.try_each`](#195-fallible-traversal)
  for a fallible callback.
* **Chunking.** `par (grain: n) for ...` requests at least `n` items per
  job unless the entire input is shorter. For `xs.chunks_mut(64)` and
  grain 4, a job handles at least four slices if four remain. The width
  of each slice stays the same regardless of the grain or worker count.

  The [worker pool](std/rt.md#indexed-worker-batches) distributes eligible
  range and slice loops, standard chunk loops and compositions of
  [`zip`](#193-pairing-iterators) and [`enumerate`](#194-numbering-remaining-items)
  over chunks using a shared ticket counter.
  Other bodies and user-defined `Split` iterators execute
  on the caller. [Work stealing](std/sched.md#multiple-dispatchers)
  applies to fresh cooperative tasks.

### 19.1 Deterministic reductions

[`std.par.map_reduce(xs, identity, map, combine)`](../std/par.ingot)
consumes the remaining items of a `Split` in a fixed binary tree.

* Empty input returns `identity` without calling either callback.
* One item returns `map(item)`. On nonempty input the identity is discarded.
* For `n > 1`, split at `n / 2` rounded down. Reduce each half and call
  `combine(left, right)`. This gives exactly `n` maps and `n - 1` combines.
  Five mapped values group as `((a, b), (c, (d, e)))`.

The grouping is independent of worker count and grain. With deterministic
callbacks, the same input and chunk boundaries give the same result even
for operations such as floating-point addition. Changing chunk boundaries
can change the result. The tree fixes operand order without promising an
order for side effects in separate branches.

The iterator `S` must implement `Split + Send + Discard`. The mapper
consumes `S.Item` where it is produced. The accumulator `A` must implement
`Owned + Send + Discard`. Both callbacks are shared. The mapper requires
`Sync + Fn(S.Item) -> A` and the combiner requires `Sync + Fn(A, A) -> A`.

On macOS and Linux the compiler can distribute [eligible reductions over read-only
chunks](impl/pipeline.md#worker-eligibility-for-map_reduce) across the
[worker pool](std/rt.md#deterministic-reduction-batches). Other reductions,
including all user-defined `Split` iterators, run inline.
A negative length or inconsistent child lengths trap T08. A missing or
extra item in a leaf, including a nonempty iterator reporting zero items,
traps T09.

### 19.2 Visiting each item

[`std.par.for_each(xs, f)`](../std/par.ingot) consumes the remaining
items of a `Split`. On normal return every item has been passed to
`f` exactly once and every call has finished. Empty or exhausted
iterators make no calls. The order is unspecified.

```ingot
import std.par.for_each;
import std.sync.Atomic;

fn count_newlines(bytes: []u8) -> i64 {
    let lines = Atomic[i64].init(0);
    for_each(bytes.chunks(4096), fn [&lines](chunk: []u8) {
        var n: i64 = 0;
        for b in chunk {
            if b == 10 { n += 1; }
        }
        _ = lines.add(n, .relaxed);
    });
    return lines.load(.relaxed);
}
```

The iterator requires `S: Split + Send + Discard`, the item requires
`S.Item: Send` and the shared callback requires `F: Sync + Fn(S.Item)`.
An item may borrow from the source or be [linear](../conformance/concurrency/par_for_split.ingot).
The callback takes it by value and must consume a linear item on every path.

Direct calls over `chunks`, `chunks_mut` and their compositions with
`zip` and `enumerate` can use the
[worker pool](std/rt.md#indexed-worker-batches) when the compiler can
check the callback and its callees. For example, each call to
`invert` below writes only its own slice.

```ingot
import std.par.for_each;

fn invert(part: []mut u8) {
    for i in 0..part.len { part[i] = 255 - part[i]; }
}

fn invert_bytes(bytes: []mut u8) {
    for_each(bytes.chunks_mut(4096), invert);
}
```

Workers can also share a read-only closure environment. For example, a
callback can read the same [color palette](../packages/ipalette/README.md)
while changing its own chunk of pixels. The usual `Sync` and borrow
checks apply. No worker can keep using the palette after the call returns.

The atomic counter in `count_newlines` keeps that closure on the caller.
Callbacks that need the task scheduler also run there.
[`ingot cost`](impl/tools.md#split-loop-cost-details)
shows the decision for each direct call. Both routes finish all callbacks
before the caller can reuse the input.

### 19.3 Pairing iterators

[`std.par.zip(a, b)`](../std/par.ingot) consumes two `Split` iterators and
returns a `Zip[A, B]` with item type `(A.Item, B.Item)`. The result can
borrow from both inputs. Its length is the smaller **remaining item
count**. A call to `next` advances both sides once if both have an item.
Otherwise it returns `.none` without advancing either side.

For example, pairing `"abcde".chunks(2)` with `"XYZW".chunks(1)` gives
`("ab", "X")`, `("cd", "Y")` and `("e", "Z")`. The extra `"W"` is never
requested. Chunk widths and final slice lengths can differ. Check the
source lengths and use the same width when pairing element by element.

`split_at(k)` splits **both** remaining iterators at item index `k`.
The left iterator yields the first `k` pairs and the right yields the
remaining pairs, retaining any unmatched suffix. Splitting outside
`0..=len()` traps T08. The same rules apply after consuming a prefix
of either input or of the pair iterator itself.

`zip` places no `Copy` or `Discard` bound on the items. The usual
[`par for` requirements](#19-par-for) apply to the iterator and tuple
when used in parallel. Consume each linear component exactly once.
See the [pairing examples](../conformance/concurrency/zip.ingot).

Direct `par for` loops and `for_each` calls can distribute a pair of
standard chunk iterators over workers. Either side can be shared or
mutable. Two mutable inputs can be [disjoint parts of one allocation](../conformance/concurrency/zip_disjoint.ingot).
The grain and loop index count pairs. Each worker constructs both
components at the same index, using each side's own width and remainder.
Pairs may nest. The [worker checks](impl/pipeline.md#worker-eligibility-for-par-for)
apply to the whole operation. User-defined iterators and reductions over
pairs run on the caller.

### 19.4 Numbering remaining items

[`std.par.enumerate(xs)`](../std/par.ingot) consumes a `Split` iterator
and returns an `Enumerate[S]` borrowing from the same sources. It yields
`(i64, S.Item)`. The next remaining item receives index zero, even if
the caller already consumed part of `xs`. A successful `next()` advances
the index by one. Exhaustion leaves it unchanged.

`len()` counts remaining items. If the next index is `b`, then
`split_at(k)` returns a left iterator starting at `b` and a right
iterator starting at `b + k`. The split preserves the indices of the
original enumeration regardless of traversal order. A split outside
`0..=len()` or an invalid remaining count traps T08. The exclusive
endpoint `b + len()` can equal `i64::MAX`.

For example, enumerate `"abcdef".chunks(2)` and split after one pair.
The right half yields `(1, "cd")` and `(2, "ef")`. A new `par for i, item`
over that half gives loop indices 0 and 1. Wrapping the half in another
`enumerate` also starts a new count at zero.

In `enumerate(zip(a, b))` the indices count pairs. In
`zip(enumerate(a), enumerate(b))` the two indices can differ after
independent calls to `next` or `split_at`. The shorter remainder still
determines the number of pairs. Each [numbered item](../conformance/concurrency/enumerate.ingot)
keeps its borrow and ownership obligations. A linear item must be consumed
even if the caller only needs its index.

In eligible `par for`, `for_each` and `try_each` batches, workers compute each
index from its own saved base and the item's position in the batch.
Neither the worker count nor the grain changes the numbering.
Reductions over numbered items run on the caller.

### 19.5 Fallible traversal

[`std.par.try_each(xs, f)`](../std/par.ingot) consumes a `Split` iterator
and returns `void ! E`. On success every remaining item has been visited
exactly once. Empty and exhausted iterators succeed without calling `f`.

```ingot
import std.par.enumerate;
import std.par.try_each;

fn check_ascii(bytes: []u8) -> void ! i64 {
    try try_each(
        enumerate(bytes.chunks(1024)),
        fn [](item: (i64, []u8)) -> void ! i64 {
            let (chunk, part) = item;
            for i in 0..part.len {
                if part[i] >= 128 { fail chunk * 1024 + i; }
            }
        },
    );
}
```

The example returns the byte offset of a non-ASCII byte on failure.
If several chunks fail, the first callback to claim the error slot
wins. That offset need not be the smallest. The claim closes admission
to this traversal. A callback admitted before the claim may still
start, finish its writes or report another error. Every admitted call
finishes before `try_each` returns, including its deferred cleanup.
Writes remain visible and the caller can reuse borrowed buffers.
Unvisited items need not form a suffix. A trap still ends the process.

As for [`for_each`](#192-visiting-each-item), `S: Split + Send + Discard`
and `S.Item: Send`. The callback requires `F: Sync + Fn(S.Item) -> void ! E`.
It must consume every [linear item](../conformance/concurrency/try_each_linear.ingot)
on both success and failure. Stopping iteration can discard the remaining
iterator without producing more items. The [error bounds](../conformance/concurrency/try_each_bounds.ingot)
are `E: Owned + Send + Discard`. A worker can send the winning error back
without retaining a borrow and discard any losing error. The caller must
handle the [result](01-core.md#63-handling).

[Eligible direct calls](impl/pipeline.md#worker-eligibility-for-try_each)
over shared and mutable chunks, including nested `zip` and `enumerate`,
can use the worker pool. The generic implementation visits items on the
caller in iterator order. It returns immediately on failure without
another call to `next`.

### 19.6 Sorting mutable slices

[`std.par.sort`](../std/par.ingot) uses the element's `Ord` implementation.
`std.par.sort_by` accepts a shared comparator. Both reorder the slice in
place and finish all comparisons and moves before returning.

```ingot
pub fn sort[T: Ord + Send](xs: []mut T) { .. }
pub fn sort_by[T: Send, F: Sync + Fn(&T, &T) -> Ordering](xs: []mut T, compare: F) { .. }
```

For example, to put the largest values first, reverse the comparison.

```ingot
import std.par.sort_by;

fn descending(xs: []mut i64) {
    sort_by(xs, fn [](a: &i64, b: &i64) -> Ordering { return b.cmp(a); });
}
```

The comparator must define a consistent total order. Equal elements
may change relative order. Do not depend on the number or order of
comparator calls. Even an inconsistent comparator that returns normally
leaves a permutation of the input and the sort terminates.

The [element bounds](../conformance/concurrency/par_sort_bounds.ingot)
allow [linear values](../conformance/concurrency/par_sort_linear.ingot).
Each comparison borrows two elements of one exclusively held range.
Moving elements requires `Send`, with no `Sync`, `Copy` or `Discard`
requirement on the elements. The comparator itself must be `Sync`.

For 1,024 or more elements, both functions first check adjacent pairs.
They return early for nondecreasing input and reverse nonincreasing
input in place. The scan stops as soon as it sees both an increase
and a decrease.

Mixed inputs are partitioned around a median-of-three pivot, skipping
the equal band. [Eligible direct calls](impl/pipeline.md#worker-eligibility-for-sort)
on the main thread can use the [worker pool](std/rt.md#sorting-batches)
from 16,384 elements. Smaller inputs, one configured worker and
ineligible calls use direct introsort on the caller.

The parallel path groups disjoint ranges for up to six partition rounds.
The caller checks that each batch is ordered, in bounds and nonoverlapping.
It waits for the whole batch to finish before reusing the 64 stack slots
for the next ranges. Empty and singleton children need no more work.
Ranges of 1,024 elements or fewer finish within one job. When the
remaining ranges together hold at most 4,096 elements, the caller
finishes them directly.

Each remaining range finishes by recursing only on the smaller side
and iterating over the larger one. All partitions on a path, including
the batch rounds, count toward a limit of `2 × floor(log₂(n))` for
initial length `n > 0`. At the limit the sort uses [heapsort](std/plan.md#sorting).
Ranges of at most 16 elements use insertion sort. This bounds worst-case
comparisons by O(n log n) and stack use by O(log n) per participant.
The sort needs no element buffer. The pool can allocate shared runtime
resources when starting its helpers.

## 20. `Send` and `Sync`

| Property | Meaning |
|---|---|
| `Send` | a value of this type may be moved to another task |
| `Sync` | a `&T` may be used from several tasks at once |

Both properties govern transfers between tasks. The native scheduler
pins a started task to its first dispatcher. This is an implementation
choice. Safe code must not rely on an OS thread identity.

Both are computed structurally: a struct, enum, tuple or array has the property if all
its parts do, and a container's allocator counts as a part. The base cases:

| Type | `Send` | `Sync` |
|---|---|---|
| scalars, vectors, `fn` pointers | yes | yes |
| `&T` | if `T: Sync` | if `T: Sync` |
| `&mut T` | if `T: Send` | if `T: Sync` |
| `*T`, `*mut T` | no | no |
| `Atomic[T]` | if `T: Send` | if `T: Send`, so that `Atomic[*mut T]` gets neither without an `unsafe impl` |
| `Mutex[T]` | if `T: Send` | if `T: Send` |
| `Chan[T, A]` | if `T: Send` and `A: Send` | if `T: Send` and `A: Sync` |
| `RwLock[T]` | if `T: Send` | if `T: Send + Sync`, because readers share a `&T` |
| `Arena`, `FixedBuf` | yes | no |
| `Arc[T, A]` | if `T: Send + Sync` | if `T: Send + Sync` |
| a closure | if every capture is | if every capture is |
| `&dyn I` | if `Sync` is a supertrait of `I` | if `Sync` is a supertrait of `I` |
| `&mut dyn I` | if `Send` is a supertrait of `I` | if `Sync` is a supertrait of `I` |
| `&dyn Fn(..)`, `&mut dyn FnMut(..)` | no | no |

`Mutex`, `RwLock`, `Chan` and `Once` also require their contents to be `Owned`
(section 13.6).

A type built on raw pointers gets the properties only through `unsafe impl Send for T {}`
and `unsafe impl Sync for T {}`. Because safe code has no unsynchronized interior
mutability except the arena, almost every type an agent writes is both, and the checker
has something to say only when a borrow of an arena or a raw pointer crosses a task
boundary.

## 21. Shared state and communication

All of these are in `std.sync`. None of them is special to the compiler apart from the
atomics, which map to single instructions.

**Atomics.** `Atomic[T: AtomicValue]`: integers, `bool`, raw pointers to `Owned` types
and payload-free `copy enum`s (section 8). It is built on the atomic builtins of section 15.
Every operation names its ordering: `x.load(.acquire)`, `x.store(v, .release)`,
`x.add(n, .relaxed)`, `x.compare_exchange(old, new, .seq_cst, .relaxed)`.

**Locks.** A `Mutex[T]` owns the data it protects, so the data cannot be reached
without the lock:

```ingot
static table: Mutex[Stats] = Mutex[Stats].init(Stats.zero());

fn record(n: i64) {
    var g = table.lock();
    defer { g.unlock(); }
    g.get().total += n;
}
```

The guard is a linear view of the mutex. `get(self: &mut Guard[T])` gives
`&mut T from self`. Forgetting to unlock is a compile error. `RwLock[T]` is the same with `read()` and `write()`.

**Channels.** [`Chan[T, A]`](std/sync.md#6-chant-a) is a bounded multi-producer
multi-consumer FIFO of `Owned` values. `try_send(v)` transfers ownership on
success and returns `.full(v)` or `.closed(v)` on failure. `try_recv()` takes
the oldest value or, when empty, returns `.none` if open and fails with
`.closed` if closed. Neither operation waits for space or data.

`send(&self, v: T)` parks while full and returns `v` on failure. `recv(&self)`
parks while empty and fails with `.closed` once a closed channel has drained.
Both check cancellation before each attempt, including after a wake.
Cancellation returns `.canceled(v)` or `.canceled` without changing the
queue. The [native scheduler](std/sched.md#selecting-on-channels)
supports direct calls and `select` over receives, timers and task
completion. `Scope.canceled` below remains planned.

**Waiting on several things.** A function declared `waitable fn` is an operation the
scheduler can wait for without committing to it. `select` waits for the first of several:

```ingot
loop {
    select {
        r = inbox.recv() => {
            let msg = r catch _ => { break; };       // the channel was closed
            try process(msg);
        }
        _ = stop.wait() => { break; }
        _ = try clock.after_ms(250) => { try flush(out); }
    }
}
```

**Operations.** `std.task.Wait` is the interface of an operation the scheduler can
wait for:

```ingot
pub interface Wait {
    type Output;
    /// One attempt. It must not block. `.some(v)` completes the operation with `v`.
    /// `.none` means it is not ready: nothing was consumed, nothing that another task
    /// can observe was changed, and `cx` was told what to wait for.
    fn poll(self: &mut Self, cx: &mut WaitCx) -> ?Self.Output;
}
```

A `waitable fn` declared `-> R` has a body that **prepares** an operation: every
`return` gives a value of one type `W`, where `W: Wait + Discard` and `W.Output` is `R`.
The body leaves only by such a `return`: `fail`, a `try` that propagates out of the
body, and reaching the end of the body are E1410. A preparation cannot fail; an error it
finds is kept in `W` and given by the first `poll` (`R` may be `T ! E`).
The preparation runs once, must not block, and changes nothing another task can
observe. Its receiver is a shared borrow and its other parameters are `Discard`, so an
operation that is not chosen is simply dropped (E1410 otherwise).

* A direct call `x.f(args)` of a `waitable fn` runs the preparation, waits until the
  operation completes, and has type `R`.
* Each arm of a `select` is `pattern = call => block`, and the call may be written under
  `try`. `select` runs the preparation of every arm, arm by arm from the first, each
  left to right (section 5.1). Then it polls the operations, in a random order each
  time, until one completes. That arm's block runs, with the pattern bound to the
  result; the other operations are dropped, having had no effect. So a losing
  `Chan.recv` consumes nothing, and if several operations are ready, one is picked
  uniformly at random.
* Under `try`, the arm's call applies `try` to the result when the arm is chosen, as it
  would in a `let`: the pattern binds the success value, and an error leaves the
  function as any propagating `try` does.
* An optional last arm `else => block` is taken when no operation completes on the
  first round of polls, which makes the `select` non-blocking.
* `cx.canceled()` is true when the scope of the waiting task is canceled. An operation
  that observes cancellation (section 22) then completes with its `.canceled` error;
  one that does not is unaffected.
* The waitable functions of the standard library are `Chan.recv`, `Task.wait` (then
  `join()` returns at once), `Clock.after`, `Clock.after_ms` and `Scope.canceled`, which
  completes when the scope is canceled. `Scope.is_canceled()` reads the flag without
  waiting. The runtime half (`WaitCx`, wait queues, the `select` entry) is `std`'s and
  is not language.
* I/O operations are not waitable. Two of the three systems complete I/O instead of
  reporting readiness, and a started read cannot always be withdrawn without losing
  data. Code that must wait for I/O or something else gives the I/O to a child task and
  selects on a channel or on `Task.wait`.

## 22. Cancellation

* Every scope has a cancel flag. `s.cancel()` sets it for the scope and for every scope
  opened by code running inside it. A scope is also canceled when its block is left by
  a failing function (section 18).
* Cancellation is cooperative and is delivered as an error value. In a canceled scope
  these operations fail with their module's `.canceled` error instead of blocking: I/O,
  `Chan.send` and `Chan.recv`, and timers, on their own or as a `select` arm.
  A [file or stream transfer](std/sched.md#file-and-stream-io) already
  submitted to the OS must finish before its caller can release the buffer
  or close the file. Cancellation does not undo transferred bytes.
  CPU-bound code polls `task.canceled()`.
* `Mutex.lock`, `Task.wait`, `Task.join` and the wait at the end of a scope do not observe
  cancellation. Each waits for something that is itself bound to finish.
* Nothing is ever stopped from outside. A task ends by returning, so its `defer` blocks
  always run and linear values are always consumed.
* [`par.try_each`](#195-fallible-traversal) stops admitting items on
  failure. Its stop signal is local to the traversal and leaves the
  enclosing scope's cancellation state unchanged. `task.first_of` uses
  scope cancellation on the first success.

## 23. The runtime and its costs

This section is normative only where it says "must".

* **Workers.** The [native scheduler](std/sched.md#multiple-dispatchers)
  starts additional dispatchers on demand. Independent tasks can run
  simultaneously. Correctness must not depend on a particular thread count,
  task order or scheduling delay. Seeded tests use one dispatcher.
* **Spawn** must not allocate from the general heap. The runtime creates
  a record in reserved storage. Before its first dispatch, a cooperative
  task can be stolen from the spawning worker's deque. Once started, it
  resumes on that dispatcher after every yield and park.
* **Task memory.** `spawn` is not a fallible operation. If the runtime cannot get
  memory for a task record or a stack, the program traps (section 16.1), in the same
  class as stack exhaustion. A program that must bound its memory bounds the number of
  tasks it starts *at once*: a task's record is recycled when the task has finished
  and nothing can join it (a statement-form `spawn`), or at its `join`, not at the end
  of the scope, so a long-lived scope that keeps spawning (a server's accept loop) does
  not grow.
* **Stacks.** A cooperative child runs on a stack taken from a per-worker cache.
  Stacks are fixed-size regions of reserved address space with a guard page, committed
  on demand: by first touch on macOS and Linux, and on Windows by a guard page that the
  runtime's fault handler moves down as the stack grows. On Windows the runtime also
  updates the thread's recorded stack bounds at every task switch, which the system
  needs for exception dispatch. Stacks never move, so borrows into a stack stay valid.
  The default reservation is 1 MiB and the root package can change it with
  [`[runtime] task_stack`](05-tooling.md#33-packages-and-builds). The current
  [scheduler](std/sched.md#task-stacks) uses this budget for every
  cooperative child. With [spawn workers](std/sched.md#spawn-workers)
  enabled, eligible numeric computations may run to completion on a
  helper's native stack. Only dispatchers schedule parking tasks.
  A future whole-program analysis could infer a smaller bound when the
  call graph has no recursion or indirect calls.
* **Blocking.** Parking a task switches stacks in user space and saves callee-saved
  registers and floating-point control state. Socket readiness uses kqueue on macOS
  and epoll on Linux. [File and stream transfers](std/sched.md#file-and-stream-io)
  can run on bounded helper pools. Windows support will use I/O completion ports.
* **Foreign calls** run on the calling task's stack unless the declaration is marked
  `extern "c-bigstack"`, which switches to the worker's own stack first. A foreign call
  that blocks in the kernel blocks its worker. Declaring it `extern "c-blocking"` tells
  the runtime to hand the worker's queue to a spare thread first.
* **Calls from foreign code.** The body of an `export fn` runs outside any task,
  whichever thread calls it, including a worker that is running foreign code. Outside
  a task, entering a `scope`, `spawn`, `par for`, `select` and every operation that
  would park trap (T17), whether or not anything would be spawned. `task.run(f)` is the
  way in: it runs `f` as a task and blocks the calling thread until `f` returns. A
  `Task` or a `&Scope` cannot cross the boundary: neither is an FFI type.
* **Assembly in std.** The stack switch is a short assembly file per target in
  `std.sys`, named by `std`'s manifest (`[link.<target>] asm`, section 33). No other
  package may list assembly sources.
* **No preemption.** A cooperative task runs until it blocks,
  returns or calls `task.yield()`. A yield lets another eligible task go
  next and returns immediately if there is none. In [seeded tests](std/sched.md#scheduling-and-replay)
  a spawn can also hand control to another task. The OS still preempts
  worker threads.
* **Deadlock.** If every task is parked and no timer, I/O or blocking foreign call is
  pending, the runtime
  traps with the list of parked tasks and what each waits for.
* **Thread-bound foreign state.** Dispatcher pinning does not give a task
  exclusive use of a thread. The planned `thread.spawn(s, f)` runs `f` on
  its own thread as a child of scope `s`, with the borrowing rules of
  `spawn` (`f` is stored `into s`) and the scope's wait.
