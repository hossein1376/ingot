# Task record ownership

## Single-worker dispatch

[Scheduler.v](Scheduler.v) models the [dispatcher](../../std/sys/rt.ingot)
at queue operation boundaries. A record ID denotes a storage location.
The worker starts with the root running. Each record occupies one of
five positions, either running, runnable, waiting, finished or free.
The dispatcher itself occupies no position. Selecting the root returns
on the process stack. Selecting a child resumes its stack.

`pick_exact` unlinks any in-range runnable record, preserving the order
of the others. This covers both taking the head and choosing from the
first sixteen. A seeded spawn can append the child and then the parent
before an ordinary dispatch. An explicit `yield` first processes due
timers. With no peer it does nothing. Otherwise `yield_peer` proves
that choosing among the previous peers after appending the current
task leaves that task at the tail and runs a different task. This
step assumes no queue change before that immediate pick.

Parking moves the running record to the waiting list. A notification
uses the [selection proof's partition](channel.md#selecting-receives-and-timers)
to move each matching record once, including all its registrations.
The model permits appending the whole group or giving one woken record
priority, as for the unseeded root.

`accounting` proves that every step preserves all record IDs except
for adding a fresh block on spawn. `unique` and `exclusive` exclude
duplicate queue membership and keep running and retired records off
both queues throughout every finite execution. Completion retains the
record until release. `reuse_once` proves that a recycled block had
no outstanding runnable or waiting entry and occurs exactly once
after reuse.

Membership means reachability from the queue heads. The model assumes
that pointer operations implement these list changes, fresh blocks are
disjoint and release follows the scope and handle rules. It omits raw
links in unqueued records, stack switching, code generation, scheduling
probabilities, progress and multiple workers.

## Pinned tasks

[Pinned.v](Pinned.v) models concurrent dispatchers at scheduler mutex
boundaries. The mutex covers a child's switch back to its dispatcher
on the same OS thread. Thus no peer sees a runnable, waiting or finished
task before its stack is safe. User code and polls run outside the lock.
The seeded single-worker policy above is unchanged.

`project` erases switches and wakeups to recover a
[spawn history](#spawn-workers). Unstarted cooperative tasks are
`Queued Local`. First dispatch chooses an owner and adds a running
entry. Each pinned task stays `Executing Local` until it returns to
its dispatcher. `accounting` proves exact membership across running,
ready and waiting entries, with at most one running task per worker.
`address_unique` rules out duplicate physical records across those
entries and fresh tasks. `owner_fixed` preserves the first owner
through parking, wakeups and yield. `quiescent` checks the task side of
T13. With no running workers, fresh tasks or ready entries, all remaining
cooperative tasks are waiting. The runtime separately checks timers,
I/O and other external wake sources.

`protected` keeps every pinned task's scope active and excludes reuse
of its record. `retirement` requires a durable result and no pinned
entry, decrements the scope count once and retains the result for
an attached handle. `terminal` identifies the exact history through
detach, join or scope cleanup. The projected `SpawnPool.drained`
and `SpawnPool.released` lemmas cover cleanup at zero active tasks
and exclude further activity on a released invocation.

The registration check considers one missed send or polling round.
The caller snapshots a nonwrapping generation before the attempt.
Every channel, completion or cancellation notification advances it
under the mutex, even with no waiters. `invalidate` rejects a stale
snapshot. `no_miss` checks both sides of the locked validation and
registration. A prior change causes a retry. A later matching event
makes the pinned waiter ready. `registered` and `wake_once` cover
repeated notifications before the next dispatch. Mutex contention
uses a separate locked recheck. `file_pinned` requires collection
of the matching [file ticket](#file-reads-and-writes) before wakeup.

`lease` and `deferred` cover one OS event queue lifetime. A blocking
poller releases the scheduler mutex while retaining exclusive polling
rights. Queue failure disables new registrations. Close must wait for
the poller to return and discard its result.

The model assumes correct mutex and stack-switch primitives, faithful
queues, stable keys, valid scopes and linear handle use. The root can
be represented by a permanently retained invocation on worker zero.
Notification predicates, generation updates, locked condition checks,
and detachment of queue users must be implemented as specified.
The proof abstracts from queue ordering, assembly, raw memory accesses,
OS delivery, progress, deadlock detection and shutdown timing.

## Fresh task deques

[FreshDeque.v](FreshDeque.v) refines the unordered fresh queue in
[Pinned.v](Pinned.v) for multiple dispatchers. Each deque lists tasks
oldest first. A cooperative spawn appends to the spawning dispatcher's
deque. The owner normally takes its newest task. A thief takes the
oldest entry. The model also permits an owner to take its oldest
entry, covering the round-robin search every 32nd fresh turn. A take
and its first dispatch share one critical section. CPU submissions
and pinned resumptions leave the deques alone.

`refinement` and `inventory` prove exact membership in `Queued Local`,
with one physical record across all deques and pinned positions.
The total count equals the sum of the deque lengths. `idle` uses
this equality for the [T13 check](#pinned-tasks). `single_dispatch`
rules out a second claim even when the owner and a thief contend for
the last item. `reuse` requires a previous occupant of the same address
to have retired and released its record.

The proof assumes serialized deque operations, valid links and
representable counters. It abstracts from victim choice, fairness and
the frequency of taking the oldest entry. The single-worker FIFO
and seeded policy use the [original model](#single-worker-dispatch).

## Waiting for task completion

[TaskWait.v](TaskWait.v) models [Task.wait](../../std/task.ingot)
on one worker. A completion poll tests membership in the finished list.
It returns unit when ready. Cancellation may wake a selection to poll
again but cannot make a task appear finished.

The model reuses the [selection proof](channel.md#selecting-receives-and-timers)
for the completion field of each arm. Other arms supply their readiness
for this round and have no completion key. The channel field is separate.
`pending_round` and `publication` show that a missed round with no
`else` registers exactly its completion targets for any polling order.
`no_registration` covers a winner or `else`, including a completion arm
losing after an earlier miss.

`safe` and `live_wait` keep both the parked observer and every watched
record live. Completion wakes all matching observers. `wake_once` proves
a single enqueue per observer and removal of its whole set, including
duplicate arms. This also covers a wake by a competing arm. `completed`
leaves no registration for the finished task. `reuse_clear` proves the
same address starts its next lifetime unfinished with no old registration.

For one linear handle, `history` tracks outstanding operations, writes
to the result slot and moves out of it. `publish_result` allows completion
during a borrow. `borrowed_poll` leaves the slot untouched.
`select_return` ends only the dropped arm's loan and leaves no wake
for the observer. `conservation` and `join_release` give
exactly one transfer of the written value on join, with no remaining
loans, before the scheduler can reuse the block.

This assumes one genuine handle per observed task, a live scope, a
shared borrow through the last poll or drop of each operation and an
exclusive consuming join. The result history describes one handle
lifetime. The compiler and runtime must keep that history paired with
the same record, publish the result before notification and permit no
switch between polling and parking or during completion cleanup.
The proof omits forgotten handles, stack and result layout, unrelated
arm effects, code generation and progress. It does not require a task
to finish or its caller to join.

## One-shot I/O registrations

[Kqueue.v](Kqueue.v) extends the single-worker scheduler with a view
of live I/O tickets. Each ticket belongs to one parked task and
identifies one descriptor, filter and generation. The descriptor and
filter must be free at registration. The kernel sees the generation
as event data. The dispatcher matches that number against live tickets
without following a pointer from the event.

`safe` preserves distinct descriptor/filter pairs and nonzero, unique
64-bit generations across finite executions. Each attempt consumes the
next generation. `rejected` spends it even when registration fails.
Exhaustion permits no further attempt. `waiting_only` places every
ticket owner on the waiting list exactly once and excludes it from
the running, ready, finished and free records.

`wake_once` covers one-shot delivery, cancellation and failure.
The matching ticket retires and the task becomes runnable exactly
once. `no_rewake` shows that any later event with the retired token
leaves the entire state unchanged, even after reuse of both the record
and descriptor. A wake does not perform the syscall. `running_clear`
excludes a live ticket when the task runs, and `retry` requires a newer
generation for any later wait on that task or descriptor/filter.
After a permanent queue failure, `closed` proves that scanning the old
waiting list leaves no live ticket.

The model assumes a valid descriptor with exclusive use of its filter,
a live stack ticket, correct token transport and an accurate `io_waiting`
count. A successful add installs a one-shot interest. Cancellation
deletes the interest or observes it already gone. On a failed delete,
the dispatcher finishes its cancellation scan, closes the queue and
wakes the remaining I/O waiters for failure. No task runs between
unlink and enqueue or during this cleanup. Ordinary notifications
leave I/O waiters parked. These are assumptions about the runtime
and OS. The proof does not check the FFI layout, syscall results,
cancellation policy, delivery or progress.

## File reads and writes

[Pread.v](Pread.v) follows positional reads, sequential reads and
individual write attempts through the same
[file pool](../../std/sys/jobs.ingot) and
[dispatcher](../../std/sys/rt.ingot). Each invocation has a distinct
logical identity even if task, ticket and buffer addresses recur.
Workers never see this identity. A slot is one of 16 permits shared
by pending tickets, running jobs and completed tickets. The model
allows any claim and collection order, including FIFO.

`exclusive` and `capacity` check unique ownership of tasks, tickets,
permits and running helpers. `share_sources` and `overlap_safe` check
half-open byte ranges. Two live requests may use overlapping sources
for writes. A read destination excludes any overlap. Different tasks
may borrow the same file handle.

A capacity waiter has no permit or posted ticket and can stop on
cancellation. `reserved`, `pinned` and `retained` keep the permit until
collection and the ticket, handle and buffer loans through resumption.
Cancellation after posting cannot close the handle or release the
buffer early. Bytes may already have been transferred in either direction.

The helper writes the ticket before publishing it under the mutex.
`early` covers completion before the submitter parks. `durable` keeps
that result available until collection, independent of any kqueue
hint. `wake_current` requires a parked owner and a completed ticket.
`dispatch` applies the scheduler's single-wake proof to its matching
wait record. `milestones` and `terminal` project any finite interleaving
onto one call. A submitted call that returns has one claim, publication,
wake and return in order. `retired` excludes later activity on the same
invocation, including after address reuse.

`validated` and `write_prefix` check the direct writer loop for any
finite sequence of replies. Each attempt starts at the end of the
previously acknowledged prefix. Only a positive count within the
remaining length advances the cursor. Error, cancellation, zero or
an excessive count stops the loop. `confirmed` relates a pooled
advance to a matching publication, wake and return. `canceled_write`
rules out replay even when a helper published a positive count before
cancellation won at resume. Synchronous calls supply the same replies
directly. The loop models one `write_all` call.

The proof assumes valid file and buffer loans at entry, accurate
byte ranges, stable disjoint task stacks, an exclusive live ticket,
faithful ring and counter operations, mutex visibility and no task
switch between posting and parking. Only the dispatcher collects, and
it matches the ticket to its parked task before resuming anyone.
The writer supplies the remaining suffix and uses each attempt's
return value once. The ticket retains a shared slice for writes, and
[§15](../../docs/02-memory.md#15-unsafe) permits concurrent shared reads during
the OS call. The model assumes valid pointers throughout each OS
call, accesses within submitted extents and retries of interruptions
only before progress. File position, interleaving of output from
different tasks and choice of synchronous path are outside the model.

The model checks safety. Progress also needs helpers and system calls
to finish, dispatcher scans before sleep, bounded retry when hints are
lost and eventual scheduling of ready tasks. It does not verify system
calls, actual memory accesses, polling latency or pool shutdown.

## Spawn workers

[SpawnPool.v](SpawnPool.v) names each invocation in a finite execution
once, even when later spawns recycle the same record. One block holds
the record, arguments and result. The [scheduler](../../std/sys/rt.ingot)
links it and charges its scope before choosing a route. `admission`
allows posting only with worker eligibility, successful setup and
available capacity. Otherwise the task goes to the cooperative queue.
`single_claim` proves at most one route choice and one matching start.

The CPU service has its own capacity of 16 across pending, running and
completed jobs. It copies the thunk, argument pointer and completion
key, plus a pointer to a cancellation flag. The key identifies the
block to the dispatcher. Helpers never traverse scheduler links.
Collection and retirement form one transition because the dispatcher
cannot admit another job between them.

`sound` equates each scope's active count with its linked, unfinished
tasks. It bounds pool occupancy across all scopes and excludes live
aliases of a block. `pinned` keeps a posted task charged and exclusive
until dispatcher retirement, including after cancellation. The helper
can finish immediately. `before_retire` preserves its published result
and permit independently of lost, duplicated or delayed hints.

`retirement` requires a durable result and decrements the count once.
A detached task releases its block at this point. A joinable task
retains the result. `observed` and `notify` connect publication to the
finished state and a single enqueue of each matching observer.
`join_result` uses the [linear handle history](#waiting-for-task-completion)
to transfer the value once. `drained` limits scope cleanup at count zero
to finished joinable records. `terminal` and `released` identify the
final disposition and exclude further actions on that invocation.

The model assumes correct eligibility checks, valid disjoint blocks
and loans, a single dispatcher, faithful queue operations and mutex
publication. A helper executes only the nonparking thunk, uses its
arguments and result storage exclusively and stops accessing them
before publication. Hints carry no task identity. Joining requires the
unique handle with no outstanding loans. Scope cleanup reclaims only
forgotten handles. The proof omits code generation, pointer layout,
counter overflow, OS behavior and progress. Eventual retirement also
requires returning callbacks and continued dispatcher scans.

## Worker cancellation

[SpawnCancel.v](SpawnCancel.v) extends the spawn protocol with one
atomic flag per posted task and a thread-local binding for each helper.
Scope IDs name lifetimes. A request applies to a scope and descendants
whose parent chain includes it. `project` erases cancellation and
binding cleanup to recover a `SpawnPool` trace, including the exclusive
choice between local execution and posting.

`reset` checks that posting overwrites the flag with the inherited
request even on a reused block. No helper retains a binding to its
previous occupant. `claim_ready` allows a canceled invocation to start.
`polling` gives the worker only its own invocation's bit. `scan_exact`
checks any prefix of a cancellation scan. A concurrent poll can see
the old bit before its store. `ancestor`, `isolated` and `monotone`
show propagation after the scan, isolation of unrelated scopes and
persistence of a true flag during one invocation.

`detach_publish` clears the binding before publishing the result.
`lifetime` keeps the block exclusive and the scope active until retirement.
A request alone cannot reclaim a block or discard the result.
`cancellation_preserves_result` permits normal retirement even if the
dispatcher cancels the scope after the helper finishes.

The model assumes correct ancestry and that `cpu_tasks[..computing]`
contains exactly the posted tasks. The dispatcher appends on posting
and fills a removed entry from the last slot on collection. Scan order
is immaterial. Storing true again for a previously canceled job leaves
its bit unchanged. The dispatcher cannot post or retire during a scan.
Helpers may claim and publish while it runs, leaving the set unchanged.

The service mutex publishes initialization and completion. The model
orders release stores and acquire loads coherently per flag. It assumes
faithful thread-local binding and clearing, nonparking callbacks and
no escape of the pointer. It does not verify the memory model, runtime
code or progress, including whether a callback polls.
