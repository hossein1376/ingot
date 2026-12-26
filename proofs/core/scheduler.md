# Task record ownership on one worker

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
