# Ingot Core and the verification boundary

**Design for the next compiler.** The [language specification](../README.md)
still governs the bootstrap compiler. The [Rocq experiment](../../proofs/core/README.md)
covers a read-only function, a sequential machine for loans and storage,
and a borrow checker for a restricted Core language.
This record distinguishes the direction of the redesign from the rules
already checked in those fragments.

## What a guarantee covers

**Aim for Level 2.** Check that a particular typed Core body meets a particular
contract under named assumptions. Ordinary safe code should get automatic,
local checks. Stronger claims such as an exact result, absence of traps or
termination need their own evidence. Failure to prove an optional claim gives
the optimizer no new facts.

The general safety goal is that every permitted execution respects memory,
ownership and effect obligations at every step. A return must satisfy the
postcondition for its outcome. A trap must be allowed at that site, with the
right operands and preceding effects. A proof of termination must also exclude
infinite runs and indefinite waits. The first example terminates by construction
because its control flow is a finite tree.

**Keep Level 3 possible.** Split the argument into three claims that can be
checked independently.

| Claim | Evidence today | What remains |
|---|---|---|
| Source and contract elaborate to the intended Core | Two guard forms exported from the compiler and related to the model under trusted translation | Specify elaboration and validate its relationship to the body, contract and source map |
| Core satisfies the contract | Rocq proofs for the [four exported guarded reads](../../proofs/core/replay.md), the loan machine, last uses, authorization through branches and loops, ownership and borrowing across calls, aggregates, list growth, removal, destruction and nested list views | Extend the checker proof to the full language and validate the Rust implementation |
| The linked program implements Core | Native examples and validation of one actual CFG check deletion | Validate actual passes and establish preservation through code generation, linking and runtime operations for a defined machine interface |

