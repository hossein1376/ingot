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
