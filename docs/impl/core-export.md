# Typed graph export for the guarded read

The exporter records the graph before and after phase 10 for
[compiler verification](verification-plan.md). [Rocq replay](../../proofs/core/replay.md)
checks the guarded-read contract on all four bodies. The snapshots
are test artifacts. Compiler passes never read them.

## Try a fresh function

From the repository root, use the [driver example](../../crates/driver/examples/core_export.rs)
to print the pair as a JSON array in `[before, after]` order. This needs
only the compiler toolchain.

```sh
cargo run -q -p ingot-driver --example core_export -- proofs/core/read_split.ingot read_at
```

With Python 3.10+ and Rocq 9.3.1 and its standard library on the path,
run the [sample comparison](../../proofs/core/try_read.py) directly.
It calls the exporter for you and builds in a temporary directory.

```sh
python3 -B proofs/core/try_read.py proofs/core/read_split.ingot read_at
```

Try another standalone `.ingot` file and an unqualified free function
name. Use the same signature as `read_at`, a copy error enum with the
single payload-free variant `outside`, and one indexed read. The whole
package must pass analysis. The [grammar](#body) limits
which bodies can be exported. No saved graph or proof needs editing.

Rocq checks the exact graph edit, then runs both graphs and `ReadAt.run`
on `[24, 42]` at indices `-1, 0, 1, 2`. Expect `Outside`, `Returned 24`,
`Returned 42`, `Outside`. Both the split (removed T01) and combined
(retained T01) guards pass. In a copy of the split example, delete the
negative-index guard. The command fails because the graphs trap at `-1`
where the contract expects `Outside`. Unsupported inputs and failed
validation also exit nonzero. Agreement on four inputs leaves the
general contract and native execution unchecked.

## Regenerate the proved examples

From the repository root, regenerate both pairs with one command.

```sh
INGOT_BLESS=1 cargo test -p ingot-driver --test core_export
```

Run `cargo test -p ingot-driver --test core_export` without the variable
to compare bytes with the checked-in files. Both modes analyze each
source twice, compare all surviving rows after decoding the JSON,
cross-check cost spans and test unsupported and changed graphs.
Review the diff before accepting a new baseline. No Rocq
installation is needed.

| Source | Phase 8, also the input to phase 10 | Phase 10 output | T01 |
|---|---|---|---|
| [Split](../../proofs/core/read_split.ingot) | [before](../../proofs/core/graphs/read_split.before.json) | [after](../../proofs/core/graphs/read_split.after.json) | removed |
| [Combined](../../proofs/core/read_at.ingot) | [before](../../proofs/core/graphs/read_at.before.json) | [after](../../proofs/core/graphs/read_at.after.json) | retained |

After [building the compiler](../../README.md#trying-it), use `--fast`
to isolate the checked costs of `read_at`. Expect no cost rows for the split
guard and one `bounds_check` for the combined guard.

```sh
target/release/ingot cost --fast proofs/core/read_split.ingot --fn read_split.read_at --json
target/release/ingot cost --fast proofs/core/read_at.ingot --fn read_at.read_at --json
```

## Why this boundary

The [driver test](../../crates/driver/tests/core_export/main.rs) runs
`pipeline::analyze_path`, requires acceptance, selects a unique item
called `read_at` and looks up the same CFG ID in `removed_cfgs`.
Phase 9 leaves the graph intact. [Phase 10](../../crates/cfg/src/removal.rs)
clones the graphs and deletes individual statements. This makes a
small, shared [projection](../../crates/driver/tests/core_export/export.rs)
sufficient. No production IR, build dependency or pass ordering changes.

* Keep the [CFG](../../crates/cfg/src/model.rs) local and block numbers,
  statement order, explicit checks, storage markers, return cleanup
  and full index operands. The ownership checker's per-element abstraction
  loses the index. A cost row also lacks the operands and surrounding path.
* Resolve interned types and the nominal error declaration through the
  same analysis. Raw definition and type numbers are compilation-local.
  The text dump is for humans and lacks complete spans and typed constants.
* Project both graphs independently, including unreachable blocks. Run
  [structural validation](../../crates/cfg/src/validate.rs) on each.
  Require equal owner, file, interface, entry, locals, operations, edges
  and source mappings after accounting for the one possible deletion.
  Reordering blocks, inserting an operation or changing an operand fails
  this comparison. The comparison says nothing about a bug shared by both
  bodies or the safety of removing the check.
* The exporter returns an error on unsupported input. The test fails
  before writing any goldens if either pair cannot be projected.
  The restricted signature, locals and grammar below are intentional.
  Examples outside the boundary include calls, moves, mutable slices,
  other projections, deferred copies, other comparisons and checks,
  and zero or multiple original checks or loads. The exporter never
  substitutes a no-op. An expressible graph can still be ill-typed,
  stuck or divergent. Replay must check it.

## Wire format and execution

Each UTF-8 JSON object has `schema` equal to `ingot.read_at.v1`,
the driver's `target`, `phase` (`before` or `after`) and four separate
objects below. All identifiers and offsets are zero-based JSON integers.
Signed literals and enum tags are decimal strings to preserve all bits.
A decoder should reject unknown versions, duplicate fields, unknown
operations, unexpected arities and invalid references. Match the
constructor tags exactly. No evaluation order depends on JSON object order.

### Interface

`interface.function` is the qualified item name. `params` is an ordered
array of `[local,type]` entries. The arguments are a shared slice descriptor
`[]i64` and a signed `i64`, passed by value. `return` is the success type
`i64`. The type code `error` refers to `interface.error`, a qualified copy
enum with one payload-free variant, its source name, tag type and tag.
Variant ordinal zero is the first declaration, independent of tag encoding.

`contract` and `requires` are the **requested proof obligation** supplied
by this experiment. The compiler does not infer them. For
[ReadAt.i64](../../proofs/core/ReadAt.v) index `i`, assume
[Slices.represents](../../proofs/core/Slices.v) relates the heap, principal,
descriptor and logical words. `stable_slice` means the descriptor, backing
bytes, lifetime and permission to read stay valid and unchanged during
the invocation. Copies of a descriptor preserve its view, provenance and
rights. A local number identifies a slot, never a runtime allocation.

Prove total execution with no externally visible writes, escapes or traps.
[ReadAt.contract](../../proofs/core/ReadAt.v) requires the selected word
in range and typed failure `.outside` otherwise. The slice model assumes
64-bit addresses, aligned little-endian words and a count at most 2^62.
See the [caller obligations](../../proofs/core/README.md#what-the-caller-supplies).

### Body

`body.locals[l]` is `[kind,type]` with kind `param` or `temp` and type
`[]i64`, `i64`, `bool` or `error`. Start at `body.entry` with all storage
inactive and arguments available. `body.blocks[b]` lists `[slot,operation]`
rows in execution order. The final row is the only terminator. A site is
`[b,slot]` where `slot` is its original position **including the terminator**.
Execute the next array row even across a gap in slot numbers. Follow edges
by block number, carrying the actual incoming local state through joins.

| Operation | Meaning |
|---|---|
| `["start",l]` | Begin inactive storage. Initialize a parameter from its argument. A temporary starts uninitialized. |
| `["end",l]` | End active storage and discard its contents. |
| `["assign",l,r]` | Evaluate rvalue `r`, then store it in active local `l` of the same type. |
| `["check","T01",s,x]` | Read slice local `s`'s count `n` and evaluate index operand `x` to signed `j`. Continue if `0 <= j < n`. Otherwise stop with T01 at this site with operands `j,n`. |
| `["goto",b]` | Continue at block `b`. |
| `["branch",x,t,f]` | Evaluate Boolean operand `x` once and jump to `t` if true or `f` if false. |
| `["return",x,l]`, `["fail",x,l]` | Read `x` first, then end storage of `l` as part of the terminator. Exit with success or typed failure respectively. All storage must then be inactive. |

An operand is `["copy",l]` (read an initialized active local without
consuming it), `["bool",boolean]` or `["i64","decimal"]`. Evaluate
operands left to right.

| Rvalue | Meaning |
|---|---|
| `["use",x]` | Value of operand `x`. |
| `["<",x,y]`, `[">=",x,y]` | Signed i64 comparison of the two operands, producing a Boolean. |
| `["len",s]` | Signed i64 count of the view in slice local `s`. |
| `["variant","error",0]` | Construct the declared error variant. |
| `["copy_index",s,x]` | Copy one i64 from slice local `s` at index operand `x`. There is no implicit T01 here. |

The indexed copy requires a valid readable element of this view. A
missing permission or out-of-view load violates safety even if other
bytes exist in the same allocation. In a replay using `OmitBounds`,
prove the view bound separately before using the byte load. An invalid
read, uninitialized local or invalid transition must be rejected or
stuck, distinct from typed failure and from T01. Neither stuck execution
nor exhaustion of evaluator fuel can witness the contract.

### Evidence

Both files carry the same pair record. `check_site` and `check` identify
the original T01 and its exact operation. `load_site` identifies the sole
indexed copy. `decision` is `retained` or `removed`. These labels do not
assert operand equality, dominance or a proof of bounds. In particular
an edit to both graphs can preserve all site numbers and invalidate a guard.

`before_sha256` and `after_sha256` fingerprint each file's
`[interface,body]` array in compact UTF-8 JSON with emitted member order,
no whitespace or final newline. They detect stale input. Validate the
actual contents on replay. A minimal independent reader from the repo root
can locate each operation without reconstructing control flow from source.

```python
import hashlib, json, pathlib

for path in sorted(pathlib.Path("proofs/core/graphs").glob("*.json")):
    g = json.loads(path.read_bytes())
    assert g["schema"] == "ingot.read_at.v1"
    e = g["evidence"]
    data = json.dumps([g["interface"], g["body"]], separators=(",", ":"), ensure_ascii=False)
    assert hashlib.sha256(data.encode()).hexdigest() == e[g["phase"] + "_sha256"]
    ops = {(b, slot): op for b, rows in enumerate(g["body"]["blocks"]) for slot, op in rows}
    print(path, ops.get(tuple(e["check_site"])), ops[tuple(e["load_site"])])
```

### Source map

`source_map.file` is relative to the standalone source directory
(`proofs/core`). `sha256` covers the analyzed source bytes. Spans are
half-open UTF-8 byte offsets `[start,end]`. `function` is the declaration's
span. `locals[l]` gives `[name_or_null,span,declaration_span]`.
`sites[b][slot]` gives `[span,read_span_or_null]` for the original
statement or terminator. The T01 span also gives the reporting location.
Both files keep the original table, including a deleted check. Spans can
repeat and can cover a whole statement. Scope identifiers to one pair.

## Observations and replay

Both examples have seven blocks and sixteen locals. T01 at `[6,7]` checks
slice %0 and a copy of %14. The load at `[6,9]` uses the same operands.
Storage for %15 starts in between. [Pipeline §5](pipeline.md#5-the-cfg)
describes the index as unrecorded and checks as immediately adjacent to
the operation. In the actual typed graph `Projection::Index` retains the
operand and storage bookkeeping can intervene. Read those descriptions
as the checker's abstraction and execution order respectively. The
export preserves the literal sequence. No language change is proposed.

[ReadAt.lower](../../proofs/core/ReadAt.v) turns the combined guard into
nested branches. The compiler assigns %5 in blocks 3 and 4, then copies
it to %11 in block 5. The upper comparison can be skipped. Phase 10
retains T01 here and deletes it in the split form. This precision
difference alone establishes no violation of [§31](../05-tooling.md#31-cost-reports-and-guaranteed-check-removal).
Review any proposal to require reasoning across that join separately.

The [data translator](../../proofs/core/import_graphs.py) is trusted.
[Rocq](../../proofs/core/ExportResults.v) checks the bodies separately.
The [pair proof](../../proofs/core/ExportPair.v) compares every retained
operation and proves preservation given a completed original and in-range
probes. The [mutation tests](../../proofs/core/replay.md#controls) illustrate
why matching site numbers and structural equality alone are insufficient.

The source elaboration, Rust projection and native compiler remain outside
the proof. Any future claim about deleting the combined check needs its
own body pair and validation. No such optimization is enabled here.
