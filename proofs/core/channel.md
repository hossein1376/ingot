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

The model assumes each callback takes ownership and returns. The events
describe a contract. They do not verify [the implementation](../../std/sync.ingot),
unsafe ring storage, allocator behavior, locking, scheduling, cancellation,
concurrent execution or compiler refinement. The [audit](Audit.v) checks
the theorems as part of [Core replay](README.md#replay).
