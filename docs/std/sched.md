# The scheduler: how it is built

The M4 [runtime](../../std/sys/rt.ingot) supports cooperative parking
on one dispatcher and optional [CPU helpers](#spawn-workers) for
nonparking tasks. [The language rules](../03-concurrency.md)
describe the full design. [The runtime boundary](rt.md) describes the
entries the compiler calls.

## Single-worker parking

Cooperative `spawn` puts a record on the ready queue. A task runs until it returns,
parks, [yields or reaches a test scheduling point](#scheduling-and-replay).
When the root parks, it dispatches ready tasks from the process
stack until the root's condition changes. Children switch back to this
dispatcher on suspension and completion. Only the dispatcher recycles
a finished stack. Eligible range and slice loops and [chunk
reductions](rt.md#deterministic-reduction-batches) use [synchronous
workers](rt.md#indexed-worker-batches). Other `par for` loops and
`map_reduce` run inline.

* Each child gets a [stack](#task-stacks) with a guard page on first dispatch. The
  worker keeps up to 32 idle stacks and releases the excess. The
  [Darwin arm64 switch](../../std/sys/switch.s) saves the callee-saved
  registers, stack pointer and floating-point environment.
* A parked task records the object address and wait reason. Its suspended
  call keeps the object alive. Neither preemption nor a switch can occur
  between testing a condition and joining the wait queue. The queues
  reuse links in task records. The scope's list has separate links.
* A wake scans the wait queue and moves matching children to the ready
  queue in arrival order. Ordinary programs put a woken root first.
  Each waiter rechecks its condition. A channel slot
  can be claimed by another task before the waiter runs.
* Scope cancellation wakes channel and `select` waiters in that scope and its descendants.
  Joins, mutexes and scope waits ignore cancellation. A scope waits for
  its active count to reach zero before reclaiming unjoined results, since
  a sibling may hold the handle.
* If no task can run and no real deadline, socket readiness or
  outstanding file or CPU job can wake one, T13 reports the waiting tasks
  and their reasons.
  Standard streams still use synchronous
  I/O, which can block the entire worker.

## Task stacks

The root package's [`task_stack` setting](../05-tooling.md#33-packages-and-builds)
controls the reservation for every cooperative child, including those in
dependencies. A cached stack stays with the scheduler that allocated it.
The default is 1 MiB of usable space plus one 16 KiB guard page on M4.
The root itself runs on the process stack. CPU helpers run on native
thread stacks with a separate [eligibility budget](../impl/pipeline.md#worker-eligibility-for-spawn).

LLVM probes large frames at each page. A [frame larger than the
reservation](../../conformance/concurrency/stack_exhausted.ingot)
must therefore hit the guard. The macOS runtime handles that fault
on an alternate signal stack, writes T11 and exits with status 101.
Failure to obtain task memory is T12. The [driver tests](../../crates/driver/tests/test_cmd.rs)
exercise both traps and recursion on a reused stack. Optimized and fast
builds can require different amounts of stack space for the same call.

## Scheduling and replay

[`std.task.yield()`](../../std/task.ingot) checks for expired timers.
If no other task can run, the caller continues immediately. Otherwise
the caller goes to the tail and the dispatcher picks a peer. The
[handoff test](../../conformance/concurrency/task_yield.ingot) exercises
both directions across the root and a child. Yield never clears or
reports cancellation.

Ordinary programs take the first runnable task. In `ingot test`, a
spawn also queues its parent after the child and gives the dispatcher
a choice. A woken root joins the tail like a child. Dispatch draws an
index among the first 16 eligible records, or all eligible records if
fewer. Removing one preserves the order of the others. This bounds the
walk through the intrusive list. A yield excludes the caller from that
immediate choice.

Each test starts from its reported seed. The dispatcher uses SplitMix64
initialized with `seed ^ 0xd1b54a32d192ed03`. It uses the same rejection
sampling as [arm selection](#native-selection), with a separate stream.
A single candidate uses no random draw. With deterministic inputs and
the same scheduling points, `ingot test --seed N` reproduces those
choices in both native modes. External events can change which tasks
are runnable. The seed provides no fairness guarantee.

The [Rocq model](../../proofs/core/scheduler.md) proves that these
transitions preserve unique task record membership. It covers arbitrary
valid choices and assumes that the pointer operations implement the
modeled queue changes.

## Native selection

A `waitable fn` returns its prepared operation to the caller. A direct
wait is a one-arm `select`. The caller prepares all arms in source
order and keeps their operations and result slots on its own stack.
Each descriptor holds pointers to that storage, a concrete
`poll_arm[W]` function and the original arm number. The function calls
`Wait.poll` and writes the result only on `.some`. This permits a
[linear result in one arm and a borrow in another](../../conformance/concurrency/select_ready.ingot).
The backend emits a preparation entry for direct and selected calls.
Taking a method value or spawning it uses a wrapper with the declared
signature, which prepares and waits before returning.
Direct waits and `select` currently require a concrete operation type.
An erased interface call or a body with no returning path cannot supply
that type to the bootstrap lowerer.

`run_select` draws descriptors without replacement, swapping each with
the end of the unpolled prefix. It stops on the first ready result. If
none is ready, `else` runs immediately when present. A blocking wait
with no registered source parks and reaches T13 when no task can run.

Each test process initializes a SplitMix64 stream from the full `u64`
test seed. A normal executable draws its initial seed from the OS at the
first choice. Rejection sampling avoids modulo bias. A single remaining
arm needs no random draw. The test seed reproduces poll order for the
same sequence of readiness events.

## Timers

[`Clock.after` and `Clock.after_ms`](time.md#3-clock) compute the
deadline once during preparation. Each round records the earliest
pending deadline. Waking schedules a fresh poll of the same operations.
The dispatcher checks for expired deadlines while running other tasks.
If no task is ready, it can sleep until the earliest real deadline,
including when a parent is [waiting to join a sleeping child](../../conformance/concurrency/timer.ingot).

Tests start with a manual clock at zero. Only `@test_env().clock.step`
advances it. A test waiting solely for manual time with no task left
to step it reaches T13. The [driver tests](../../crates/driver/tests/test_cmd.rs)
exercise both that case and repeated selection with a separate stepping task.

## Selecting on channels

A [`Chan.recv`](sync.md#6-chant-a) poll checks cancellation before
trying the FIFO. A miss records the channel key in the arm descriptor.
The dispatcher sees the keys and minimum deadline only if every poll
misses and there is no `else`. The parked task has one entry on the
wait queue even if [two arms name the same channel](../../conformance/concurrency/select_channel.ingot).

Sending, closing, cancellation or timer expiry can wake the task. The
dispatcher removes the whole entry before retrying. A wake reserves
no value. If a competing task emptied the queue, the next round can
park again with a fresh set of registrations. A closed queue delivers
its buffered items before reporting `.closed`.

The [Rocq model](../../proofs/core/channel.md) covers receive and timer
rounds, ownership conservation and registration cleanup. It assumes one
worker and nonblocking polls. It does not verify generated code or the
stack switch.

## Selecting on task completion

`Task.wait()` borrows a linear handle. A poll observes the finished bit
on the retained task record. A miss records its address as a completion
key, separate from the channel key. A child finishing with a live handle
wakes direct joiners and wait sets interested in that record. One
[wait set](../../conformance/concurrency/task_wait.ingot) can mention
the same handle more than once. Any wake removes the entire entry
before the caller polls again, including the losing registrations.

A wait reads no result, keeps the handle live and can be repeated.
Cancellation can prompt another poll. Completion still requires the
child to return. The caller joins even after canceling the child's
scope. Only the join moves the result out and releases the retained
record. Reuse is safe because all waiting operations borrow the handle
and the worker delivers completion notifications synchronously.
The [Rocq proof](../../proofs/core/scheduler.md#waiting-for-task-completion)
checks registration cleanup and result transfer under these assumptions.

## TCP readiness

A program reaching `std.sys.rt.park_io` uses `start_tasks` even when
the only task is the root. The [cost report](../../conformance/cost/park_tcp.ingot)
marks a potential park at `connect`, `accept`, `read` and `write` and propagates it
through callers. The `try_` variants run synchronously without registering.

On macOS the scheduler opens a kqueue on first use. A task unable to
make progress lends a ticket for one descriptor and direction to the
waiting queue. Each one-shot registration carries a fresh numeric token.
The kernel gets no pointer to a task or stack frame. The dispatcher
matches notifications against live tickets and ignores retired tokens,
including after a descriptor or task record has been reused.

The dispatcher checks for readiness even while other tasks are runnable.
When none can run it can sleep in the kernel until a socket event or
the earliest real timer. An outstanding registration is a potential wake
source for deadlock detection. Cancellation removes the registration
before resuming the task. A wake retries the operation in task context.
The [Rocq model](../../proofs/core/scheduler.md#one-shot-io-registrations)
checks registration ownership and stale notifications after reuse.

## Positional file reads

[`ReadAtFile.read_at`](fs.md#positional-reads) parks only the caller.
The scheduler starts a separate [file pool](../../std/sys/jobs.ingot)
on first use. Set `INGOT_IO_WORKERS` to a decimal integer from 1 through
16. The default is 4. An invalid setting or failure to create the pool
returns `.failed`. Computation workers have a separate configuration.

At most 16 reads can be outstanding across the pending queue, running
helpers and completion queue. A task waiting for capacity owns no
slot and can stop immediately on cancellation. After submission, its
stack ticket, borrowed file and exclusive destination stay live through
collection. A helper takes a pending ticket under a mutex, runs the
read outside the mutex and publishes completion under the mutex.
Helpers never manipulate task queues.

A notification only prompts the dispatcher to check the completion
queue. The queue retains a result even if the worker finished before
the caller parked. Only the dispatcher collects completions, releases
capacity and makes the corresponding tasks runnable. A delayed or
duplicate hint cannot identify a task or reawaken it. Shutdown joins
the helpers before releasing their storage.

On macOS the first completion in an empty queue triggers an
`EVFILT_USER` event with token zero. Socket events use nonzero tokens.
While reads are outstanding, the dispatcher checks the queue before
sleeping and limits each sleep to 50 ms, or less for an earlier
timer. This also covers lost hints. After a failed trigger or a broken
queue, the next submission retries registration.
The [Rocq model](../../proofs/core/scheduler.md#positional-file-reads)
checks the permit bound, ticket and loan lifetimes and the single
wake for each completed call. Progress depends on eventual completion
of the OS read and scheduling of the caller.

## Spawn workers

The dispatcher can post [eligible direct calls](../impl/pipeline.md#worker-eligibility-for-spawn)
to a separate CPU pool. The default count of 1 keeps cooperative
execution. Set `INGOT_TASK_WORKERS` to 2 through 16 for that many helper
threads **in addition to** the dispatcher. Missing or invalid settings
select 1. A successful [`std.task.set_workers`](task.md#3-functions-in-the-module)
overrides the environment. Seeded test scheduling and programs reserving
less than 256 KiB per child stay cooperative. Otherwise the first eligible
spawn freezes the setting.

The dispatcher links one record into the scope and increments the
active count once. There are 16 CPU credits, separate from the
[read credits](#positional-file-reads). If the service cannot start,
or all credits are in use, the dispatcher queues this task locally.
It makes that choice before posting. No posted task runs a second time
on the dispatcher. No task switches stacks or migrates to another CPU
helper while running.

A post copies the thunk, its argument pointer, a pointer to an atomic
flag and an opaque completion key into the [bounded service](../../std/sys/jobs.ingot).
A helper takes a job under the mutex, binds its flag in thread-local
storage, runs the thunk outside the lock and clears the binding before
publishing under the lock. Only the dispatcher follows task and scope
links. Positional reads carry a null flag. Failure to allocate the
CPU pool's thread-local key keeps execution local. Failure to bind or
clear the pointer after posting traps.

The dispatcher initializes the flag from the task's scope chain before
posting, even on a recycled block. On `cancel` it scans at most 16
outstanding CPU jobs, including those still queued, and signals jobs
whose scopes are canceled. A concurrent `task.canceled()` can see the
old value until the store to that flag. The flag stays set for the rest
of the invocation. A canceled job still runs and publishes its answer.
The [Rocq model](../../proofs/core/scheduler.md#worker-cancellation)
checks the lifetime of the flag and isolation between scopes.

The argument and result areas stay live until collection, even if
the parent cancels. A computation already submitted can therefore
delay scope exit. The two services use the same wake hint. Both have
durable queues, so one hint can cover several completions.

Only the dispatcher observes completed jobs, returns credits, updates
the active count and wakes waiters. A statement-form task releases
its record at retirement. A handle keeps its result until join or
scope cleanup. The [Rocq model](../../proofs/core/scheduler.md#spawn-workers)
checks these ownership transitions. The [native tests](../../crates/driver/tests/test_cmd/task_workers.rs)
hold two helpers at a barrier, fill all 16 slots, run a seventeenth
task locally and cancel the scope before releasing either helper.

## Kernel worker count

The [M4 kernel pool](rt.md#41-parallel-kernel-workers) counts the
submitting thread as one worker. The default is the online logical CPU
count capped at 64, or one if unavailable. Set `INGOT_KERNEL_WORKERS`
to a decimal integer from 1 to 64. An invalid setting traps T09 at the
first nonempty pool submission from `exec.par`, `par for` or `map_reduce`.

`std.par.set_kernel_workers(n)` returns true for an accepted override.
Values outside 1 through 64 are rejected without changing the setting.
The last accepted override takes precedence over the environment. The
first nonempty submission freezes this count, even
with only one chunk. Subsequent setter calls return false. This setting leaves task
scheduling and its test seed unchanged.

## Three stages

Each stage runs real programs, so each is a step that ends with tests passing (COMPILER.md
steps R2, R3 and R4).

1. **Inline** (R2). One thread and no stack switch. `spawn` pushes a task record; `join`
   and the scope wait run pending records on the current stack; `par for` runs its
   chunks in order. An operation that would have to park runs other pending records
   instead, and traps T13 when there are none. The [concurrency tests](../../conformance/concurrency/)
   exercise scope exit, joining, cancellation, `par for`, atomics, mutexes
   and nonblocking channel transfers.
   A task record and
   its argument and result record come from a region the runtime reserves from the
   operating system (`Vm`), never from the general heap, and go back to a free list at
   `join` or, for a statement-form spawn, when the task finishes; a scope's pending
   records are a list in its `ScopeState`. The current task is found through the OS
   thread-local slot from the start, so stages 2 and 3 change no caller.
2. **Parking** (R3). The single-worker implementation above covers stacks,
   the switch, blocking channels, wait queues, `select`, timers,
   selectable receives, TCP readiness, positional file reads, the test
   clock, T11 and T13.
   The [replay tests](../../crates/driver/tests/test_cmd.rs) check
   seeded task scheduling and `select` choices in both native modes.
3. **Workers** (R4). A deque per worker with stealing; an unstolen spawn is run by its
   parent at `join` (§23); the two groups on macOS (performance and efficiency cores,
   by quality-of-service class); per-worker caches for task records, stacks and the
   heap. [`exec.par`](../impl/kernels.md#parallel-dispatch), eligible
   `par for` loops and eligible reductions share a synchronous pool.
   [Eligible spawns](#spawn-workers) use a separate asynchronous pool.
   Parallel execution of parking tasks and stealing remain open.

## Rules that hold in every stage

* A spawn that its parent runs inline shares the parent's stack. If it parks, the whole
  stack parks, which is correct because the parent is waiting for it.
* A task record is recycled at `join`, or when a statement-form task finishes, never
  held until the scope's end (03-concurrency §23).
* `spawn` and parking never call the general heap; running out of record or stack
  memory traps T12.
* The dispatcher reads the current task from its OS thread-local slot
  after each switch. An optional second slot holds the cancellation
  flag during a CPU helper's nonparking call.
* The body of an `export fn` runs outside any task (T17 for anything that needs one);
  `task.run(f)` enters the runtime from there.

## Not normative

The generator behind `--seed`, the size of the caches, the default `par for` grain
beyond "at least eight chunks per worker", and the stealing policy.
