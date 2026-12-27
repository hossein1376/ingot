# A checked slice read in Ingot Core

The [design record](../../docs/impl/core.md) explains the verification goal.
This directory contains the first executable model, a proof of the function's
contract and a proof that reading bytes implements its list semantics.
The [loan model](loans.md) derives the permissions for that load and proves
how delegation, revocation, writes and deallocation affect the result.
The [slice proofs](slice-operations.md) cover disjoint mutable halves,
swaps of owned elements, guarded byte comparisons, byte histograms and
decimal prefix arithmetic.
The [borrow checker proof](borrowing.md) connects local values and last
uses to the same machine for a separate one-word fragment.
The [join proof](joins.md) checks a common continuation for multiple
allocations, including references that point to different words on
different paths. The [loop proof](loops.md) infers a finite header
invariant and proves authorization across any number of iterations.
The [automatic checker](automatic.md) combines these facts with backward
liveness to insert loan endings across branches and loop iterations.
The [linear checker](linear.md) proves that every input owner is consumed,
returned or transferred exactly once on each exit path.
The [allocation checker](creation.md) extends that guarantee to every
successful allocation, including repeated allocations at the same address
inside a loop and exits after a later allocation fails.
The [call rule](calls.md) composes these guarantees across independently
checked functions, including the caller's success and failure handlers.
The [projection proof](projection-bounds.md) checks that properties granted
to `S.Item` hold through generic forwarding and concrete substitution.
It also checks [origin flow](projection-bounds.md#projected-origins) when
an item holds loans even though its iterator holds none.
The [borrowing contract](borrowed-calls.md) checks which loans each
outcome releases, returns to the caller or retains for a named holder.
The [aggregate checker](aggregates.md) follows those loans through
whole moves, partial consumption and destruction of nested values.
The [list proof](list.md) checks `List.push_or_return` over typed slots
and a backing allocation, including relocation and allocation failure.
The [removal and destruction proof](list-removal.md) checks `pop`,
`remove`, `swap_remove` and the ordered callbacks of `deinit_with`.
The [map proof](map.md) checks scalar probing, rehashing, borrowed
queries and ownership across reserve, insert, remove and replace.
The [writer proof](writer-prefix.md) checks bounded prefix growth,
mapping lifetime and error cleanup for right-aligned fields.
The [channel proof](channel.md) checks ownership and FIFO order across
sends, retries, cancellation, receives, close and final cleanup.
The [selection proof](channel.md#selecting-receives-and-timers) checks
the first completing arm and retirement of the whole wait set.
The [scheduler proof](scheduler.md) checks task record ownership across
dispatch, yield, park, wake and recycling on one worker.
The [cross-worker proof](scheduler.md#pinned-tasks) checks owner pinning,
poll validation, retirement and the event queue lifetime.
The [fresh deque proof](scheduler.md#fresh-task-deques) checks work
stealing, task counts and unique dispatch before pinning.
The [task wait proof](scheduler.md#waiting-for-task-completion) checks
completion notifications, losing arms and result ownership through join.
The [kqueue proof](scheduler.md#one-shot-io-registrations) checks
I/O ticket retirement and rejects stale events after descriptor or task reuse.
The [file I/O proof](scheduler.md#file-reads-and-writes) checks shared
write sources, exclusive read destinations, partial writes and cancellation
across a bounded service.
The [spawn proof](scheduler.md#spawn-workers) checks route selection,
scope counts, worker publication and result ownership through reuse.
The [worker cancellation proof](scheduler.md#worker-cancellation) checks
inherited requests, sibling isolation and flag lifetime across record reuse.
The [execution profile proof](profile-counts.md) checks thread assignments
and per-site totals across private counter rows and the shared overflow row.
The [kernel pool proof](kernel-pool.md) checks unique chunk claims,
completion and capture lifetime across serialized parallel jobs.
The [indexed loop proof](kernel-pool.md#indexed-par-for-jobs) checks
grain limits and disjoint range and slice partitions for `par for`.
The [mutable chunks proof](kernel-pool.md#mutable-chunks) checks that
successive yields, splits and worker jobs own disjoint slice elements.
The [shared capture proof](kernel-pool.md#shared-reads-beside-mutable-chunks)
checks concurrent reads alongside those writes and worker quiescence at join.
The [zip proof](kernel-pool.md#zipping-remaining-items) checks shortest
pairing, split order and access to both inputs across worker jobs.
The [enumeration proof](kernel-pool.md#numbering-remaining-items) checks
stable indices through consumption, splitting and nested worker plans.
The [fallible traversal proof](kernel-pool.md#fallible-traversal) checks
admission, competing failures and error publication through the join.
The [sort proof](kernel-pool.md#parallel-sorting) checks pivot placement,
disjoint partition batches and conservation of every element.
The [map_reduce proof](kernel-pool.md#deterministic-map_reduce) checks
item coverage and the exact midpoint tree across parallel jobs.
The [range proof](kernel-pool.md#chunk-and-lane-coverage) checks
absolute SIMD indices, masked tails, disjoint reduction slots up to 32
bytes and reduction order after the barrier.
The [masked loop proof](kernel-pool.md#delayed-loop-exits) checks when
the SIMD emitter can run a common suffix once under the original mask.
The [list borrowing proof](list-borrowing.md) shows how `get`, `get_mut`,
`items` and `items_mut` exclude conflicting access and keep their
projections valid until release.
The [collection reborrowing proof](list-reborrowing.md) derives loan
endings for nested views and their aliases across branches and loops.
The [forward solver](list-inference.md) infers the corresponding
permission invariants without a supplied loop assertion or depth bound.
The [dynamic list proof](list-dynamic.md) checks runtime indices against
changing lengths and proves which bounds facts and loan restrictions
survive each operation and loop back edge.

```ingot
fn read_at(xs: []i64, i: i64) -> i64 ! IndexErr {
    if i < 0 || i >= xs.len {
        fail .outside;
    }
    return xs[i];
}
```

## Replay

The [guarded reads](replay.md), [borrowing comparison](borrowing/replay.md)
and [push comparison](borrowing/reservation/README.md#rocq-results)
cover eleven compiler snapshots. The borrowing proofs check both the
[baseline from `c9661b0`](borrowing/baseline/) and the
[current observations](borrowing/reservation/README.md#current-comparison)
on the same seven bodies. From the repository root,
with Python 3.10+, Rocq 9.3.1 and its standard library on the path, compare
fresh exports and check the proofs together.

```sh
(unset INGOT_BLESS && cargo test -p ingot-driver --test core_export --test borrow_export && sh proofs/core/verify.sh)
```

To replay just the proofs against the committed snapshots, run

```sh
sh proofs/core/verify.sh
```

The [script](verify.sh) translates the JSON and copies the source modules
to a fresh temporary directory. It compiles them, prints theorem
statements and assumptions from
[Audit.v](Audit.v), rechecks the compiled modules with `rocq check -silent -o`
and requires an empty axiom list in the 9.3.1 report. Rocq is independent of
the Rust build. An empty axiom list still leaves the hypotheses below and
the choice of definitions for review.

## The refinement theorem

From [Slices.v](Slices.v), for either `KeepBounds` or `OmitBounds`,

```coq
Theorem read_at_refines mode h u s xs i :
  represents h u s xs ->
  mem_run mode h u s i read_at = Some (run xs i read_at).
Proof.
  intro Rep. apply execution_refines; [exact Rep | ].
  intro. apply read_at_loads_valid.
Qed.
```

`run` takes a logical list. `mem_run` receives only the heap `h`, the
principal `u`, the slice descriptor `s`, the index, the code and the check
mode. It gets the length from the descriptor and the value from the bytes.
The equality holds for every integer index. `read_at_memory_contract`
specializes it to signed 64-bit inputs and proves every returned word fits.

| Memory result | Meaning | Possible for this function under `represents` |
|---|---|---|
| `Some (Returned v)` | Success | Exactly when `i` names element `v` |
| `Some Outside` | Typed failure | Exactly when `i < 0` or `i >= len(xs)` |
| `Some (T01 i n)` | Defined bounds trap | Never |
| `None` | Invalid memory access in this model | Never |

### What the caller supplies

`represents h u s xs` relates two descriptions of the input. It contains
no premise about a successful load.

* The heap is well formed. Live blocks are disjoint, bounded by 2⁶⁴ and
  have coherent grants within their extents. Every live ID precedes the
  next fresh ID.
* The count equals the list length, at most 2⁶². Every element fits `i64`.
  The data address is positive, below 2⁶⁴ and divisible by eight.
* An empty slice needs no backing storage. Otherwise provenance selects a
  live block whose cells are `pre ++ image xs ++ post`. The pointer is at
  the end of `pre`. The principal's grant covers all bytes of the view.
  Surrounding cells may be uninitialized.

The count limit alone cannot justify multiplying by eight. The block extent
and the size of the encoded image together justify this arithmetic.
[Witness.v](Witness.v) constructs a representation at any legal placement.
In particular, any valid list satisfying `8 + 8 * len(xs) <= 2^64` fits at
address 8. Any two representations of a list yield the same result.

### How the proof works

1. [ReadAt.v](ReadAt.v) defines a finite branch language. Its contract uses
   a natural list position equal to the signed index. It proves that the
   guards return the typed error outside the range and select the required
   element inside it. Negative inputs are rejected before conversion to
   natural numbers.
2. [Bytes.v](Bytes.v) proves that encoding any signed 64-bit word and decoding
   its eight little-endian bytes recovers it, regardless of trailing cells.
   `image_lookup` extends this to the element at byte offset `8 * k`.
3. [Storage.v](Storage.v) defines `load64`. It resolves a live ID, checks
   alignment, extent and permission for all eight bytes, then decodes them.
   Missing, uninitialized and malformed bytes fail. `stale_cannot_read`
   covers any offset and any later sequence of valid allocations and
   retirements, including address reuse.
4. In [Slices.v](Slices.v), `element_address` proves the in-range address is
   exactly `data + 8 * i` without wrap, valid and readable. Then
   `element_load_correct` locates and decodes the bytes. `checked_load_refines`
   covers all indices, including the T01 cases of bare indexing.
5. `execution_refines` follows the taken branches. Omitting the inner check
   requires every reachable load to be in range. [Elision.v](Elision.v)
   proves that fact for `read_at`. The outer guards remain. `read_at_stable`
   also covers unrelated allocations and retirements while the backing
   allocation survives. That result is restricted to the original
   allocate/retire relation. [LoanViews.v](LoanViews.v) proves separate
   results for reborrowing and writes in the extended machine.

## A counterexample to blind check removal

In [Examples.v](Examples.v), a block holds `[24, 42]`. Alice can read both
words. Her slice represents only `[24]`. At index 1, checked indexing traps
with `T01 1 1`, a blind load returns 42, and `read_at` returns `.outside`
even with the inner check omitted. A valid memory access can still select
the wrong element. Other cases cover stale IDs, adjacent blocks, a seven-byte
grant, misalignment, signed extremes, an interior view and an empty sentinel.

## Compare with the bootstrap compiler

The [phase 9 replay](borrowing/replay.md) compares three exported list
bodies with the receiver loan model. It checks shared length reads,
last-use release and two-phase activation, including both conflicts
in the rejected program. The [four push bodies](borrowing/reservation/README.md#rocq-results)
distinguish reservation from activation. Delaying exclusion until the
call safely admits one more body under the stated list contracts.

[read_at.ingot](read_at.ingot) and [read_split.ingot](read_split.ingot)
exercise the combined and split guards. Rocq proves `same_core` for the
two hand translations. The [exported graphs](graphs/) preserve the
compiler's actual temporaries, branches and check decisions.
[ExportResults.v](ExportResults.v) establishes the contract on all four
imported bodies. [ExportDeletion.v](ExportDeletion.v) validates the exact
split deletion. [ExportCombined.v](ExportCombined.v) verifies the Boolean
join and the retained check. See the [schema](../../docs/impl/core-export.md)
and [verification record](replay.md).

Regenerate all four snapshots from the repository root with
`INGOT_BLESS=1 cargo test -p ingot-driver --test core_export`. Omit
`INGOT_BLESS` to check the committed files.

```sh
cargo build --bin ingot
for example in proofs/core/*.ingot; do
    target/debug/ingot check --all-targets "$example"
    target/debug/ingot cost "$example"
done
```

At bootstrap revision `0f72903`, the cost report lists one bounds check for
the combined guard and none for the split guards. Both examples passed their
assertions with the fast and optimizing pipelines on M4 macOS. These are
regression observations, separate from the theorem.
