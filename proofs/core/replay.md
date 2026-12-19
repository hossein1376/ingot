# Verifying the exported guarded reads

**Result.** The four typed bodies exported at `520fd39` implement
[`ReadAt.contract`](ReadAt.v) on the represented inputs below. Phase 10
deleted exactly one split bounds check and kept the combined body intact.
Both pairs preserve a defined result. This is a Level 2 result for these
bodies under a trusted projection. It establishes no general claim about
the Rust checker, source elaboration or native execution.

## Replay and identity

From the repository root with the Rust toolchain, Python 3.10+ (standard
library), Rocq 9.3.1 and its standard library on the path, run

```sh
(unset INGOT_BLESS && cargo test -p ingot-driver --test core_export && sh proofs/core/verify.sh)
```

The first test compares fresh compiler exports with committed bytes.
[`verify.sh`](verify.sh) also runs independently on the committed JSON.
It tests the decoder, generates `Imported.v` inside a new temporary directory,
copies the proof sources there, compiles them with `-q`, prints the principal
statements and assumptions in [Audit.v](Audit.v), then rechecks all modules
with `rocq check -silent -o`. A nonempty axiom report fails replay.
No checked-in generated Rocq file or previously compiled proof enters this run.

To inspect the translation, run
`python3 -B proofs/core/import_graphs.py /tmp/Imported.v`.
Only to deliberately update the JSON baseline, run
`INGOT_BLESS=1 cargo test -p ingot-driver --test core_export`, review the
diff and repeat the complete replay. Ordinary Rust builds need neither
Python nor Rocq for this work.

A clean Git archive of `500e3f0` reproduced identical Rocq data. All four
exporter tests and all four Python test groups passed. Rocq 9.3.1
rechecked 126 modules including the generated data and reported
`* Axioms: <none>`.

The [wire format](../../docs/impl/core-export.md) is `ingot.read_at.v1`
on `aarch64-macos-m4`. These are the SHA-256 fingerprints of the compact
`[interface,body]` values in emitted member order.

| Artifact | Fingerprint | T01 | Memory correspondence |
|---|---|---|---|
| [Split before](graphs/read_split.before.json) | `b8f7a83099f6aa728a56053524d3aefd9f664aed57f8bd6d8e6e53dcf9f85adb` | 1 | KeepBounds |
| [Split after](graphs/read_split.after.json) | `f257414e27a1665285783e247a3fcbe058d4079ae713c1d278abc09a94c6595a` | 0 | OmitBounds |
| [Combined before](graphs/read_at.before.json) | `b678faa594de2a79992aa20d34758b1956b2e87948aec24c155ce58ba7d61bad` | 1 | KeepBounds |
| [Combined after](graphs/read_at.after.json) | `b678faa594de2a79992aa20d34758b1956b2e87948aec24c155ce58ba7d61bad` | 1 | KeepBounds |

## What executes

[The translator](import_graphs.py) checks the closed JSON grammar, source
bytes, span tables, site numbering and pair fingerprints. It emits separate
[definitions](ExportSyntax.v) for each graph, proposed change and metadata.
The signature scopes one nominal, payload-free `.outside` with a `u8` tag.
The two ordered parameters are a shared word slice and signed index in
slots 0 and 1. The requested contract and premises stay in metadata.
Names select no execution rules. This reader restricts names to ASCII,
the target to this export, and the operations to the documented subset.
Calls, moves, writes through pointers, other checks and other comparisons
require new rules.

[ExportExec.v](ExportExec.v) interprets rows in list order, even across a
deleted slot. The frame maps live local numbers to optional tagged values.
Starting storage initializes parameters from the arguments and leaves
temporaries empty. Reads require a live initialized slot. Assignment
evaluates its operands left to right, checks the destination and replaces
its value. A return reads its operand first, ends the named live temporary
and requires an empty frame. A view value carries the entire descriptor.
A slot number has no role in resolving a pointer.

The concrete policy follows one branch. Its internal trace records block
entries, length reads, Boolean writes and tests, and actual operands before
any check or load can fail. Only an explicit check produces `Trapped site j n`.
An out-of-view indexed copy is `Stuck`, as is a failed byte load or invalid
local transition. Successful exits give `Completed (Returned v)` or
`Completed Outside`. Exceeding the block budget produces `Timeout`.

The structural policy follows both edges with separate incoming frames.
It uses dummy words for inputs and loads and continues through checks to
inspect all paths. It checks local types, initialization, storage,
successors and cleanup with the same interpreter. Validation also requires
ordered slots, the supported signature and coverage of every block. Fuel
equals the block count, so a reachable cycle fails exhaustive validation.
The proof establishes the concrete results directly by reduction on the
imported bodies. There is no general safety inference from structural success.

## Kernel-checked results

* [ExportResults.v](ExportResults.v) proves `snapshots_valid` and
  `snapshots_correct`. All four graphs validate, start at block 0, have
  seven blocks and sixteen locals, copy %1 to %14 at [6,6], start %15 at
  [6,8] and copy %0[%14] at [6,9]. Given `represents h u s xs` and `i64 i`,
  each execution equals `Completed (run xs i read_at)`, satisfies the
  contract, returns only signed words and has authorized access events.
  `snapshot_outcomes` gives both directions for failure exactly when
  `i < 0` or `lengthZ xs <= i`, and success with `v` exactly when
  `at_position xs i v`.
