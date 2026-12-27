# The native scheduler

The [runtime](../../std/sys/rt.ingot) runs cooperative tasks on one
dispatcher by default. On macOS and Linux, set `INGOT_SCHED_WORKERS` to
a decimal count from 1 through 16, **including the root dispatcher**.
For example, `INGOT_SCHED_WORKERS=4 ./server` requests three additional
threads. A missing or invalid count selects one. Seeded tests always use
one dispatcher. The [CPU helpers](#spawn-workers), [file pool](#file-and-stream-io)
and [kernel workers](#kernel-worker-count) have separate settings.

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
  [Darwin arm64](../../std/sys/switch.s) and
  [Linux x86-64](../../std/sys/switch_linux.s) switches save callee-saved
  registers, stack pointer and floating-point control state.
* A parked task records the object address and wait reason. Its suspended
  call keeps the registration alive. The queues reuse links in task
  records. The scope's list has separate links.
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

## Multiple dispatchers

Call `std.task.set_dispatchers(n)` before the first spawn to override
`INGOT_SCHED_WORKERS`. The last accepted request wins. The function
returns `false` for counts outside 1 through 16, during seeded replay
and after the first spawn has frozen the count. Rejected requests leave
the previous setting intact.

The first spawn starts additional dispatchers. If thread creation fails,
the scheduler uses the dispatchers it started. The first dispatcher to
claim a task owns its stack through completion. It alternates between
unstarted work and its own queue of resumed tasks when both are available.
A yield offers the worker to a runnable peer. The root stays on the
process stack.

Each dispatcher has a double-ended queue of unstarted cooperative tasks.
It pushes a child at the newest end and normally takes its newest child
next. A dispatcher with no local work can steal the oldest child from a
peer. Every 32nd turn selecting unstarted work, a dispatcher checks for
oldest work across all queues, including its own. The search resumes
after the last queue served. The [deque proof](../../proofs/core/scheduler.md#fresh-task-deques)
checks unique claims, the total count used in deadlock detection and
record reuse. One-dispatcher runs keep the original FIFO.

A scheduler mutex protects queue changes, scope lists and completion.
The worker holds it through the switch between a child and its dispatcher.
It releases the mutex before running user code or blocking on external
events. A wake removes the complete wait registration and queues the task
on its owner. Other workers can wake it but cannot resume its stack.
The owner publishes that it is going to sleep under the same lock as
the empty-queue check. Active owners need no OS wakeup.
The dispatcher publishes completion and decrements the scope's active
count after the child switches out. On exit the root joins the dispatchers
before shutting down the helper pools.

Join, scope and I/O waits check their predicates and register under the
same mutex. A contended mutex checks the lock state again before parking.
Channel sends and `select` need a different protocol because a round can
call user code. They record a generation before trying the operation.
Channel notifications, task completions and cancellation advance it even
when nobody is asleep. After a miss the caller locks the scheduler and
either retries if the generation changed or registers the wait. Unrelated
notifications may cause another poll. Counter exhaustion traps T12.

T13 requires every dispatcher to be out of user code, all runnable queues
to be empty and no pending external wake source. The [pinned task
model](../../proofs/core/scheduler.md#pinned-tasks) covers ownership,
registration and retirement under these synchronization assumptions.

### Measuring task size

After building the release compiler, run
`python3 scripts/bench_scheduler.py --rounds 5 --workers 1 2 4 8`.
The [recursive fixture](../../crates/driver/tests/data/scheduler_tree.ingot)
checks each result against a serial loop. It warms the dispatchers before
timing small tasks, larger tasks and a tree with most of its work in the
first quarter. Each speedup compares median elapsed time with a single
dispatcher on the same binary. Very short tasks can spend more time
contending for the scheduler lock than computing. Batch them before
increasing the worker count.

## Task stacks

The root package's [`task_stack` setting](../05-tooling.md#33-packages-and-builds)
controls the reservation for every cooperative child, including those in
dependencies. A cached stack stays with the dispatcher that allocated it.
The default is 1 MiB of usable space plus one guard page
(16 KiB on M4, 4 KiB on Linux).
The root itself runs on the process stack. CPU helpers run on native
thread stacks with a separate [eligibility budget](../impl/pipeline.md#worker-eligibility-for-spawn).

LLVM probes large frames at each page. A [frame larger than the
reservation](../../conformance/concurrency/stack_exhausted.ingot)
must therefore hit the guard. Each dispatcher has an alternate signal
stack. The process-wide handler checks the fault address and interrupted
stack pointer against the active guards, writes T11 and exits with status 101.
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

With one dispatcher, ordinary programs take the first runnable task. In `ingot test`, a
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

On first use the scheduler opens a kqueue on macOS or an epoll instance
on Linux. Linux rearms a delivered [one-shot event](https://man7.org/linux/man-pages/man2/epoll_ctl.2.html)
with `EPOLL_CTL_MOD` and removes canceled registrations. A task unable to
make progress lends a ticket for one descriptor and direction to the
waiting queue. Each one-shot registration carries a fresh numeric token.
The kernel gets no pointer to a task or stack frame. The dispatcher
matches notifications against live tickets and ignores retired tokens,
including after a descriptor or task record has been reused.

The scheduler checks for readiness even while other tasks are runnable.
One idle dispatcher at a time can block in the kernel. Others wait on
a condition variable. A notification interrupts the poll and a bounded
timeout provides a fallback when several dispatchers or helpers are active.
If the queue breaks during a poll, the scheduler defers closing it until
the poller returns and drops the result. An outstanding registration is a potential wake
source for deadlock detection. Cancellation removes the registration
before resuming the task. A wake retries the operation in task context.
The [Rocq model](../../proofs/core/scheduler.md#one-shot-io-registrations)
checks registration ownership and stale notifications after reuse.

## File and stream I/O

[`Reader.read`](plan.md#standard-input) and [`Writer.write_all`](plan.md#standard-output-and-formatting)
use the [file pool](../../std/sys/jobs.ingot) when another task is ready,
parked or running on a dispatcher or CPU helper. This covers standard streams, sequential
files, buffered refills and drains, and `@format` output. With no current
task or no peers, the caller performs the transfer directly.
[`ReadAtFile.read_at`](fs.md#positional-reads) always uses the pool for
nonempty reads. `read_at_sync`, opening and closing descriptors, metadata
queries, truncation and directory traversal can block the dispatcher.

The first pooled transfer starts the helpers. Set `INGOT_IO_WORKERS` to
a decimal integer from 1 through 16. The default is 4. An invalid setting
or failure to start the pool returns `.failed` for pooled operations.
All helpers can be blocked at once. Avoid depending on another queued
transfer to unblock one of them. CPU workers have a separate pool.

At most 16 transfers share the pending queue, running helpers and
completion queue. A task waiting for capacity holds no permit and can
cancel immediately. After submission, the task keeps its stack ticket,
descriptor and buffer live until the dispatcher collects completion.
Reads require exclusive access to their destination. Writes may share
immutable source bytes. A helper takes a ticket under a mutex, makes the
system call outside the mutex and publishes the result under the mutex.
Only the dispatcher touches task queues.

Cancellation cannot interrupt a submitted call. The resumed task checks
cancellation before accepting the count. A canceled read can modify the
buffer and advance the file position. A canceled write can leave visible
output. A positive short read returns immediately. A short write submits
only the remaining suffix, and zero progress fails. The runtime retries
interrupted calls that transferred no bytes.

A notification only prompts the dispatcher to check the completion
queue. The queue retains a result even if the worker finished before
the caller parked. Only the dispatcher collects completions, releases
capacity and makes the corresponding tasks runnable. A delayed or
duplicate hint cannot identify a task or reawaken it. Shutdown joins
the helpers before releasing their storage.

The first completion in an empty queue triggers an `EVFILT_USER` event
on macOS or increments a nonblocking [eventfd](https://man7.org/linux/man-pages/man2/eventfd.2.html)
on Linux. These hints use token zero. Socket events use nonzero tokens.
While transfers are outstanding, the dispatcher checks the queue before
sleeping and limits each sleep to 50 ms, or less for an earlier
timer. This also covers lost hints. After a failed trigger or a broken
queue, the next submission retries registration.
The [Rocq model](../../proofs/core/scheduler.md#file-reads-and-writes)
checks the permit bound, ticket and loan lifetimes, the single wake for
each completed call and how writes advance over a prefix. Progress
depends on eventual completion of the call and scheduling of the caller.

## Spawn workers

The dispatcher can post [eligible direct calls](../impl/pipeline.md#worker-eligibility-for-spawn)
to a separate CPU pool. The default count of 1 keeps cooperative
execution. Set `INGOT_TASK_WORKERS` to 2 through 16 for that many helper
threads **in addition to** the dispatchers. Missing or invalid settings
select 1. A successful [`std.task.set_workers`](task.md#3-functions-in-the-module)
overrides the environment. Seeded test scheduling and programs reserving
less than 256 KiB per child stay cooperative. Otherwise the first eligible
spawn freezes the setting.

The dispatcher links one record into the scope and increments the
active count once. There are 16 CPU credits, separate from the
[I/O permits](#file-and-stream-io). If the service cannot start,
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

The [kernel pool](rt.md#41-parallel-kernel-workers) counts the
submitting thread as one worker. The default is the online logical CPU
count capped at 64, or one if unavailable. Set `INGOT_KERNEL_WORKERS`
to a decimal integer from 1 to 64. An invalid setting traps T09 at the
first nonempty pool submission from `exec.par`, `par for`, `for_each` or `map_reduce`.

`std.par.set_kernel_workers(n)` returns true for an accepted override.
Values outside 1 through 64 are rejected without changing the setting.
The last accepted override takes precedence over the environment. The
first nonempty submission freezes this count, even
with only one chunk. Subsequent setter calls return false. This setting leaves task
scheduling and its test seed unchanged.

## Runtime invariants

- The scheduler owns task and scope records. Retirement releases
  statement-form tasks. A handle retains its result until joining or
  scope cleanup. Posting a task transfers execution to one worker.
- A parked operation keeps the storage behind its wait registration alive.
  Recheck readiness after wakeup. Cancellation and normal completion can
  race to satisfy the same wait.
- Task records and cooperative stacks use reserved storage. Exhaustion
  traps T12. Only the dispatcher can reuse a finished stack.
- Read the current task from thread-local storage after switching stacks.
  A CPU helper binds a separate cancellation flag during a nonparking call.
  Operations requiring a task context in an `export fn` can trap T17.

The [concurrency cases](../../conformance/concurrency/), [seeded replay
tests](../../crates/driver/tests/test_cmd.rs) and [worker tests](../../crates/driver/tests/test_cmd/task_workers.rs)
check these paths. The [Rocq model](../../proofs/core/scheduler.md) describes
the assumptions behind the queue and retirement proofs. Cache sizes, the
seed generator and the scheduling policy are implementation choices.
