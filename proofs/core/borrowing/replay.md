# Phase 9 replay results

**The independent analysis agrees at all 221 points under both policies.**
The results below describe the [frozen observations](baseline/) under
`BothGates`. [CurrentReplay](../CurrentReplay.v) proves that the complete
execution traces of the accepted bodies are unchanged under `ActivationOnly`.
For the rejected body only activation at [8,8] still conflicts with the
live view. The [current comparison](reservation/README.md#current-comparison)
also checks four push callers.

## Replay

Use the Rust toolchain, Python 3.10+ with the standard library, and Rocq
9.3.1 with its standard library. From the repository root run

```sh
(unset INGOT_BLESS && cargo test -p ingot-driver --test core_export --test borrow_export && sh proofs/core/verify.sh)
```

This checks fresh exports against current committed bytes, including the four
[guarded reads](../replay.md). The kernel checks both sets of borrowing claims.
To regenerate only the current borrowing snapshots
deliberately, use `INGOT_BLESS=1 cargo test -p ingot-driver --test borrow_export`
and review the diff. To inspect the data definitions use
`python3 -B proofs/core/import_borrow.py /tmp/PhaseData.v /tmp/CurrentPhaseData.v`.
[verify.sh](../verify.sh) generates all data modules in a fresh
directory, compiles all proofs and controls, prints the principal statements
and assumptions in [Audit.v](../Audit.v) and requires an empty axiom
report from `rocq check -silent -o`. The compiler build has no proof dependency.

A clean Git archive of `d48b487` reproduced byte-identical phase 9
definitions. All eight Rust exporter tests and nine Python test methods
passed. Rocq 9.3.1 rechecked 138 modules and reported `* Axioms: <none>`.

The [phase 9 exports](README.md) at `2d29a10` use `ingot.borrow.v1` on
`aarch64-macos-m4`. These SHA-256 values cover compact `[interface,body]`
in emitted order. Evidence and locations are outside that digest.

| Input | Points | Fingerprint | Result |
|---|---:|---|---|
| [shared_len](baseline/shared_len.json) | 68 | `faaf87b7b0cd5fe7744c0b6e64ef50eb19f58d76302347f0a6909065a6ad18c4` | Accept |
| [pop_live](baseline/pop_live.json) | 75 | `9d8b60ad8a5e8aa36a84e5263273e052038ce4792b51e5b4010161f69e6db2ee` | Reject, two conflicts and one E1102 |
| [pop_after](baseline/pop_after.json) | 78 | `14897799a00e2d925dfcd1faba74dea46d30238bd8cfad95170ceffd5e9cce1d` | Accept |

## From rows to a decision

[import_borrow.py](../import_borrow.py) checks the closed grammar, nominal
List and caller ABI, references, row numbering, source hash, span tables and
body fingerprint. It emits [graph and evidence data](../PhaseSyntax.v)
separately. Caller-local file identity, diagnostic label order and the
single supported projection are checked during decoding. The graph keeps
operation spans and optional read spans. Local display names and declaration
locations stay in JSON. The side conditions on `items`, `len` and `pop`
are checked in Rocq.

1. [PhaseTypes](../PhaseTypes.v) checks the signature table and follows
   every edge with a frame of active and initialized slots. It requires
   copyable arguments to the shared calls, a moved temporary for pop,
   receiver borrows through %0, well-typed assignments, valid returns
   and complete cleanup. Branches explore both arms. Reaching the block
   count without finishing an acyclic path or leaving a block unvisited
   rejects the body.
2. [PhaseFlow](../PhaseFlow.v) numbers borrow sites in body order. It
   enumerates incoming paths, propagates moves and origins, then joins
   whole-local facts. A receiver borrow carries its loan and `Param(0)`.
   The `from self` call includes reachable origins, hence conservative
   `Inner(0)`. The shared descriptor copy preserves all three. Scalar
   values and optional words carry no loans. Ending storage can leave
   stale origin facts. Missing move facts default to Init, and differing
   arm facts become Maybe even for dead slots. Availability follows the
   separate lifetime check.
3. Backward demand takes the union of successor needs, kills a whole-local
   destination and adds operands, including both T01 operands. Storage
   markers alone generate no demand. [PhaseCheck](../PhaseCheck.v) follows
   the origins of demanded holders and closes over live loan roots, retaining
   witness spans. Here all loans are on %0.* and this closure adds no
   further loan. It derives ordered accesses and overlapping conflicts.
   A reservation is effectively shared until the moved receiver's call.
   Activation excludes its own ticket. The check affects liveness, while
   the subsequent indexed operation generates the actual copy accesses.
4. [correspondence](../PhaseResults.v) proves `supported g = true` and
   `analyze g = e` for every imported pair. Equality covers loan records,
   every pre-state, use-live set, effective mode, witness, access, conflict,
   decision and diagnostic. The diagnostic rule merges identical reports
   in this fragment. None of these claims feeds the analysis or execution.

## Permission and execution theorems

[PhaseExec](../PhaseExec.v) executes ordered rows and actual branches.
Before each row, [trim](../ListHolders.v) uses the derived demand and
concrete incoming handles to revoke dead loans, preserving ancestors.
A copy shares a tag. A move consumes the receiver slot. Static ticket
numbers and runtime tags are distinct. Here the input has ghost receiver
ID 0 and root tag 0. The three fresh tags on the long path are 1, 2 and 3.
A return reads its operand before cleanup and requires an empty frame and
idle receiver. Denial, T01, stuck execution and exhaustion are distinct.
Only a defined return establishes either accepted contract.

**Shared read.** [shared_replay](../PhaseShared.v) and the two pop traces
compute the same [guard prefix](../PhaseContracts.v). A negative index
takes block 5 and skips the length call. Otherwise block 4 borrows again
and reads through tag 2 while tag 1 protects the view. Block 7 supplies the
comparison. The assignment to %8, copy into %15 and branch in block 6
select block 2 with no live view or block 3 with a demanded view.
`actual_read` uses `read_ref_exact` and the list representation to prove
that %4's window covers the signed index and returns the exact typed word.
[shared_correct](../PhaseShared.v) returns −1 outside the range or the
original indexed word inside, preserving the vector in both cases.

**Discrepancy resolved for these calls.** [DynGraph](../DynGraph.v)
projects `TestIndex` to `WriteOwner`. [DynStep](../DynStep.v) requires
an idle receiver. That model is conservative here. Under
[§§12–13](../../../docs/02-memory.md#12-borrows) a shared loan permits another
shared borrow. [shared_count_allowed](../PhaseContracts.v) proves that
although the owner cannot be used directly, delegation of a fresh shared
sibling preserves the existing reader and gives the count through the
new handle. `suspended_count_denied` separately proves that after a
shared reborrow the exclusive parent cannot authorize that read, while
the child resolves. The old dynamic solver remains unchanged.

**Live view.** [live_conflicts](../PhaseLive.v) finds %4 at [8,6] and
[8,8]. Both requests conflict with loan 0. The primary span [180,182],
borrow [115,117] and later use [201,208] agree, so only one diagnostic
remains. The witness is the check at [9,5], before the copy at [9,7].
`live_rejected` proves denial on all in-range calls. The baseline execution
stops at reservation. The current `ActivationOnly` execution reaches
denial at activation.
`other_reader_blocks` proves why revoking the reservation cannot release
the other view. Later compiler rows describe static analysis only.

**Saved word.** [after_accepts](../PhaseAfter.v) finds the last use of
%4 at [8,9]. Loan 0 is dead at [8,10]. Its origins remain in %4 and
%17 has none. The exclusive request at [8,12] tests idle authority and
creates a noncopyable pending receiver with shared permission. At [8,14]
the call consumes %18, revokes just that grant and runs the exclusive
`owner_pop` gate. `sole_reservation` characterizes that transition.
`after_replay` reduces the actual continuation including the discarded
optional result. `after_correct` uses `pop_sound` to prove that for
`xs = pre ++ [last]` an in-range call returns the original indexed word
and leaves a represented `pre` with unchanged backing and capacity.

[decision_sound](../PhaseResults.v) ties the computed verdict to these
runtime results on the in-range path. `early_return` proves that the
out-of-range path returns −1 without mutation on all three graphs.
That path in the rejected graph does not justify accepting the whole body.
An in-range word can itself be −1.

## Negative controls

[PhaseControls](../PhaseControls.v) edits decoded rows in Rocq.
[Decoder tests](../test_borrow_import.py) exercise the wire boundary.

| Edit or control | Checked outcome |
|---|---|
| Keep only a copied alias %21 live after pop | Both gates conflict again. Execution denies each in its respective run. |
| Replace the later load by constant 7 | T01 still demands %4. Removing T01 as well yields a different accepted program returning 7 after pop. |
| Remove `from self` | Transfer loses the holder. The signature check refuses the body. |
| Wrong root, missing reservation, copied or wrong activation operand | Unsupported by the receiver and call checks. |
| Reuse old evidence, forge acceptance or erase only the activation ID | Equality fails, even with an unchanged decision in the last case. |
| False short answer, missing join write or incomplete early cleanup | Negative input traps in the first mutation. The other two fail validation. |
| Suspended parent and shared child | Direct read denied, child read succeeds. |
| One-element hypothetical pop at zero | [stale_window](../PhaseLive.v) proves the original window no longer fits despite unchanged backing. A separate byte example shows 24 can remain readable at that address. |
| Malformed JSON, duplicate fields, stale source or body, invalid references or unsupported forms | Decoder refuses the input. Changing evidence alone cannot change the emitted body. |

## Assumptions and remaining scope

* The premises are [represented](../PhaseContracts.v) and `ReadAt.i64 i`.
  This specializes `ListPush.list_rep` to eight-byte aligned words without
  embedded resources and requires signed initialized elements. Exclusive
  input authority is modeled by a fresh receiver book in an isolated
  invocation. The environment must supply this custody and preserve the
  backing reservation, descriptor and authority without interference.
* [List.items, len and pop](../../../std/list.ingot) are contract dependencies.
  Items returns the whole initialized prefix with the receiver loan.
  Len reads its current count under shared authority. Exclusive pop returns
  none on empty or transfers the last word and shortens the live prefix.
  The proofs use typed slots and the existing loan operations. They do
  not establish the raw slice, byte encoding or library implementations.
* The Rocq kernel checks proofs against these definitions and the standard
  library. Identifying the data with compiler behavior trusts the Rust CFG
  projection, phase 9 instrumentation, spans, JSON writer, Python translation,
  fingerprint checks and replay environment. Hashes detect drift operationally.
  Parsing, elaboration, the whole Rust checker, native code, linking, runtime
  and hardware remain outside this theorem.
* This is a finite comparison of three direct-receiver graphs. It provides
  no general dataflow soundness or completeness theorem, no loop solver for
  this grammar and no coverage of arbitrary calls, nested arguments, tasks,
  aggregate moves or competing diagnostic witnesses. The baseline pop cases
  agree at both gates. The [v2 comparison](reservation/README.md#rocq-results)
  checks a competing reader that dies between reservation and activation
  and distinguishes the two witnesses when it survives.