This split follows the questions raised by [Rattle's trust analysis](https://github.com/anthropics/rattle/blob/main/rattle/docs/THREAT_MODEL.md)
and [CompCert's semantic preservation theorem](https://compcert.org/man/manual001.html).
A statement about the executable still depends on the machine and environment
matching their models.

## What to put in Core

Give one typed body an executable meaning. Use the existing [control-flow
graph](../../crates/cfg/src/model.rs) as input to the redesign. Keep four things
distinct so that a change in an analysis or a backend need not change the
meaning of a program.

| Artifact | Contents |
|---|---|
| Body | Ordered operations, explicit places and storage lifetimes, block arguments, control flow and exits |
| Interface | Parameter modes, required resources, allowed effects and escapes, guarantees for each outcome |
| Evidence | Justifications for invariants, access rights and transformations, checked before use |
| Source map | Stable operation and trap sites mapped to source locations |

Resolve surface syntax such as short-circuit operators into explicit control
flow. Keep checked arithmetic and indexing in the reference semantics. Give
each optimization a separate preservation obligation. Erasing a check must
preserve the result, any required trap and the order of observable effects.
For the first fragment the only observations are return, typed failure and
one bounds-trap site. An invalid access violates safety. It cannot stand in
for any of those outcomes.

The loop evaluator can pause at any visit to the header. Prove safety for
every finite observation, including executions that never exit. Synchronous
calls can return, fail or pause inside a callee. External interaction
still needs transitions that expose effects and waits. Account
for all allowed choices and exclude reachable states with no defined next
step or outcome. A tool timeout says nothing about whether the program
terminates.

## What makes a read legal

The [memory model](../../proofs/core/Storage.v) and the [slice
invariant](../../proofs/core/Slices.v) separate five questions. A numeric
address alone answers none of them.

| Question | Decision in the experiment | Reason |
|---|---|---|
| Which storage lifetime is this? | Each allocation gets a fresh logical ID. Retiring it permanently removes the ID from the live map. | A later allocation at the same address must never revive an old pointer. |
| Which allocation can a pointer designate? | A pointer pairs address bits with optional provenance. Offsets wrap modulo 2⁶⁴ and keep the ID. Looking up an address alone yields no ID. | Arithmetic can produce a pointer without licensing a dereference. |
| Who can access these bytes? | Each live loan may supply one half-open byte interval. Shared loans allow reads. An exclusive loan without descendants also allows writes and excludes other loans on overlapping bytes. | A live pointer may still lack authority for some or all of a load. |
| Which borrows may a value carry? | Each origin pairs a symbolic allocation root with a loan ID. The checker unions possible origins at joins. | Loan IDs alone can coincide across allocations. |
| Which elements may this view select? | The descriptor supplies an element count in addition to the data pointer. | A sub-slice can end before both its allocation and its grant end. |

IDs and grants are logical state. The design adds no fields to the native
pointer ABI. The [sequential machine](../../proofs/core/loans.md) builds the
block's grant table from its loan tree. A principal is a loan ID local to one
allocation. The pair of IDs must travel together. A child cannot gain more
authority than its parent. A shared parent remains readable. An exclusive
parent suspends all direct access while any descendant lives. The parent can
still issue compatible siblings. Ending the last child restores access to
the current bytes, including changes made through the child.

Only the owner may free the allocation, at its base with no outstanding
loans. A revoked loan and a freed allocation stay unusable even after new
loans and address reuse. Writes require exclusive access and preserve every
represented slice held through another loan.

The [first checker theorem](../../proofs/core/borrowing.md) connects a
local's static origins to the actual handle used for each access. It covers
one owned, initialized `i64` in an otherwise arbitrary safe heap. The
checker accepts shared copies, moves exclusive handles and ends loans after
their last use. It checks both successors of each branch separately. The
evaluator reads the actual input and takes one successor. For every accepted
body and valid input the evaluator succeeds and frees the owned allocation.
The slice evaluator and this checker share the memory machine. Indexed slice
operations still need checker rules.

The [join theorem](../../proofs/core/joins.md) covers any finite number of
distinct owned words. Both arms start from the same input facts. Merge
their output facts per local, then check the shared continuation once.
A local must be initialized on every edge to be read, moved or borrowed.
Overwriting a binding requires it to be vacant on every edge. A reference
may select different allocations at run time. Each possible target must
authorize the requested access. The theorem holds for any concrete state
described by either predecessor.

The [loop theorem](../../proofs/core/loops.md) covers a loop that tests
an `i64` through a handle and can branch in its body. The checker names
live loans by root and depth within a chain. The memory model keeps the
fresh counter and actual tags. The inferred header covers entry and every
return from the body. The checker uses that same header for the guard
and exit. Given finite sets of roots and locals, bounding the depth
represented at the header makes the analysis finite. Exceeding that
bound yields no certificate. Execution can take arbitrarily many trips.

The [automatic endings proof](../../proofs/core/automatic.md) combines
backward liveness with these forward facts. A local can be needed by a
later iteration or by the exit. Each live alias keeps its entire path
to the owner. On each incoming edge, end only the loans deeper than
every potentially needed holder of that allocation. Recompute the
schedule at the stable header. Erasing the inserted endings recovers
the original program. Releasing storage still requires an explicit
`Destroy`. These open fragments can finish with outstanding owners.

The [linear checker](../../proofs/core/linear.md) closes a fragment with
success and failure exits. Each path must account for every input owner
exactly once through destruction, return to the caller or transfer to a
named recipient. A local move changes who holds the obligation. Each
branch can discharge it differently. The execution proof counts actual
allocation IDs and proves that outgoing owners are live and unborrowed.
At a loop pause, ownership can still reside in the function. A transfer
ends at the modeled handoff. The recipient's behavior needs a contract.

The [creation proof](../../proofs/core/creation.md) adds fallible
allocation of an initialized word before, inside or after a loop. Every
successful attempt creates a fresh obligation. A failed attempt leaves
the heap unchanged and can take an early exit. The header fixes which
locals owe ownership while the allocation IDs in those locals can change.
At exit the destroyed and outgoing IDs together are a permutation of the
input IDs and all IDs issued during this invocation. This includes words
allocated and freed on the same trip.

The [call rule](../../proofs/core/calls.md) composes independently
checked functions. A contract declares how many owners move in and the
ordered destinations on each permitted outcome. Each continuation gets
the owners returned to the caller followed by those the caller kept.
Transfers to named recipients stay in the outer report, including when
the continuation fails. The callee preserves every older slot outside
its arguments. This lets a caller use retained owners again.

Use a separate postcondition for promises about particular resources.
For example, the checked `submit` contract returns one owner on failure.
Its stronger proof identifies that owner as the original argument and
shows that the heap is unchanged. The caller derives its own failure
guarantee from these facts. The general call rule permits effects before
failure and supplies no automatic rollback.

The [borrowing rule](../../proofs/core/borrowed-calls.md) assigns one
disposition to each borrowed formal on success and on failure. A return
preserves the original handle for the caller. Retention names the holder
that receives it. Release revokes the tag permanently and restores the
immediate parent's access. An exclusive parent stays suspended while its
child escapes. Returning an unborrowed owner therefore requires a release
on every permitted exit from the scoped call.

The mixed example reuses `submit` with a separate shared loan. Success
transfers the item and retains the loan for the same recipient. Failure
returns both to the caller. The [aggregate proof](../../proofs/core/aggregates.md)
groups each recipient's owners and live views into one field. A move
transports the whole subtree and leaves a hole. Destroying the residual
product skips that hole, so the moved loan survives. Destroying the
field that now holds it releases the loan and frees its owned words.
The checker tracks occupied paths and active variant tags. Each exit
must account for every field, including on failure.

The [list invariant](../../proofs/core/list.md) connects each logical
element to a typed slot in a contiguous reservation. A successful
[`push_or_return`](../../std/list.ingot) appends the exact argument,
including any retained loans. In-place growth preserves the reservation
ID. Relocation moves every earlier element in order, empties the source
slots and retires only the old reservation. Failure returns the argument
with its loans and preserves the entire old representation. The caller
can consume the returned item without invalidating any earlier entry.

The [removal proof](../../proofs/core/list-removal.md) returns the selected
value with its loans. The surviving list keeps the backing allocation.
The caller can consume the returned value first or destroy the list first.
In `deinit_with` each original position supplies one callback argument,
in order. A checked callback can consume fields or transfer them onward.
The final free retires only the list's reservation after all slots are
vacant. A loan transferred by a callback remains live across that free.

The [list borrowing proof](../../proofs/core/list-borrowing.md) gives
`get`, `get_mut`, `items` and `items_mut` a loan of the whole receiver
and a projection onto one slot or the initialized prefix. Shared readers
can coexist. A writer excludes all other views and can change payloads
only within its projection. Any live view blocks removal, growth and
destruction, including when the view spans zero bytes. After release,
borrowing the same index again cannot restore the old handle.

The [reborrowing proof](../../proofs/core/list-reborrowing.md) infers
which local names can still be used on a finite control-flow graph.
Each live view protects its tag and every ancestor. Cleanup uses the
actual bindings on the incoming path and revokes dead leaves before
the next operation. An exclusive parent resumes when the last needed
descendant expires. A loop can keep an alias live across its back edge
and release the same loan on exit.

The [forward solver](../../proofs/core/list-inference.md) infers the
remaining permission invariant from the graph and the list length.
It keeps an ordered list of names, modes and view lengths for each
incoming alternative. A flag records when the entire loan tree is
known to be shared. The solver checks each distinct alternative at a
join. A loop can reborrow a slice on every trip and build an arbitrarily
deep concrete loan tree while revisiting the same finite alternative.

The [dynamic solver](../../proofs/core/list-dynamic.md) takes just the
graph. It keeps the permission summary and records whether the current
signed index is known to lie in the initialized prefix. A push preserves
that fact even when it replaces the buffer. A pop or removal discards it.
Each structural operation requires an idle receiver after last-use
cleanup. Every earlier handle then stays invalid on later iterations.
Access through a slice still checks its own current window.

The [slice proofs](../../proofs/core/slice-operations.md) separate the
partition of logical elements from the disjoint byte ranges used for
nonempty storage. A swap preserves the elements and the uniqueness of
their owners. For comparison, a readable view of initialized bytes
authorizes the leading word and common prefix whenever the corresponding
length guard succeeds. The comparison theorem assumes a stable heap and
the sign contract of the target's read-only `memcmp`. The compiler and
ABI still have to implement the [modeled operations](pipeline.md#7-code-generation-requirements).

**One deliberate restriction to review** is that converting a bare integer
to a pointer supplies no provenance. This matters for the [task runtime](../../std/sys/rt.ingot),
which reconstructs argument and result pointers from integer addresses.
Before adopting that rule, derive interior pointers from the original
allocation or specify how an external provider supplies a live identity and
the corresponding rights. The existing [raw pointer rules](../02-memory.md)
also require revocation after certain direct uses. That transition is still
open in the model.

## Targets and trusted assumptions

All [target profiles](../04-hardware.md) share the pure Core
proof across them. The byte proof uses 64-bit addresses, eight-byte aligned
`i64` loads and little-endian storage. No CPU model, ABI or page size enters
it. A change to those layout assumptions needs a new representation proof.
Target-dependent operations need a statement conditional on the target.
Start native validation on M4 macOS, then use baseline x86-64 Linux to exercise
another architecture. The Zen 4 profile needs additional instruction coverage.
Windows has its own ABI and runtime obligations.

For every claim, identify the exact body, contract, dependencies, layout,
proof checker and outstanding assumptions. For this experiment the files in
[proofs/core](../../proofs/core/README.md) fix the definitions and the Rocq
kernel checks their proofs. Reviewers still have to judge whether the
definitions express the intended language. The slice theorem assumes a valid
slice and stable access. The ownership checker assumes initialized owner
inputs. Borrowed arguments require live leaf loans on distinct allocations
disjoint from moved owners. At the outer boundary the environment must
provide the right to pass those handles and respect the holder assignments.
Aggregate operations require custody of the fields they manipulate.
The aggregate model assumes a known active variant and distinct allocation
IDs across all owned words and retained views.
The list proof assumes a correct projection from element values to
their aggregate obligations and a fixed layout. The guarded interface
checks exclusive custody before structural operations. It requires a
fresh receiver identity, a single current loan book per list and no
bypass of the guards. The automatic scheduler assumes that all holders
are local to one receiver, all successors are known, edges preserve
local names and no view escapes a return. Inference starts with an
unborrowed receiver and no view locals. The fixed-length solver uses
constant indices and endpoints. The dynamic solver takes one signed
64-bit cursor and a runtime upper endpoint. Each push requires joint
custody of the new item and the existing contents. The environment
receives removed items and unsuccessful push arguments. In-place edits
preserve every element's aggregate obligations. The list representation
checks the reservation's extent and placement. The `deinit_with` proof
requires a terminating callback whose effects are confined to the
current argument's fields and ordinary callback state. Encoding typed
elements as native bytes and validating the actual allocator remain open.
Separate proofs construct a one-word entry and a two-word witness
using allocation and stores. The bodies invoke no foreign code or scheduler.
In the allocation fragment, an arbitrary function of the current world
can decline or propose an address. Core checks each proposal against
the live heap. The proof assumes no guarantee of allocator progress.
Each linked component needs evidence that it implements its declared
contract. The composition proof discharges this requirement for checked
Core bodies and their compositions. A foreign declaration alone cannot
supply that evidence.

For a deployed program, record unproved library and foreign contracts, the
source translation and all unvalidated native stages. A successful compiler
check or an `unsafe` explanation cannot establish those contracts. A solver
can propose evidence if the checker validates the result.

## Next obligations

The [first compiler replay](../../proofs/core/replay.md) covers both
`read_at` examples before and after phase 10. The [phase 9 replay](../../proofs/core/borrowing/replay.md)
checks a shared length read and both placements of a pop relative to the
last use. The [push replay](../../proofs/core/borrowing/reservation/README.md#rocq-results)
separates reservation from activation. The [current comparison](../../proofs/core/borrowing/reservation/README.md#current-comparison)
also checks the updated evidence on all seven bodies against the delayed
policy. Reuse of one loan site across iterations remains outside this
comparison. The [checker](checker.md#51-liveness) accounts for surviving
holders when a loop reaches the site again.

Choose further obligations using examples the comparison cannot cover.

* Track aggregate paths through joins and loops, including changes to
  the active variant. Extend the call rule to shared aliases, disjoint
  subranges, recursion, calls in loop bodies and graphs with block arguments.
* Extend list inference to several independent indices and receivers.
  Track holders stored in aggregates or escaping through calls and
  returns. Relate typed slot moves and views to byte operations.
  Check replacement of owned fields through mutable views. Extend
  callback contracts to account for resources captured across invocations.

## Design references

The [Rattle acknowledgments](https://github.com/anthropics/rattle#acknowledgments)
prompted the review. [MiniRust](https://github.com/minirust/minirust)
motivates specifying a small language with explicit evaluation and memory
rules. [RustBelt](https://plv.mpi-sws.org/rustbelt/popl18/) motivates a separate
proof obligation for each unsafe implementation behind a safe interface.
The present proofs use only Rocq and its standard library.
