# When does a shared reader block push?

**The compiler now accepts [push_between](push_between.ingot).** A
shared loan can supply the final argument read. An overlapping reader
needed at the call still blocks exclusive activation. The [§12 rule](../../../../docs/02-memory.md#12-borrows)
and conformance cases landed in `8ad1002`, the frozen comparison data in
`f315750` and the checker and current exports in `8d9f809`.

| Source | Phase 9 body and evidence | Points | Reservation | Activation | Compiler |
|---|---|---:|---|---|---|
| [Save first](push_before.ingot) | [push_before.json](push_before.json) | 69 | [4,8] clear | [4,12] clear | Accept |
| [Read as argument](push_between.ingot) | [push_between.json](push_between.json) | 65 | [4,5] clear | [4,10] clear | Accept |
| [Read again on success](push_through.ingot) | [push_through.json](push_through.json) | 68 | [4,5] clear | [4,10] E1102 | Reject |
| [Nested length](push_len.ingot) | [push_len.json](push_len.json) | 41 | [0,2] clear | [1,3] clear | Accept |

Sites are zero-based `[block,slot]`. Clear means no conflicting loan at
that access. The checker continues analyzing a rejected CFG. There is no
claim that the rejected program executes.

The [baseline](../baseline/reservation/) preserves all four files from
`c9661b0`. Its compiler reported E1102 at [4,5] in `between` and
`through`. The [Rocq results](#rocq-results) compare those claims and
prove both policies on these bodies. The [current comparison](#current-comparison)
checks all seven exports against the delayed calculation.

## Reproduce

From the repository root, regenerate all seven borrowing snapshots with
the first command. This leaves the baseline untouched. The second checks
current bytes and compares every non-evidence field to the baseline.
The remaining commands run the workspace gates and the kernel
audit with the [proof toolchain](../replay.md#replay).

```sh
INGOT_BLESS=1 cargo test -p ingot-driver --test borrow_export
(unset INGOT_BLESS && cargo test -p ingot-driver --test borrow_export --test core_export)
bash scripts/verify.sh
sh proofs/core/verify.sh
```

The [test](../../../../crates/driver/tests/borrow_export/main.rs) lowers
each source twice for `aarch64-macos-m4` and compares replay diagnostics
with ordinary analysis. To check all three targets directly, run

```sh
cargo build -p ingot-driver --bin ingot
for f in proofs/core/borrowing/reservation/*.ingot conformance/borrows/push_len_two_phase.ingot; do
    target/debug/ingot check --all-targets --json "$f" || echo "exit $? for $f"
done
```

Only `through` exits 1 with one E1102. The other four checks succeed.
To compare the two sets of definitions without changing the proofs, use

```sh
python3 -B proofs/core/import_borrow.py /tmp/PhaseData.v /tmp/CurrentPhaseData.v
```

The first module contains the frozen definitions. The optional second
module contains the current ones with the same names. The audit imports
them in separate namespaces.

## What the lowered bodies do

The three view cases share loan 0 of `%0.*` in %1 at [0,2]. The `items`
call at [0,4] returns %2, copied to %3 at [1,1]. Its origins include
`Loan(0)`, `Param(0)` and `Inner(0)`. The guard reads the slice length at
[1,5]. At [1,12] it branches to cleanup and return 0 for an empty view,
or via block 3 to block 4. There is no push on the empty arm.

* **Between.** At [4,5] %8 reserves loan 1 on `%0.*` while %3 is use-live.
  T01 checks %3 and constant 0 at [4,6]. The indexed copy at [4,8] puts
  the word into %9. Both loans count as shared during this read. At
  [4,9] %3 retains storage and origins but loses demand. Only the pending
  loan is live. At [4,10] the checker sees `move %8`, `copy %9`, then
  exclusive activation excluding loan 1 itself. The word has no origins.
* **Before.** T01 and the final copy into %8 occur at [4,4] and [4,6].
  By [4,7] loan 0 is dead. Reservation creates %9 and [4,10] copies
  the saved word into %10. The call moves %9 and copies %10.
* **Through.** The same argument read as in `between` leaves %3 demanded.
  Success reaches another T01 at [8,5] and load at [8,7]. The error
  arm has no such use. Backward union keeps loan 0 live at the call.
  Activation reports primary bytes [158,160), borrow [108,110)
  and later use [213,220) on the success arm. Previously the earlier
  reservation conflict won deduplication with argument span [166,173).
* **Len.** %1 reserves loan 0 first. Loan 1 is a fresh shared sibling
  in %2 at [0,4]. Both count as shared at the nested call [0,6].
  Loan 1 dies by [1,0]. The length moves through a scalar copy from %3
  to %4 at [1,1]. Only the outer push activates loan 0.

## Decision and implementation

[§12](../../../../docs/02-memory.md#12-borrows) now permits the final
read in either evaluation order. [§13](../../../../docs/02-memory.md#13-origins-borrow-flow-across-functions)
keeps the shared receiver loan via `items` and `from self`. The i64 word
carries none. A pending receiver has shared permission and a unique
reservation. It cannot mutate, escape, be invalidated or authorize a
second exclusive request. The [rationale](../../../../docs/impl/decisions.md#4-ownership-and-borrows)
and [checker rules](../../../../docs/impl/checker.md#51-liveness)
separate this from other two-phase operations.

[Lowering](../../../../crates/cfg/src/lower.rs) records an automatic
exclusive receiver on the call target. The signature alone cannot tell
`c.set(x)` from `Counter.set(&mut c.*, x)`. [Analysis C](../../../../crates/cfg/src/check/loans.rs)
relaxes only a two-phase mutable borrow whose activation is an ordinary
call moving that temporary as its marked first operand. Unresolved
activation keeps the stricter check. Explicit arguments, callable values,
task operations and synthesized iterator calls keep their previous rules.
The activation access, backward demand, move and origin analyses, diagnostic
deduplication and phase 10 are unchanged.

The [controls](../../../../conformance/borrows/) include a surviving
alias, a loan passed to the same call, an active exclusive loan, mutation
of a field, a nested exclusive receiver, a move and an explicit method
argument. Across all three targets only `push_between` changes acceptance
in this group. The later-use label moves to the surviving read in
`push_through` and `push_alias`, and from the argument copy to the call
in `reservation_argument`. The other 39 borrowing cases have identical
all-target JSON results after removing timing. A separate native smoke
test ran `push_between` on an empty list, seeded it with 71 and checked
each appended word while growing to 32 elements under both pipelines.

## Wire additions in `ingot.borrow.v2`

Keep the [v1 conventions](../README.md#wire-format) for sites, spans,
digests, ordered operations and sparse point evidence. The three v1
files are unchanged. The v2 caller takes only %0 of type `&mut List`
and returns i64. The interface adds `std.list.impl.push` with receiver
`&mut List`, item `i64`, return `void`, error `std.mem.AllocErr` and null
`from`. The result local has type `void ! std.mem.AllocErr`.

| Form | Interpretation |
|---|---|
| `["call",name,["move",r],["copy",x],dest,next]` | Push consumes the receiver temporary and copies the item in this order. Write the tagged result on either outcome and continue at `next`. Single-operand calls keep their v1 form. |
| `["tag",l]` | Read the u8 discriminant of the result without consuming it. |
| `["switch",value,[[tag,block],...],default]` | Select by numeric equality. Preserve ordered decimal-string cases and the default edge. Here 0 selects ok, 1 and default select err. |
| `["variant",l,v,name,holds]` | Refinement after the test. Check consistency with the incoming tag. This row creates no value. |
| `["move_payload",l,v]` | Consume the selected payload once, under `use` for ok (void) or `discard` for err (AllocErr). |

In `between`, block 5 switches on %10 via %12, block 6 consumes ok and
continues to block 8, and block 7 consumes err, cleans up and returns
−1. All callers catch allocation failure. That return is ordinary success
at the caller boundary. T01 is a separate trap.

The [test-only observation](../../../../crates/cfg/src/check/trace.rs)
adds projected move facts `[["payload",l,v],state]` alongside whole-local
facts. A missing child inherits its parent here. Access paths can also be
`[["payload",v]]` relative to the access root. Use the live entry for the
conflicting ID at that point to recover the witness before deduplication.
The body contains the moves and refinements independently of this evidence.
This slice excludes general aggregate analysis, arbitrary callees and
nested move paths. Unsupported projected moves fail export.

The wire grammar is unchanged by §12. The exporter checks the implicit
receiver marker on the supported methods. An access labeled `shared` at
the creation of a two-phase exclusive loan means the requested permission
while pending. The loan record and borrow operation still say `exclusive`.
A competing reservation would conflict even when both permissions are
shared. None of these seven bodies contains two such reservations.

## Rocq results

**Delayed exclusivity is sound for these four bodies under the contracts
below.** [PushResults.correspondence](../../PushResults.v) quantifies
over each imported caller, either admission policy, every allocator
proposal and every represented input. Acceptance implies the caller
contract. For a rejected body on nonempty input, execution up to the
first failed gate gives exactly the first derived conflict site, with
no push receipt. The empty arm of a rejected body can still finish in
the model. The compiler makes one decision for the whole body.

| Caller | BothGates on nonempty input | ActivationOnly on nonempty input |
|---|---|---|
| `push_between` | Denied at [4,5] | Push the original first word |
| `push_before` | Push the original first word | Same |
| `push_through` | Denied at [4,5] | Denied at [4,10] |
| `push_len` | Push the original length | Same |

### What the proof checks

* [import_borrow.py](../../import_borrow.py) checks the schema, fixed
  interface, source hash, byte ranges, body fingerprint and references.
  It emits each graph separately from its claims in both data modules.
  [PushTypes](../../PushTypes.v) follows both guard arms and both replies,
  checks storage and typed use, follows the tag switch and requires the
  matching refinement and one payload consumption before cleanup.
* [PhaseFlow](../../PhaseFlow.v) and [PhaseCheck](../../PhaseCheck.v)
  reconstruct the loan catalog, origins, whole and payload moves, backward
  demand, live modes, witnesses, ordered accesses, activation exception,
  conflicts and reports. [PushReplay](../../PushReplay.v) proves four
  equalities of complete evidence records and checks 65 + 69 + 68 + 41
  points. The claims occur only on the comparison side. The delayed
  calculation changes just the incoming permission at reservation.
  Its remaining `through` diagnostic uses the second witness.
* [PushExec](../../PushExec.v) follows the decoded operations with a
  receiver book, initialized values, typed slots and allocation world.
  It uses body-derived demand to trim actual handles. It never consults
  the checker verdict or static loan IDs. [PushRuns](../../PushRuns.v)
  proves the traces including T01, loads, calls, tag selection and returns.
  A return requires an empty frame and idle receiver.
* In `between`, `shared_pending` and `pending_read` prove that two distinct
  shared grants coexist and the original view reads the initialized word.
  `after_argument` proves that the sweep at [4,9] revokes precisely the
  reader, then ending the pending grant restores exclusive access. In
  `through` the sweep retains both. `surviving_reader` proves that ending
  the pending handle alone cannot authorize push with another resolving
  reader. Even a use confined to success blocks the call before its
  outcome is known.
* `guarded_empty` gives return 0 without indexing or pushing in all
  three view cases. On nonempty input `first_facts` proves the guard
  falls through and index zero passes. `identical_pushes` gives the same
  allocation receipt and caller return for delayed `between` and either
  policy on `before`. `push_length` proves the nested shared read supplies
  the pre-call length, including 0 on empty input. Its signed range follows
  from the capacity bound.
* `scalar_sound` specializes [push_or_return_sound](../../ListPush.v).
  Success returns 1 with precisely the submitted word appended. The
  receipt records the new world, vector and any retired backing. Failure
  gives back the identical word with the original world and vector and
  no retirements. The scalar contributes no inventory, so
  [push](../../../../std/list.ingot) can drop it and propagate the error.
  The caller consumes that payload and returns −1 normally. A T01 trap
  and a stuck allocation are separate outcomes excluded by these proofs.

### Controls and limits

[PushControls](../../PushControls.v) retains a copied alias and separately
leaves only a later T01. Each blocks activation. Removing that last check
allows the call. Probing activation during nested length evaluation fails.
The validator rejects a copied receiver, wrong item, reversed switch,
swapped payloads, repeated or missing moves and incomplete cleanup.
Erasing only the second conflict or changing only its witness breaks
evidence equality despite unchanged diagnostics. [Importer tests](../../test_borrow_import.py)
also exercise stale identity, malformed tags, paths and signatures.

A represented one-word heap exercises resize in place, relocation and
allocation refusal. In `relocated_reader`, the old window still passes
its index check but allocation 0 has been retired and the new vector
uses allocation 1. Keeping that window would violate `in_list`. This
explains the risk of bypassing activation even when the values are copied
unchanged.

The boundary is intentional.

* The input satisfies [represented](../../PhaseContracts.v) for initialized
  signed i64 slots with eight-byte layout. A fresh isolated receiver book
  models exclusive custody. The environment must supply this authority,
  respect the reservation and prevent interference, hidden aliases or
  reentrant mutation. The pending receiver is affine, has only shared
  permission before the call and cannot escape. The only intervening
  operations here are shared or scalar computations and local bookkeeping.
* We assume the `items`, `len`, `push` and allocator contracts, including
  stable shared reads, initialized prefix, relocation and error behavior,
  the result ABI and effect-free scalar and error disposal. Proposals are
  arbitrary. No allocation progress or extra nonempty premise is needed.
  The library source, raw bytes and allocator implementation remain
  outside this proof.
* The Rust lowering, exporter, instrumentation, source mapping, JSON and
  Python translation, hashes and tool environment link the checked terms
  to the compiler. The kernel checks the resulting definitions. Static
  and dynamic replay share the body and demand computation. The proof
  covers these acyclic callers with one direct receiver and one push
  site each. It establishes no general solver theorem, arbitrary alias
  or reborrow rule, nested exclusive reservations, loops, resource-bearing
  payloads, concurrency or native-code correctness.

## Current comparison

[CurrentReplay](../../CurrentReplay.v) checks all **464 points** in the
seven current exports. `same_bodies` compares the decoded graphs to the
[baseline](../baseline/) and checks the supported shapes. `replay` computes
`delayed` from those graphs and compares the complete evidence records,
including the 221 v1 points and 243 v2 points. The existing `BothGates`
proofs still check the frozen claims. Rocq 9.3.1 rechecked all 146
modules with `rocq check -silent -o` and reported `* Axioms: <none>`.

| Caller | Changed reservation | Current conflict | Verdict or diagnostic change |
|---|---|---|---|
| `shared_len` | None | None | None |
| `pop_live` | [8,6] | [8,8] | Same E1102 and witness |
| `pop_after` | [8,12] | None | None |
| `push_between` | [4,5] | None | Accepted, E1102 removed |
| `push_before` | [4,8] | None | None |
| `push_through` | [4,5] | [4,10] | E1102 later use moves from [166,173) to [213,220) |
| `push_len` | [0,2] | None | None |

`point_delta` checks that changing only the six reservation accesses from
exclusive to shared and clearing their conflicts reproduces every point.
The loan records remain identical. `stale` rules out the old claims for
each changed body, including the three accepted under both policies.
`decisions` checks verdicts, diagnostics and remaining conflicts separately.

* `accepted_runs` proves trace equality for shared length and saved pop.
  The [read and removal contracts](../replay.md#permission-and-execution-theorems)
  therefore carry over, including out-of-range returns. On an in-range
  input `live_pop` reaches denial at its only conflict.
* `push_runs` specializes [PushResults.correspondence](../../PushResults.v)
  to `ActivationOnly`. For nonempty input `through_denied` checks the
  surviving witness and first denial at [4,10] without a push receipt.

**Scope.** The comparison checks at most one exclusive reservation site
and a matching direct move of its temporary in block order. It refuses
even a second reservation dropped before the first call. This restriction
keeps the shared permission calculation specific to these callers.
`unsupported` also rejects a missing or copied receiver, a one-phase
exclusive borrow, ending the temporary early and passing the view as the
scalar item. The wire lacks a marker for explicit method syntax. The
exporter must check that distinction. These controls establish rejection
of unsupported shapes, without deriving their compiler diagnostics.
The [controls and limits](#controls-and-limits) above still apply.
Loops and reuse of a static loan site across iterations remain outside
the proof.
