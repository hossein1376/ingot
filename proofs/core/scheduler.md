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