* [split_before_correspondence](ExportSplit.v) and
  [split_after_correspondence](ExportDeletion.v) compute the trace and
  relate the observation to `mem_run` on `read_split` in the indicated
  mode, before imposing any heap premise. The two false comparisons give
  `0 <= i < count s`. Only then can execution reach block 6. The trace
  fixes the same descriptor measured by the upper comparison and the
  original signed index at each access, including after deletion.
* [ExportProof.v](ExportProof.v) maps a memory fault to stuck and preserves
  returned words, failures and T01 operands at the sole original trap site.
  `accesses_safe` uses `element_address`, `element_load_correct` and
  `load_needs_authority` to prove nonwrapping addressing, live provenance,
  extent, permission and readable bytes for every check and load.
  `from_memory` uses [execution_refines](Slices.v) and
  [read_at_loads_valid](Elision.v) after the trace correspondence.
* [exact_change](ExportPair.v) requires matching claims, one original T01
  and one copy at the proposed sites with matching operands. It compares
  the entire transformed graph to the original or its check-filtered form
  by decidable equality. `validated_preservation` proves by induction on
  blocks and rows that an accepted pair preserves a completed result if
  every original probe records in-range operands. The proof excludes
  faults in evaluating removed operands. [split_pair](ExportDeletion.v)
  proves equality with just [6,7] deleted. `split_probe_bounds` derives
  the premise from the guard trace for arbitrary inputs. `split_validated`
  applies the simulation. `split_preserved` also follows independently
  from the two contract proofs.
* [combined_correspondence](ExportCombined.v) follows block 4 on a negative
  index and writes true without measuring the slice. Block 3 instead reads
  the length and writes the upper comparison. `combined_join` proves that
  the write to %5, the copy into %11 and the branch at [5,2] all carry
  `holds xs i outside_guard`. `combined_pair` proves full executable equality
  and retention of [6,7]. `combined_preserved` covers that actual pair only.

## Controls

[Python tests](test_import.py) exercise the trusted reader. The other
controls are Rocq examples over edits to the imported data in
[ExportExamples.v](ExportExamples.v) and [ExportCombined.v](ExportCombined.v).

| Mutation or input | Expected result and reason |
|---|---|
| Invalid JSON, duplicate fields, version, arity, reference, literal, span, slot, tag, contract or source hash | Decoder rejects malformed or unsupported data. Signed extrema translate exactly. |
| Call, `>` in place of `>=`, or another trap | Unsupported by the grammar. Equality with the length is separately exercised. |
| Bypass lower guard at −1 | T01 before, stuck after deletion. |
| Bypass upper guard at 1 on view [24] of [24,42] | T01 1 1 before, stuck after. A blind byte read yields 42. Both real graphs return outside. |
| Edit both upper guards and replay old evidence | Fingerprints fail. Even with matching structural edits, `weakened_pair` refutes the semantic premise. |
| Load index zero instead of the snapshot | Pair rejected. At 1 the edited body returns 24 instead of 42. |
| Change check index, even updating the claim | Check and load operands disagree. Alignment fails. |
| Different view slot, even initialized with an alias | Both graphs validate individually. Alignment rejects the substitution. The same backing pointer can support different counts. |
| Redirect negative edge or replace failure with success | Pair rejected. One execution faults, the other returns 0 for −1. |
| Short answer false or missing write to %5 | False traps at −1. Missing initialization fails validation and gets stuck only on that predecessor. |
| End %15 before reading it or delete its start | Invalid storage or initialization. The pair fails. |
| Replace a retained operand by an equivalent earlier copy | Individually valid and still reads 42 at 1. Exact comparison rejects the edit at the same site. |
| Cycle or denied read | Timeout or stuck respectively. Neither witnesses a contract. |

All four graphs also run at signed extrema, −1, zero, the last index,
the end and beyond, on a shorter view, an interior slice and a valid
empty sentinel from [Examples.v](Examples.v).

## Assumptions and limits

The mathematical inputs are exactly [the slice representation](README.md#what-the-caller-supplies)
and a signed index. Stability is built into the read-only semantics.
One heap and principal are closed over for the whole run, with no external
steps, allocation, revocation or writes. The environment must preserve the
descriptor, lifetime, bytes and rights. Only words or the error can escape.
The model uses 64-bit addresses, eight-byte aligned little-endian words,
a 2⁶² element limit and the existing heap and grant invariants.

The kernel checks the proofs against these definitions and the Rocq
standard library. Review of their intended meaning remains necessary.
Linking the theorem to compiler data trusts the Rust projection, JSON
serialization, Python decoder and generator, filesystem inputs and replay
toolchain. SHA-256 and byte comparisons detect stale artifacts operationally.
A checked wire decoder or a verified round trip would reduce this trust.
Source parsing, elaboration, type checking, CFG lowering and span fidelity
remain outside the proof. No compiler acceptance or optimizer soundness
hypothesis enters it. Extending Level 2 needs further body-specific proofs
or a sound general checker. Level 3 also needs source correspondence and
preservation through code generation, linking, runtime and hardware.

No exporter change was needed. The graph retains the actual index and
intervening storage start as [previously documented](../../docs/impl/core-export.md).
The retained combined check alone establishes no §31 discrepancy. Any
candidate deletion there would need separate validation.
