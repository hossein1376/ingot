# Phase 9 borrowing correspondence

The [Rocq verification record](replay.md) gives the complete replay
command, theorem statements, mutation results and trust boundary.
[PhaseResults.v](../PhaseResults.v) independently derives the three
decisions and relates them to execution under explicit method contracts.
The compiler observations below are comparison targets only.

The [reservation comparison](reservation/README.md#rocq-results) covers four additional
push graphs in `ingot.borrow.v2`. The same commands check or regenerate
all seven current snapshots. [CurrentReplay](../CurrentReplay.v) checks
[all 464 points](reservation/README.md#current-comparison) under delayed
exclusivity. The [baseline](baseline/) proofs still check the same bodies
under the policy from `c9661b0`. The grammar below covers v1.

| Program | Phase 9 snapshot | Compiler decision |
|---|---|---|
| [Shared length read](shared_len.ingot) | [shared_len.json](shared_len.json) | Accept `xs.len()` while `view` is live |
| [Pop before the read](pop_live.ingot) | [pop_live.json](pop_live.json) | Reject with one E1102 |
| [Pop after saving the word](pop_after.ingot) | [pop_after.json](pop_after.json) | Accept, even though `view` still has storage |

Each source is a standalone file with one function. From the repository
root, check the snapshots or deliberately regenerate them with the
second command.

```sh
(unset INGOT_BLESS && cargo test -p ingot-driver --test borrow_export)
INGOT_BLESS=1 cargo test -p ingot-driver --test borrow_export
```

The [driver test](../../../crates/driver/tests/borrow_export/main.rs)
uses `pipeline::analyze_path` twice per file. It reads the unoptimized
`cfgs` even for the expected rejection. A missing graph, unsupported
operation or incomplete analysis fails the export. The test checks
byte stability, the diagnostic code and labels, moves, origin transfer,
loan liveness, reservation and activation. The export target is the
driver default, `aarch64-macos-m4`. To compare ordinary diagnostics on
all targets, use `cargo run -q --bin ingot -- check --all-targets --json FILE`
for each source separately. Expect exit 1 for `pop_live.ingot`.

## Events checked during replay

Sites are `[block,slot]`, including terminators. Numbers below describe
these snapshots only. Derive events from the operations during replay.

1. At `[0,3]` a shared borrow of `%0.*` creates compiler loan 0 in %2.
   The `items` call at `[0,5]` returns %3. Its `from self` origin flow
   and the copy at `[1,1]` carry loan 0 into %4 (`view`). Ending %3 and
   %2 does not end that loan.
2. A negative index takes the short arm in block 5. Otherwise `[4,3]`
   borrows `%0.*` shared again, and `[4,5]` calls `len` through %10.
   Loans 0 and 1 are both live at the call. The return value is a word.
   Blocks 5 and 7 assign %8. Block 6 copies it to %15 and branches.
   Loan 0 is dead on entry to the early return in block 2 and live on
   entry to block 3. Follow each edge separately.
3. In `shared_len` and `pop_after`, T01 at `[8,7]` uses the count of
   **view %4** and index %16. The indexed copy at `[8,9]` is the final
   use of %4. At `[8,10]` loan 0 is dead. In `pop_after` the word in
   %17 survives the mutation. The origin map still contains loan 0 for
   %4 even when it is no longer use-live.
4. Compare the two calls to `pop` on the same receiver.

| Event | `pop_live` | `pop_after` |
|---|---|---|
| Create two-phase loan 2 | [8,6] in %16 | [8,12] in %18 |
| Loan 2 live, not yet exclusive | [8,7] | [8,13] |
| Move receiver and activate loan 2 | [8,8] | [8,14] |
| Live holder of loan 0 at both accesses | %4 | None |
| Conflict with loan 0 | E1102 at activation only | None |
| T01 and indexed copy | [9,5] and [9,7] | [8,7] and [8,9] |

The [checker](../../../crates/cfg/src/check/loans.rs) requires shared
permission and a unique reservation for the automatic receiver. The
call requires exclusive access, excluding its own loan. In `pop_live`
only [8,8] conflicts. The [old evidence](baseline/pop_live.json) has a
second conflict at [8,6]. The one diagnostic remains identical. Its
`later_use` points to `view[i]` because the check already uses the view.
The indexed copy is a distinct later row.
Rows after a conflict describe static analysis of the rejected body.
They do not authorize execution.

## Wire format

`ingot.borrow.v1` has top-level `schema`, `target`, integer `phase` (9),
`interface`, `body`, `source_map` and `evidence`. Use the
[guarded-read conventions](../../../docs/impl/core-export.md) for ordered
`[slot,operation]` rows, block and local indices, half-open UTF-8 byte
spans, local names, statement and optional read spans, source digest,
constants, copies, storage, comparisons, branches, jumps, T01 and indexed
copies. Every slot is present. The two schemas share
[encoding code](../../../crates/driver/tests/support/graph.rs).
Keep their decoders distinct where the grammars differ.

### Interface and operations

The [body exporter](../../../crates/driver/tests/borrow_export/body.rs)
resolves nominal types, generic arguments, receiver modes and signatures
through the same front end. The signature is `(&mut List, i64) -> i64`
with parameters 0 and 1. `interface.List` fixes `std.list.List[i64,std.mem.Heap]`.
`callees` maps qualified names to receiver type, result type and the
index of the parameter named by `from` or null. There is no error exit.
Local kinds are `param`, `temp` and `user`. Types are `&mut List`, `&List`,
`[]i64`, `i64`, `bool` and `?i64`.

| Additional form | Meaning |
|---|---|
| `["borrow",mode,two_phase,["deref",l]]` | Assignment rvalue taking a receiver borrow of `%l.*`. The mode is `shared` or `exclusive`. Keep the Boolean reservation flag. |
| `["call",name,arg,dest,next]` | Terminator. Pass the receiver by `["copy",l]` or `["move",l]`, write the result to local `dest` and continue at block `next`. Resolve the method through the interface. |
| `["discard",arg]` | Evaluate the operand for its use and discard the value. Here it copies the optional pop result. |
| `["return",arg,end]` | Read the operand before ending the indicated temporary. Null means no implicit cleanup, as for the constant −1. |

Keep the short-circuit join, receiver temporaries, calls and storage
markers. The signed −1 result is an ordinary success. An in-range word
may also equal −1. Only the explicit check can produce T01. An invalid
loan or unauthorized load is a safety failure.

### Compiler evidence

The [observation API](../../../crates/cfg/src/check/trace.rs) replays the
existing analyses A, B and C on the original graph. The driver enables
`ownership-trace` as a dev dependency. Normal builds omit the hooks.
The pipeline itself requests no trace. The test compares the replay's
codes, files, primary and related spans against the original pipeline.
These callers contain no tasks. No new checker or compiler command is
introduced.

[Evidence](../../../crates/driver/tests/borrow_export/evidence.rs) includes
`sha256` over compact UTF-8 JSON `[interface,body]` in emitted member
order, `decision` (`accepted` or `rejected`), `diagnostics`, `loans` and
`points`. The digest excludes evidence and locations. Check the fresh
exports and rederive the decisions even if the digest matches.

* Diagnostics give code, file, span and ordered related
  `[role,file,span]` labels. All spans in the evidence refer to the caller.
* Each loan gives its numeric ID, creation site, within-site sequence,
  root local, projection path, mode, two-phase flag, `on_local` flag
  and borrow span. `on_local` distinguishes a loan on local storage from
  one reached through a dereference. IDs are static and body-local.
* `points[b][i]` describes the state **before** the matching body row
  and the accesses checked **at** that row. It is the array
  `[slot,moves,origins,use_live,live,accesses]`.

| Field | Encoding and interpretation |
|---|---|
| `moves` | Sparse `[local,"moved" or "maybe"]` entries from analysis A for whole locals. Absent means the default Init fact. Inactive storage can have default or stale facts. Use the explicit storage markers to decide availability. |
| `origins` | Sparse `[local,set]` entries from B. Each member is `["loan",id]`, `["param",index]` or `["inner",index]`. Missing sets are empty. Even dead temporaries can retain origins. |
| `use_live` | Locals needed by a current or future use before a whole-local definition. This backward analysis includes checks. Storage markers alone are not uses. |
| `live` | C's `[loan_id,exclusive_now,witness_span]` rows. Start from use-live holders, follow their loan origins and recursively follow live loans' root origins. The span is one diagnostic witness. |
| `accesses` | Ordered `[kind,root,path,activation_or_null,conflicts,span]` rows. Kinds are `shared`, `exclusive`, `copy`, `move`, `assign`, `end`. A non-null activation is the loan being activated. Conflicts are `[loan_id,code]` before deduplication. |

Paths are `[]` or `["deref"]`. C treats a slice index as a dereference
and records a separate use of the index local. The executable body keeps
the exact operand. A check contributes to liveness but has no separate
access row in C. To find direct holders of loan `k`, intersect `use_live`
with locals whose origin set contains `["loan",k]`. Do not infer liveness
from origins alone, the presence of storage or the last diagnostic span.

## Original proof questions

Read [§§12–13](../../../docs/02-memory.md), [the checker algorithms](../../../docs/impl/checker.md),
[the first replay](../replay.md), [list borrowing](../list-borrowing.md),
[reborrowing](../list-reborrowing.md) and [dynamic bounds](../list-dynamic.md).
Start with `shared_len`, then contrast the rejected and accepted pops.

1. Import the three snapshots mechanically. Can a checker reconstruct
   receiver paths, origin flow, copied holders, moves, backward liveness
   and activation points from the bodies and signatures? Compare the
   derived facts at each site to the evidence. Explain conservative
   extras such as `Inner(0)` and facts associated with dead storage.
2. Can a shared read of the count coexist with the live shared view?
   [DynGraph.v](../DynGraph.v) projects `TestIndex` to `WriteOwner`.
   [DynStep.v](../DynStep.v) requires an idle receiver. This restriction
   excludes the compiler's shared read. Justify a compatible shared
   operation using the live loan tree. Include a suspended exclusive
   ancestor as a negative control. Distinguish use through authorized
   descendants from direct access through a suspended handle.
3. For `pop_live`, can replay independently show why %4 keeps loan 0
   live across the mutation and why activation must fail? Compare both
   conflict sites with the single reported diagnostic. A one-element
   list at index zero exposes the stale view after a hypothetical pop
   even if the allocation remains readable. Do not assume a rejected
   body is safe or has a normal result.
4. For `pop_after`, prove that the copied word carries no receiver loan,
   that the final read releases the last holder before reservation,
   and that activation is legal. For both accepted bodies, show that
   out-of-range indices return −1 without mutation. In range, return
   the original element and remove exactly the last element only in
   `pop_after`. Prove that the actual view covers the index.
5. Try retaining a live alias, removing a later use, altering `from self`,
   changing the receiver or activation, and replaying stale evidence.
   Require rejection, an explicit unsupported result or a justified
   different outcome. Include the short arm and the early return.

Assume a valid exclusive input handle, a represented list with an
initialized i64 prefix, a signed index and no interfering external steps.
State the method contracts explicitly. [List.items](../../../std/list.ingot)
returns a shared view of that prefix, `len` reads its current count, and
`pop` with exclusive authority returns none on empty or transfers the last
word and shortens the prefix. Treat these as dependency contracts until
the actual library bodies, raw slice construction and storage are related
to the model. Signatures alone establish no such behavior.

The Rust projection, phase 9 instrumentation, wire translation and
source correspondence remain trusted links to the compiler. The
checker facts are comparison targets, never proof premises. This pilot
does not cover arbitrary calls, tasks, aggregate move facts, general
control flow or the soundness of the entire Rust checker. In particular
the two baseline pop examples agree at creation and activation. They cannot
settle how to handle a competing loan that dies between those sites.

The [results](replay.md) cover these three inputs and the controls.
The [push graphs](reservation/README.md) include a nested receiver
argument and distinguish the two conflict sites. Explicit aliases and
loop back edges remain future compiler comparisons.
