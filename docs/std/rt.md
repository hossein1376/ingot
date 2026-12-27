# `std.sys.rt`: the runtime boundary

```ingot
import std.Env;
import std.par.Split;
```

Updated for the language designer's second review (spec `720763f`): the trap ABI,
the generated entry, waitable operations instead of `WaitOp`, chunked `par for`
bodies, the foreign-thread rule, thread-local state and the stack switch.

`std.sys.rt` is the only part of `std` the compiler calls by path. It is written in
Ingot like the rest of the library; the entries below are its ABI, not a public API.
Everything outside this module reaches the runtime through `std.task`, `std.sync`,
`std.io`, `std.fs`, `std.net` and `std.time`. The module is split into link groups so that a program
that never blocks or spawns does not link the scheduler:

| Group | Contains | Linked when |
|---|---|---|
| core | entry, `trap`, stack probe | every executable |
| sched | scope, task, park/wake, select, `par for` | a `scope`, `spawn`, `par for`, `select`, or a blocking std call is reachable |
| compute workers | [synchronous batches](#41-parallel-kernel-workers) | a call to `kernel_chunks` or `par_for_pool` is reachable |
| spawn workers | [asynchronous compute tasks](sched.md#spawn-workers) | an eligible `spawn` is reachable |
| I/O workers | [file and stream transfers](sched.md#file-and-stream-io) | `ReadAtFile.read_at` is reachable or the program uses both the scheduler and stream transfers |
| test | `test_start` or `bench_start`, the manual clock | `ingot test` or `ingot bench` |
| os | the `extern` declarations of the three systems | the group that uses it |

`std.sys.rt.os` is selected with `when @target.os == ...`. Only its declarations are
`extern`; every signature below is Ingot.

## 1. Core

```ingot
pub copy enum TrapCode: u8 {
    t01, t02, t03, t04, t05, t06, t07, t08, t09,
    t10, t11, t12, t13, t14, t15, t16, t17,
}

/// A static record per trap site, emitted by the compiler (pipeline §7).
pub copy struct TrapSite {
    pub code: TrapCode,
    pub file: []u8,
    pub line: i32,
    pub col: i32,
    /// The fixed text of the message: the operator, the type name, the source text of
    /// an assertion. Bytes 1, 2 and 3 print signed operands `a`, `b` and `c`.
    /// In T06, byte 4 prints `a` as an unsigned shift count.
    pub text: []u8,
}

/// The compiler's only trap entry. `a`, `b` and `c` are the run-time operands the
/// catalog's message prints (`{i}`, `{len}`, `{lo}`, `{hi}`, `{n}`), in its order.
pub fn trap(site: &TrapSite, a: i64, b: i64, c: i64) -> never

/// Called at function entry when the frame is larger than one page. Touches each page
/// below the caller's stack pointer; a guard-page fault reaches `stack_overflow`.
pub noinline fn stack_probe(bytes: i64) -> void

pub fn stack_overflow() -> never

/// The process entry when no scheduler entry is reachable. `entry` is the
/// compiler-generated `fn(&Env) -> i32` for the root package. A harness entry
/// passes its table of blocks to `test_start` or `bench_start`. The compiler emits the
/// target's process entry symbol, which calls this (pipeline §8).
pub(pkg) fn start(argc: i32, argv: *mut *mut u8, envp: *mut *mut u8, entry: fn(&Env) -> i32) -> never

/// Runs the one test the harness named. `env.args[1]` is its decimal index
/// in `tests`, `env.args[2]` its temporary directory and `env.args[3]` the
/// decimal u64 seed. The test's `Env` has a
/// filesystem rooted in that directory and `args` holding `argv[0]` only.
pub(pkg) fn test_start(env: &Env, tests: []fn(&testing.TestEnv) -> i32) -> i32

/// The same table ABI for benchmarks. Arguments after the directory
/// are the iteration count and the harness's private result path.
pub(pkg) fn bench_start(env: &Env, benches: []fn(&testing.TestEnv) -> i32) -> i32
```

A test block is compiled as a function `fn(&testing.TestEnv) -> i32`, and
`@test_env()` is its parameter (tools.md §3, `ingot test`): the `TestEnv` lives in
the shared runner's frame for the whole test, so no global state holds it. A `try` that
leaves the block prints `error: `, the error formatted as `{}` and a newline to
standard error, then returns 1. Arguments the harness did not write (a wrong count, an index
out of range, a non-decimal index) make `test_start` return 2.

The harness creates a private directory for each test. `test_start` opens it
before calling the test and closes it on return. Failure at either step
also returns 2. The [filesystem capability](fs.md) uses that directory's
descriptor for all opens. Entry points that create environments are package
private so a test cannot obtain the process capability by calling `start`.

The [benchmark harness](../impl/tools.md#ingot-bench-path---filter-text---iterations-n)
uses the same environment setup. Each call receives the same `&TestEnv`
until the requested iterations finish or a call fails. The runtime samples
the OS monotonic clock around that loop. On M4, `proc_pid_rusage` with
`RUSAGE_INFO_V4` supplies cumulative process counters before and after
timing. An unavailable or non-increasing counter has no usable delta.

The harness writes the result file outside the block's temporary root,
using the process filesystem. On success it writes elapsed
nanoseconds, cycles and instructions as three decimal totals, with zero
for unavailable counters. Linux currently reports elapsed time only.
Neither standard stream carries measurements.

`start` builds the process's `Env` from `argc`, `argv` and `envp` and calls
`entry` once. Only `start_tasks` installs the [child stack guard
handler](sched.md#task-stacks). LLVM emits the inline probes in place of
the `stack_probe` call shown above. The process exits with status 101 after `trap` and
with the status `entry` returns otherwise. The generated `entry` prints
a returned error in the same way as a test and returns 1.
`start` itself performs no formatting and allocates nothing from an
allocator. The one memory it needs, the table behind `Env.args` (one `[]u8` per
argument, pointing into `argv`'s strings), is a single region reserved from the
operating system through `std.sys` (`mmap` or `VirtualAlloc`), sized for `argc` entries,
filled once and never freed. If the operating system refuses that region, `start` traps
T12 at `<runtime>:0:0` (diagnostics.md §18) before `entry` runs. The capability values
of `Env` are built by their modules' `pub(pkg)` constructors (`env.md`).

On macOS and Linux both entry paths initialize the reader for standard input (0)
and separate writers for standard output (1) and standard error (2).
Each system call requests at most `INT_MAX` bytes. On `EINTR` the runtime
retries a failed call. A positive short read returns to the caller
immediately, while `write_all` continues with the unwritten suffix.

Before calling user code the runtime ignores `SIGPIPE`
so a broken pipe produces a write error and the application can clean up.
This disposition affects the whole process, including tests and foreign
code. Diagnostic output bypasses cancellation and writes directly to
standard error, even when a task-aware stream would park.

The compiler lowers [supported formats](plan.md#standard-output-and-formatting)
to private helpers in [`std.sys.rt`](../../std/sys/rt.ingot). It evaluates
the arguments before issuing any writes. `format_bytes` writes an exact
slice. `format_integer` receives sign- or zero-extended bits and uses a
65-byte stack buffer, enough for the smallest `i64` in binary with its sign.
`format_hex` emits pairs of hex digits. `format_quoted` escapes byte slices
inside structural values. `format_float` passes the original precision
and bits to [`std.text`](text.md#decimal-numbers) for finite numbers,
using a 32-byte stack buffer for the output.

For float fields, `format_float_field` takes a signed 64-bit precision.
`-1` selects the shortest spelling. Otherwise, `std.text.fixed_finite`
rounds finite values once and returns digits in a 1,077-byte stack buffer.
This fits `-0.` and the 1,074 fractional digits of the smallest binary64
subnormal. The writer streams any additional zeros.

`format_integer_field` and `format_float_field` share `format_number`.
It places a minus sign before any zero padding and subtracts trailing
zeros from the remaining width to avoid overflowing the length. Padding
and repeated zeros use chunks of at most 128 bytes. For hex slices,
`format_slice_field` subtracts the input length from the
width twice, stopping as soon as no padding is needed. This avoids
overflow from doubling the length of a large input.

The optional writer is present for `@format`. Debug output and error
lines use standard error. Status 0 means success, 1 means
`WriteErr.failed` and 2 means `WriteErr.canceled`. A failed fragment stops
its structural printer, including
any element loop. Later fragments of the same operation receive the
failure status and skip both writes and custom printers.

`format_custom[T: Format]` lends a [`Formatter`](../../std/fmt.ingot) to
the selected method, then returns its status. A nested `@format` starts
with the formatter's current writer and status and records any failure
before returning to the method. Only `std.fmt` needs to know how these
fields are stored. A new call on the original writer starts with a fresh
status. A failed buffered writer still rejects the write.

`format_field` passes a borrowed value and its matching generated
printer to [`Writer.render_field`](../../std/io.ingot). The printer
runs once with a task-local writer that lives until the call returns.
Left alignment forwards each fragment and subtracts its length from
the remaining width, stopping at zero. On return the writer sends any
trailing spaces.

Right alignment holds a prefix while its length is strictly below
the width. If a fragment reaches the width, the writer drains the
prefix and forwards that fragment and all later bytes. Otherwise it
writes the leading spaces before draining the prefix at the end.
Comparing each fragment with the remaining width first keeps the
addition safe even at the maximum field width.

The first 256 pending bytes fit inline. Beyond that, the writer maps
private pages for at least 16 KiB and grows by doubling or to the
required length, whichever is larger. Capacity stops at the 2⁶²-byte
slice limit. Exceeding it or failing to acquire storage reports
`WriteErr.failed`. Replacement copies only initialized bytes. A drain
or error releases the mapping even when a write transferred only a
prefix. The [Rocq model](../../proofs/core/writer-prefix.md) checks
the bounds and lifetime of this scratch space.

The same `?&Writer` calling convention also handles [buffered output](plan.md#buffered-output).
Each fragment goes through `Writer.write_all`. A buffered writer borrows
its downstream writer and its scratch slice. A private `Cell[i64]` holds
the pending length or a negative failure marker. Only the current task
can use the writer. Submitting bytes can park during a downstream write.
The suspended task retains exclusive access to its scratch and count.
Downstream borrows point to previously constructed
writers, and scratch is never lent back to clients. These constraints
allow the implementation to mutate the count and the exclusively held
bytes through a shared `&Writer`.

Generated `Hash` methods use two private runtime entry points.
`hash_word(state: &mut Hasher, bits: u64, width: i64)` feeds the low
`width` bytes of a word in little-endian order. The compiler supplies
1, 2, 4 or 8. `hash_bytes(state: &mut Hasher, bytes: []u8)` feeds a
complete byte slice including its length. Both delegate to
[`std.hash`](hash.md), which owns the state layout and mixing algorithm.

On Windows there is no C runtime: the entry symbol takes no arguments and `start`
reads the command line and environment from the system (05-tooling §33.2, review 2
U3). On macOS and Linux the system's start code calls the entry with `argc`, `argv`
and `envp`.

LLVM emits inline stack probes at the target page size on macOS and
Linux. The fault handler reports guard-page faults without allocating.

## 2. Tasks and scopes

```ingot
/// Runtime state behind `std.task.Scope`. Opaque: only `rt` reads its fields.
pub struct ScopeState { ... }

/// One task record. Opaque: the scheduler allocates and recycles it.
pub struct TaskRecord { ... }

/// One live task. `result` points into the scope-owned argument record.
/// A detached spawn returns null pointers because it can complete
/// and release its record before the parent resumes.
pub copy struct TaskRef {
    pub record: *mut TaskRecord,
    pub result: *mut u8,
}

/// Initializes the state of a `scope` block. Called once, before its body.
pub fn scope_enter(state: *mut ScopeState) -> void

/// Starts `start(args)` as a task in `state`. Arguments are copied into scope memory
/// now; the result slot begins at the first suitably aligned offset after them.
/// `detached` is true for a statement-form `spawn`, which has no handle: its record is
/// recycled when the task finishes. (The name is `task_spawn`, in the family of
/// `task_wait` and `task_join`, from when `spawn` was a reserved keyword.)
pub fn task_spawn(
    state: *mut ScopeState,
    start: fn(*mut u8),
    args: *u8,
    args_size: i64,
    args_align: i64,
    result_size: i64,
    result_align: i64,
    detached: bool,
) -> TaskRef

/// Waits for this task and releases its record. Does not observe cancellation.
/// `Task.join` calls `task_wait`, moves the result out of `result`, and only then calls
/// this, so the result is never read from a recycled record.
pub fn task_join(task: TaskRef) -> void

/// Blocking completion check used by `Task.join`. `Task.wait` polls the
/// same state with `task_complete` and registers through `run_select`.
pub fn task_wait(task: TaskRef) -> void

/// Waits for every task spawned in the scope. Does not observe cancellation.
pub fn scope_wait(state: *mut ScopeState) -> void

/// Sets the scope's cancel flag and every scope opened inside it.
pub fn scope_cancel(state: *mut ScopeState) -> void

pub fn scope_canceled(state: *ScopeState) -> bool

pub fn task_canceled() -> bool

/// Waits used by std.sync. Each send takes a snapshot before the
/// operation. A wake lets each matching task retry.
/// Only senders use park_channel. Receivers use run_select.
pub(pkg) fn poll_generation() -> u64
pub(pkg) fn park_channel(key: *u8, generation: u64)
pub(pkg) fn wake_channel(key: *u8, sending: bool)
pub(pkg) fn park_mutex(key: *u8, state: &Atomic[u8])
pub(pkg) fn wake_mutex(key: *u8)

pub(pkg) fn task_yield() -> void

pub copy enum QosClass: u8 { performance, efficiency }
pub fn set_qos(class: QosClass) -> void

/// The process entry when the scheduler is linked. `entry` runs as the root task.
pub(pkg) fn start_tasks(
    argc: i32,
    argv: *mut *mut u8,
    envp: *mut *mut u8,
    entry: fn(&Env) -> i32,
    stack_size: i64,
    stream: ?StreamRoute,
) -> never
```

The compiler allocates one `std.task.Scope` (with its `Cell` and `ScopeState`) per
`scope` block, calls `scope_enter` with the address of that state, and uses the address
as the `Scope` behind `s`. `scope_wait` is the lowering of `scope_wait(s)` and is
emitted after the block's locals have ended. On an error exit the compiler emits
`scope_cancel` before it. `task_spawn` never returns a failure: if the runtime cannot get a
task record or stack, it traps T12.

`task_spawn` copies `args_size` bytes from `args`, aligned to `args_align`, into memory owned
by the scope, and computes `result` at the next offset aligned to `result_align`. The
generated thunk has type `fn(*mut u8)` and takes the address of that copy; it writes the
return value at `result`. The compiler knows the same offset, so `Task.join` casts
`result` to `*mut R` and moves the value out. Argument and result records are not
dropped by the runtime; the language's move rules require every result to be joined or
forgotten, and statement-form spawns have `void` results.

`task_spawn_pool` has the same signature, argument copy and result
layout as `task_spawn`. It chooses the [execution route](sched.md#spawn-workers)
before enqueueing. Both routes use the same scheduler completion and
reclamation rules. Pool initialization maps fixed service storage once.
Posting reuses the fixed queue and the task's existing record.

A task record is recycled at `task_join`, or when the task finishes if it came from a
statement-form `spawn`, so a scope that keeps spawning (an accept loop) does not grow
(03-concurrency §23). A handle given to `@forget` is never joined; its record is
recycled by the scope's wait. Dedicated OS threads as scope children
remain planned.

**Thread-local state.** Each dispatcher uses a pthread key for its current
task and a private slot for the dispatcher stack pointer. The task's owner
is fixed at first dispatch. The [stack switch](sched.md#task-stacks) saves
the callee-saved registers and floating-point control state, then swaps
stack pointers. The scheduler lock stays with that thread until the switch
completes. A returning child's stack and record can be recycled only
after the switch back to the dispatcher.

The scheduler shares record storage and caches stacks per dispatcher.
`task_spawn` and parking must not call the general heap. Leaving a
`scope` without `scope_wait` is a compiler bug.

The compiler selects `start_tasks` for a reachable `park_channel`,
`park_io`, `park_read`, `task_yield` or `run_select`
even in a program without a `scope`. Its final argument is an optional
stream routing function. The compiler supplies it if stream operations
are reachable, including through generated printers. A stream operation
alone does not require scheduler startup. Lowering a runtime function value
also queues its body. This covers both the assembly switch's `run_task`
entry and the OS stack-fault callback. A mutex-only program can reach the switch through its contention
path. The driver resolves assembly paths against the standard library
directory and passes them to Clang when the module references `ingot_switch`.

## 3. Park, wake and select

The [native implementation](sched.md#native-selection) uses
the package-private operations in §2 and a mutable array of arm descriptors
for `run_select`. A parked task lends the dispatcher a stack wait set with
optional channel and task-completion keys per arm and the earliest
requested deadline.
Its optional deadline reserves no sentinel, so both zero and the largest
`i64` are valid ticks. The dispatcher sleeps only when no task can run and
rechecks the absolute deadline after waking or receiving an interrupt.

The [scheduler lock and notification generation](sched.md#multiple-dispatchers)
protect registration against a concurrent wake. The interfaces below
describe the longer-term design including tickets.

```ingot
/// A waiter is allocated by the caller and stays valid until `wake` or the return of
/// `park`. One waiter is one event; it is not reused after it has fired.
pub struct Waiter { ... }

pub copy enum ParkResult: u8 { woken, canceled, timed_out }

/// The largest `i64`: no deadline. (Zero is a real instant: the test clock starts at
/// monotonic zero.)
pub const no_deadline: i64 = 9223372036854775807;

/// `deadline_ns` is a monotonic deadline in nanoseconds, or `no_deadline`.
pub unsafe fn park(waiter: *mut Waiter, deadline_ns: i64, cancelable: bool) -> ParkResult

pub unsafe fn wake(waiter: *mut Waiter) -> void

/// What a `std.task.Wait` operation's `poll` is given (03-concurrency §21).
pub struct WaitCx { ... }

impl WaitCx {
    /// True when the waiting task's scope is canceled.
    pub fn canceled(self: &WaitCx) -> bool
    /// Wake the task when `queue` is signaled after `ticket`.
    pub fn on(self: &mut WaitCx, queue: &WaitQueue, ticket: u64) -> void
    /// Wake the task at a monotonic deadline.
    pub fn until(self: &mut WaitCx, deadline_ns: i64) -> void
}

/// A queue of waiting tasks with tickets, so that a wake between a poll and the park
/// is not lost: a poll reads the ticket, and the park returns at once if it moved.
pub struct WaitQueue { ... }

/// One arm of a `select`, as the compiler passes it: the prepared operation, the
/// generated poll function for its type, and the place for its result.
pub copy struct SelectArm {
    pub op: *mut u8,
    pub poll: fn(*mut u8, &mut WaitCx, *mut u8) -> bool,
    pub result: *mut u8,
}

/// Polls the arms in a random order each round until one completes; returns its index,
/// or -1 for the `else` arm when `has_else` and nothing completed on the first round.
pub fn select(arms: []SelectArm, has_else: bool) -> i64
```

`park` parks the calling task; the waker need not be a task (a foreign callback may
call `wake`, which is why the pointer is `unsafe`). `cancelable` is true for I/O,
`Chan.send`, `Chan.recv` and timers, and false for `Mutex.lock`, `Task.join`,
`WaitGroup.wait` and the scope wait. A `poll` consumes only when it returns `.some`
(its `true` here), and the polls run one after another on the selecting task, so a
losing arm has had no effect and no commit protocol between arms is needed. A direct
call of a waitable function is a `select` over one arm with no `else`.

## 4. `par for`

```ingot
/// The compiler-generated body runs one chunk: it iterates the indices `lo..hi` itself,
/// forming each item from its index, so the hot loop has no indirect call per item and
/// can be vectorized.
pub fn par_for_range(
    lo: i64,
    hi: i64,
    grain: i64,
    body: fn(captures: *mut u8, lo: i64, hi: i64),
    captures: *mut u8,
) -> void

/// Submit an eligible loop over ordinals 0..n to the synchronous pool.
unsafe fn par_for_pool(
    n: i64,
    grain: i64,
    body: fn(captures: *mut u8, lo: i64, hi: i64),
    captures: *mut u8,
) -> void

/// Each callback receives the shared capture tuple, an item and its global index.
pub fn par_for_split[S: Split + Send + Discard, C: Copy + Sync](
    it: S,
    grain: i64,
    body: fn(C, S.Item, i64),
    captures: C,
) -> void
```

A `par for` over a range or a slice uses a counted index space.
Phase 8 lowers the loop body
to a function of one item (the capture record, the item, the index when written); the
back end generates the chunk function `body` from it, which loops over its indices
`lo..hi` and calls the item body, inlined. The runtime is given the index space, never
the loop's own bounds: the compiler counts the iterations, `n`, and calls
`par_for_pool(n, grain, ...)` for [eligible bodies](../impl/pipeline.md#worker-eligibility-for-par-for)
or `par_for_range(0, n, grain, ...)` on the calling task.
A range `a..b step k` is `n = ceil((b - a) / k)`
indices, an inclusive one `(b - a) / k + 1`, both computed in 64 bits after widening the
bounds, so a range that ends at the largest value of its type neither overflows nor
runs forever. The range's start and step travel in the capture record, and the chunk
function forms item `i` as `a + i * k`, in the range's own type. For a slice the index
space is `0..len`, the slice is a field of the capture record, and the chunk function
forms each item (`&mut xs[i]`, or the element `xs[i]`) itself. The index a loop writes
(`par for i, x in xs`) is the same `i`. A range of more than `i64::MAX` iterations is
cut to that many: it cannot finish.

For [`Split`](../03-concurrency.md#19-par-for) loops that run inline, the compiler specializes
[`par_for_split`](../../std/sys/rt.ingot) on the iterator and a tuple of
shared borrows. The compiler checks that `S.Item` is `Send` at the loop.
The callback takes the same three arguments even when the loop omits
the index or discards the item.

The inline implementation starts at index zero with `n = it.len()`. It uses
the requested positive grain or one item by default. If `mid = n / 2`
is at least the grain, it splits at `mid`. The left part keeps the
starting index and the right part starts `mid` items later. It runs the
left part first on the same stack. Both lengths decrease, so stack
depth grows logarithmically. At a leaf, `next` yields the items.

A negative length, child lengths other than `mid` and `n - mid`, or
a leaf yielding too few or too many items traps T08. The runtime checks
lengths before descending and checks the index before each callback.
The implementer must preserve item identity and order across a split.
Length checks alone cannot detect substituted or duplicated values.

Every iteration completes before the caller resumes. A callback that
may use the scheduler stays on the calling task.

### Indexed worker batches

For [eligible direct chunk loops](../impl/pipeline.md#worker-eligibility-for-par-for)
and [specialized `for_each` calls](../impl/pipeline.md#worker-eligibility-for-for_each),
the compiler uses the remaining slice and its positive width `w`. If
the slice has `m` elements, the item count is zero for empty input and
`1 + (m - 1) / w` otherwise. Each item index `i` starts at `p = i * w`
and covers `min(w, m - p)` elements. This avoids multiplying the exclusive
end index by the width, which could overflow for a short final slice.
A consumed prefix stays outside the batch. The [partition proof](../../proofs/core/kernel-pool.md#mutable-chunks)
connects these indices to the original elements through splits and yields.

For [`zip`](../03-concurrency.md#193-pairing-iterators), compute the two
counts independently. Submit one batch of `min(left_count, right_count)`
pairs, using the same ordinal `i` in both calculations above. The last
participating item on the longer side can be a full chunk followed by
unvisited elements. Its length still uses that source's own remaining
length. The [pairing proof](../../proofs/core/kernel-pool.md#zipping-remaining-items)
relates each visit to both sources and checks the permitted accesses.

For [`enumerate`](../03-concurrency.md#194-numbering-remaining-items),
keep the child count. Before dispatch, check that each base is between
zero and `i64::MAX - child_count`, even if an enclosing pair takes fewer
items. At ordinal `i`, build `(base + i, child_item(i))` recursively.
All children use the same local ordinal. The [numbering proof](../../proofs/core/kernel-pool.md#numbering-remaining-items)
relates this construction to sequential iteration and covers permissions
across nested pairs and enumerations.

The `for_each` wrapper uses the default grain. It passes the slice or tuple to
the callback and, for a closure, borrows its shared environment.
Both paths use the same ticket ranges and barrier. The
[shared capture proof](../../proofs/core/kernel-pool.md#shared-reads-beside-mutable-chunks)
checks that authorized reads remain compatible with the disjoint writes.

The runtime checks for a current task even on an empty loop. A zero
count returns without starting workers or freezing the configuration.
Otherwise let `g` be the positive grain, or one for an omitted or
nonpositive grain. For `n` items, compute

```text
k = min(512, max(1, n / g))
q = n / k
r = n % k
lo(j) = j*q + min(j, r)
hi(j) = lo(j) + q + (if j < r then 1 else 0)
```

Each ticket `j` in `0..k` gives the callback the global interval
`lo(j)..hi(j)`. The first `r` chunks have one extra item. Each chunk
contains at least `g` items unless the whole input is shorter. The
cap allows eight chunks per worker even with 64 workers when the
input is large enough. The caller lends the capture record through
the barrier. The [Rocq proof](../../proofs/core/kernel-pool.md#indexed-par-for-jobs)
checks the arithmetic through `i64::MAX`, disjoint item indices and
exact coverage at normal return. The [native test](../../conformance/concurrency/par_for_workers.ingot)
checks repeated subrange updates and reuse.

An implicit check that fails in an eligible callback or one of its
helpers enters `pool_trap`. The first reporting thread claims the
diagnostic with an atomic swap, prints it through `trap` and exits
with status 101. Other failing threads wait for process exit. If
several checks fail, which one reports is unspecified. The exit
handler skips joins during an active submission so a helper never
tries to join itself.

### Fallible traversal

An [eligible `try_each` call](../impl/pipeline.md#worker-eligibility-for-try_each)
uses the same tickets and barrier. The last field of the dispatch
record holds a fresh `void ! E`, initialized to success. Its one-byte
tag controls admission. Workers load the immutable iterator inputs
separately so they never copy a result another worker could be writing.

1. Before constructing each item, the worker loads the tag. Zero admits
   that ordinal. A nonzero tag ends the range. Remaining tickets can
   drain without calling user code.
2. A successful callback advances to the next ordinal. A failing one
   attempts to change the tag from zero to one with compare-and-exchange.
   Only the winner stores the payload. All failures end their range.
3. Both the admission load and the claim are sequentially consistent.
   The tag can be set while the payload is still unwritten. Only the
   caller reads the payload, after all workers have joined.

This protocol needs no additional allocation or task cancellation.
The [Rocq proof](../../proofs/core/kernel-pool.md#fallible-traversal)
checks admission, unique publication and the result at the barrier.
The [worker regression](../../crates/driver/tests/test_cmd/try_each_workers.rs)
delays the first ticket until the second has failed and checks that the
same pool can immediately complete a fresh traversal.

### Deterministic reduction batches

At a [worker-eligible call](../impl/pipeline.md#worker-eligibility-for-map_reduce)
the compiler passes the original arguments to `pool_map_reduce`.
The caller retains its `Chunks[T]` and the callback pointers until
the barrier. On macOS and Linux a foreign thread takes the ordinary inline path.
Empty input returns the identity without touching the pool.

For `n > 0` remaining chunks, let `k` be the largest power of two at
most `min(n, 64)`. Split the [specified tree](../03-concurrency.md#191-deterministic-reductions)
at depth `log2(k)`. Job `j` follows the bits of `j` from high to low,
starting at the root. A zero selects the first `floor(n/2)` chunks of
the current subtree and a one selects the remainder. Each job reduces
its entire subtree and publishes a single result in slot `j`. Simply
dividing the input into equal spans could change the grouping. For
11 chunks at depth three the subtree sizes are 1, 1, 1, 2, 1, 2, 1 and 2.

After the barrier the caller combines slots §2i` and §2i+1` into `i`
in increasing order of `i`, halving the live prefix each round. This
overwrites only slots already read. At most 64 partial results are
live at the cut, independent of input length and worker count. A
singleton submits one job and needs no combine. The [native test](../../conformance/concurrency/map_reduce_workers.ingot)
compares uneven reductions with a recursive reference and checks a
partially consumed floating-point input. The [Rocq model](../../proofs/core/kernel-pool.md#deterministic-map_reduce)
checks tree reconstruction and unique coverage at normal return.

### Sorting batches

An [eligible sort](../impl/pipeline.md#worker-eligibility-for-sort)
on the main thread freezes the kernel worker count at 16,384 elements
or more, even if the initial order check or a single partition finishes
the sort. One configured worker takes the direct sequential path.
Otherwise the caller runs the first partition and any subsequent
single-job batch itself. It also finishes the remaining ranges directly
when their combined length is at most 4,096. In the ordered range check
each running sum is bounded by the latest end offset.

For a batch sent to workers, [the caller](../../std/par.ingot)
validates every range before deriving raw pointers to the slice and
descriptor table. Each ticket reborrows just its own nonempty sub-slice
and one descriptor. It reads the shared comparator, partitions once
or finishes the range, and writes the retired band to that descriptor.
The caller keeps the comparator, table and slice alive through the
barrier. It accesses the table and elements again only after all
callbacks finish. The [Rocq model](../../proofs/core/kernel-pool.md#parallel-sorting)
covers disjoint slots, the barrier and reuse of the descriptor array.

### 4.1 Parallel kernel workers

The [kernel pool](../../std/sys/workers.ingot) runs synchronous
batches on the submitting thread and a team of native helpers. These
helpers execute compiler-generated kernel chunks, eligible loops,
specialized `for_each` and `try_each` calls, sort ranges and eligible
`map_reduce` subtrees. They have their own
OS stacks and never run cooperative tasks.

```ingot
pub(pkg) unsafe fn kernel_chunks(
    ctx: *mut u8, chunks: i64, run: fn(*mut u8, i64) -> void,
)
```

The caller owns the captures until this call returns. Each call to
`run(ctx, id)` must finish all access before returning and may only
write storage disjoint from concurrent calls. It cannot park, retain
`ctx` or start another dispatch. The caller submits 1 to 1024 chunks.
A single chunk or one worker runs directly on the caller. If another
task already owns the pool, a concurrent submission runs the same chunks
in index order on its calling task.

On the first batch that needs helpers, the runtime initializes a mutex,
two condition variables and joinable pthreads. It registers an exit
handler once. Partial initialization joins the threads already created,
destroys initialized synchronization objects and reports T12. Normal
exit wakes idle helpers and joins them before releasing pool storage.

Each submission publishes its callback, borrowed context and chunk count
under the mutex, resets the atomic ticket counter and advances a generation.
The caller participates. Each participant claims a chunk with a relaxed
fetch-add until it gets a ticket outside the range. Each helper acknowledges
the generation once under the mutex, even if it found no work. The caller
waits for every helper before clearing the batch pointer. The mutex
publishes the input and completion of output writes. The atomic counter
only assigns distinct tickets. An unexpected synchronization failure
terminates the process with T09.

The [Rocq model](../../proofs/core/kernel-pool.md) proves unique claims,
complete coverage at the barrier and safe reuse across generation wrap.
It assumes the documented synchronization and callback behavior.

## 5. What is `extern`

The [POSIX layer](../../std/sys/posix.ingot) selects platform declarations
with `when`. Windows entries are planned.

| Declaration | Used by |
|---|---|
| `openat`, `fcntl`, `close` | opening files and directories, creating output files, keeping descriptors above 2 and closing them |
| `socket`, `bind`, `listen`, `getsockname`, `accept`, `connect`, `getsockopt`, `setsockopt`, `accept4` (Linux) | [nonblocking IPv4 TCP](net.md), including ephemeral ports |
| `kqueue`, `kevent64` (macOS) or `epoll_*`, `eventfd` (Linux) | [readiness and wakeup of socket tasks](sched.md#tcp-readiness) |
| `fstatat`, `fstat` | checking the kind of a path and the resulting descriptor during traversal |
| `fdopendir`, `readdir`, `closedir` | enumerating directory names and releasing the stream and its descriptor |
| `read(fd: i32, buf: *mut u8, len: i64) -> i64` | standard input and files |
| `pread(fd: i32, buf: *mut u8, len: i64, offset: i64) -> i64` | absolute byte offsets in regular files |
| `write(fd: i32, buf: *u8, len: i64) -> i64` | `trap`, `entry` error line, standard output and error |
| `signal` and either `__error` (macOS) or `__errno_location` (Linux) | retry interrupted reads and writes and ignore `SIGPIPE` at startup |
| `exit(status: i32) -> never` | `start`, `start_tasks` |
| `mmap` / `munmap` / `mprotect` | stacks, `Vm`, `Arena` |
| `VirtualAlloc` / `VirtualFree` / `VirtualProtect` | Windows stacks, `Vm` |
| `pthread_create` / `pthread_join` / `pthread_attr_*` | worker threads, `thread` |
| `pthread_main_np` (macOS) or `gettid` and `getpid` (Linux) | keep reductions and sorts called from other threads inline |
| `CreateThread` / `WaitForSingleObject` | Windows workers, `thread` |
| futex, `os_unfair_lock`, `WaitOnAddress` | `park`/`wake` |
| `clock_gettime` / `mach_absolute_time` / `QueryPerformanceCounter` | deadlines, `Clock` |
| `sigaction` / `AddVectoredExceptionHandler` | guard-page handler, an `export fn` that runs outside any task |
| `pthread_getspecific` / `pthread_setspecific` / `TlsGetValue` / `TlsSetValue` | the current worker and task |

`trap` itself, `stack_probe`, the scope functions, `task_spawn`, `task_join`, `task_wait`,
`park`, `wake`, `select` and both `par_for` entries are Ingot. The compiler never emits
an `extern` call directly; it calls the Ingot entry, and only that entry's body is
allowed to be the unsafe OS layer.

## Decisions for the human

All five are decided. The recommendation was accepted in each case.

- **D1. Entry split.** **Decided: accepted.** Two entries, `rt.start` (no scheduler)
  and `rt.start_tasks` (scheduler, `main` as the root task); the compiler selects one
  by reachability.
- **D2. Spawn record.** **Decided: accepted, changed by review 2.** The runtime owns a
  copy of the argument record, with `result` at a compiler-computed aligned offset
  inside it. It is recycled at `join`, or at finish for a statement-form spawn, not at
  the scope's wait.
- **D3. Trap ABI.** **Decided: changed by review 2.** `trap(site, a, b, c)`: the code,
  position and fixed text live in the static `TrapSite`; four arguments per cold block.
- **D4. `select` descriptor.** **Decided: replaced by review 2.** Each arm is a prepared
  `Wait` operation with a generated poll function; `WaitCx` and `WaitQueue` replace
  `WaitOp`.
- **D5. `park` deadline.** **Decided: changed by review 2.** Monotonic nanoseconds;
  `no_deadline` (the largest `i64`) means none, since the test clock starts at zero.
- **D6. No temporary C runtime.** **Decided (review 2).** The entry, `trap`, `write` and
  `exit` are written in Ingot from the first back-end step.

## Language questions

All three are settled by the spec of review 2 (`720763f`):

- **L1. `waitable fn` lowering.** 03-concurrency §21 and pipeline §5: a waitable body
  prepares a `std.task.Wait` operation; `select` prepares every arm and polls.
- **L2. Foreign-thread task state.** 03-concurrency §23: the body of an `export fn` runs
  outside any task; entering a `scope`, `spawn`, `par for`, `select` or parking there is
  T17; `task.run(f)` is the way in. A `Task` or `&Scope` is not an FFI type.
- **L3. Main wrapper ABI.** Pipeline §8: the compiler generates `entry: fn(&Env) -> i32`
  and the process entry symbol, which calls `start` or `start_tasks`.
