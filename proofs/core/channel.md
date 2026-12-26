# Channel ownership

[Channel.v](Channel.v) models the nonblocking operations of
[`Chan[T, A]` in §6](../../docs/std/sync.md) as a single-threaded FIFO.
Start after successful initialization, or at any state with positive
capacity, a queue within capacity and distinct ownership tokens across
the queue and caller. Two items with identical bytes can have different
tokens. A sender must own the token it offers.

`conservation` proves that every finite trace preserves the capacity
bound and the combined inventory, including uniqueness. It also proves
the following equality of ordered lists.

    initial queue ++ successful sends = successful receives ++ final queue

The caller may resend a received token. A full or closed send returns
the original token without changing either inventory. Closed takes
priority over full. `after_close` and `closed_trace` show that closing
preserves queued items, is idempotent and prevents further successful
sends. Receiving still takes the head. Once empty, an open queue
returns `.none` and a closed queue reports `.closed`.

`cleanup_exact` covers terminal `deinit_with` after any such trace.
Each remaining token goes to the callback once in FIFO order, followed
by one buffer release event. Together the callback tokens and the
caller’s remaining tokens account for the original inventory exactly.

## Blocking calls on a single worker

A blocking sender takes its token out of the caller’s available inventory.
It keeps the token while parked. Waking only makes the sender ready to
retry. Another sender may fill the queue first. Each atomic attempt
checks cancellation before inspecting the channel. Cancellation or
closure returns the original token. A full queue parks the sender again.
An empty receive may retry later. A canceled receive changes no ownership.

`blocking_conservation` proves the same FIFO equation and capacity bound
for arbitrary finite interleavings. Uniqueness now covers pending senders
as well as queued and caller-held tokens. `returned_once` places a
returned token in the caller’s hands exactly once across all three
inventories, including after wakeup. It says nothing about when a sender
will run. Cleanup assumes all calls have finished.

The model assumes atomic attempts, a supplied cancellation decision
and callbacks that take ownership and return. It does not verify
[the implementation](../../std/sync.ingot), unsafe ring storage, allocator
behavior, locking, scheduling, cancellation delivery, progress, parallel
execution or compiler refinement. The [audit](Audit.v) checks
the theorems as part of [Core replay](README.md#replay).

## Selecting receives and timers

[ChannelSelect.v](ChannelSelect.v) models the sequential polls in
[`run_select`](../../std/sys/rt.ingot). Each round starts with a fresh
[`WaitCx`](../../std/task.ingot) and an arbitrary permutation of distinct
arm IDs. Multiple arms may read the same channel. Timers have prepared
deadlines and each poll can observe its own clock sample.

`round_exact` and `winner_once` split the order at the first completion.
Every earlier poll returned `.none` on the original state. No later arm
ran. `round_effect` projects that round onto each channel. Only a winning
receive of a value removes the FIFO head. A timer, cancellation, a drained
closed channel and a round without a winner leave all pools unchanged.
Cancellation is checked before readiness.

`select_conservation` applies the blocking trace theorem to repeated
rounds, with arbitrary channel activity allowed between them. A wake
does not guarantee that an item will still be there on retry. `owners`
preserves the combined inventory and its uniqueness across a finite set
of channel IDs. This model accounts for tokens within their channel's
pool and excludes transfers between pools.

`waiting_exact` checks all descriptor keys on a round without a winner.
The runtime fills the array from the end. Its keys are exactly the
reverse poll order, with a null for each timer. A clock sample matches
the accumulated deadline exactly when some timer is due.
A parked task has one waiting-list record for all its requests.
`wake_once` removes that record exactly once on a matching notification.
`alarm_exact` checks the recomputed minimum over the remaining waiters.
`completed_clean` and `retry_clean` show that a winner or `else` leaves
no registration for later notifications. A retry that parks again
publishes only the new round's requests.

The model assumes one nonpreemptive worker, nonblocking polls, stable
nonnull channel identities and one waiting-list record per parked task.
It models a wake pass as a partition of that queue.
It does not verify stack storage, queue pointers, the shuffle algorithm,
other waitable operations, clock accuracy, fairness or progress.
