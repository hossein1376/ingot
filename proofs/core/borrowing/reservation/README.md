# When does a shared reader block push?

**The compiler rejects [push_between](push_between.ingot) at reservation
alone.** The last read finishes before activation. This is the case that
the [two pop graphs](../replay.md) could not distinguish. Commit
`5613576` adds the compiler observations on top of `94e53da`. Independent
Rocq replay of these four graphs remains open.

| Source | Phase 9 body and evidence | Points | Reservation | Activation | Compiler |
|---|---|---:|---|---|---|
| [Save first](push_before.ingot) | [push_before.json](push_before.json) | 69 | [4,8] clear | [4,12] clear | Accept |
| [Read as argument](push_between.ingot) | [push_between.json](push_between.json) | 65 | [4,5] E1102 | [4,10] clear | Reject |
| [Read again on success](push_through.ingot) | [push_through.json](push_through.json) | 68 | [4,5] E1102 | [4,10] E1102 | Reject |
| [Nested length](push_len.ingot) | [push_len.json](push_len.json) | 41 | [0,2] clear | [1,3] clear | Accept |

Sites are zero-based `[block,slot]`. Clear means no conflicting loan at
that access. The checker continues analyzing a rejected CFG. There is no
claim that the rejected program executes.

## Reproduce

From the repository root, regenerate all seven borrowing snapshots with
the first command. The second checks the committed bytes without writing.
The last runs the workspace gates including the conformance ratchet.

```sh
INGOT_BLESS=1 cargo test -p ingot-driver --test borrow_export
(unset INGOT_BLESS && cargo test -p ingot-driver --test borrow_export --test core_export)
bash scripts/verify.sh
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

Expect exit 1 and one E1102 each for `between` and `through`. The other
three checks succeed. With the [proof toolchain](../replay.md#replay),
`sh proofs/core/verify.sh` checks the existing proofs. Its current
borrowing importer covers only v1.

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
  The two conflicts share primary bytes [158,160) and borrow [108,110).
  Their later-use witnesses differ, [166,173) for the argument and
  [213,220) for the success arm. The one diagnostic retains the first.
* **Len.** %1 reserves loan 0 first. Loan 1 is a fresh shared sibling
  in %2 at [0,4]. Both count as shared at the nested call [0,6].
  Loan 1 dies by [1,0]. The length moves through a scalar copy from %3
  to %4 at [1,1]. Only the outer push activates loan 0.

## Specification question for review

[§12](../../../../docs/02-memory.md#12-borrows) prohibits exclusive
borrows during a live shared loan, gives last-use liveness and delays
automatic receiver activation until the call. [§13](../../../../docs/02-memory.md#13-origins-borrow-flow-across-functions)
explains why `items` keeps the loan via `from self` and why a copied i64
carries none. The specified [nested length case](../../../../conformance/borrows/push_len_two_phase.ingot)
creates the reader **after** reservation. Its acceptance leaves open what
permission is needed to reserve while an earlier reader is live.

[Checker §§5.1–5.2](../../../../docs/impl/checker.md) distinguish the
effective mode of an existing loan from the kind of an incoming access.
In [loans.rs](../../../../crates/cfg/src/check/loans.rs), `rvalue_accesses`
requests exclusive access immediately. `exclusive_now` treats a pending
loan as shared for intervening reads. `activate` checks exclusive access
again. For these conflicts `report` deduplicates by code, primary span and
loan ID with an empty exit key. The witness is outside the key.

This is a conservative restriction under a delayed-exclusivity reading.
If reservation itself counts as an exclusive borrow, the compiler follows
§12. If it requires only shared permission until activation, `between`
is an acceptance defect. These observations establish no safety defect.
For review, consider permitting an existing shared reader at reservation
provided no conflicting reader survives activation. Keep mutation and
invalidation forbidden while pending. Decide the rule explicitly and add
contrasting conformance cases before changing the checker. The exports
record current behavior only.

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

## Rocq handoff

1. Import v2 mechanically alongside v1. Validate source and body identity,
   types, calls, both result arms, tag consistency, moves and storage.
   Independently reconstruct all 243 points including witness selection,
   ordered accesses, self-exclusion, conflicts and diagnostic deduplication.
   Compare every field to evidence without using it to drive the replay.
2. Extend [BothGates and ActivationOnly](../../PhaseExec.v) separately.
   On nonempty input, show why the former denies both rejected cases at
   reservation. Can a shared pending grant preserve the existing view
   through the argument load, then release only dead readers and activate
   in `between`? Show why `through` still fails at activation. Treat this
   second experiment as a policy comparison.
3. Prove the empty guard and T01 obligations. For accepted pushes, prove
   return 1 with exactly the original first word or pre-call length appended
   on success, and −1 with unchanged sequence on error. Include empty
   `push_len`, relocation, in-place success and complete cleanup. Compare
   the hypothetical delayed `between` outcome to `before`.
4. Retain a copied alias, keep only the later T01, activate at the nested
   call, copy the pending receiver, swap payload tags, double-move a
   payload, erase one conflict or change only the second witness. Require
   refusal, a derived outcome change or failed evidence equality. Exhibit
   why successful relocation can invalidate the surviving reader.

Assume exclusive custody, a represented list of initialized signed words,
no interference and explicit [library contracts](../../../../std/list.ingot).
Relate [push_or_return_sound](../../ListPush.v) to push dropping a failed
scalar item. Assume no allocator progress guarantee. The Rust projection,
trace, spans and translation remain trusted links. Document any additional
premises, preserve the v1 replay and run the kernel audit. Leave compiler
policy and normative wording for separate review.
