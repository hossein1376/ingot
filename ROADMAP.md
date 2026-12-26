# Roadmap

## Current compiler milestones

Work through the [compiler steps](COMPILER.md#steps) directly. The application
milestones below supply regression programs. Resume building new applications
after the compiler can run the corresponding language features on the M4.

| Order | Work | Evidence for completion |
|---|---|---|
| 1. B4 SIMD memory, implemented | Full, tail, unchecked and indexed accesses in [§26.3](docs/04-hardware.md#263-memory) | [Guard-page stores](conformance/simd/store.ingot), [gather and scatter](conformance/simd/gather_scatter.ingot), exact T14 and T15 diagnostics, borrow and [cost](conformance/cost/store_has_no_check.ingot) cases exercise both native builds or the relevant checker. |
| 2. B4 vector operations, implemented | [Native-width aliases](std/simd.ingot), [lane operations](conformance/simd/lanes.ingot), [shuffles](conformance/simd/shuffle.ingot), [byte lookup](conformance/simd/lookup.ingot) and [conversions](conformance/simd/vector_conversions.ingot) | Fast and optimized M4 runs cover mixed widths, constant generic indices, boundary values, saturation, NaNs and rounding. [IR tests](crates/driver/tests/codegen_ir.rs) check instruction selection. |
| 3. B5 CPU kernels, implemented | [Kernel lowering](docs/impl/kernels.md) for vectors, masks, enums, structs and nontrapping operations. | [Vector helpers](conformance/kernels/simd_vectors.ingot) and [nested records](conformance/kernels/simd_structs.ingot) run on all three CPU executors. [Guard pages](conformance/kernels/simd_guard_pages.ingot), [T16](crates/driver/tests/test_cmd.rs) and [parallel reductions](conformance/kernels/par_vector_reduce.ingot) cover empty ranges, tails and the last partial slot. |
| 4. B6 C ABI, implemented | [M4 aggregate arguments and returns](docs/impl/pipeline.md#m4-c-abi) for foreign calls, exports and callbacks. | The [driver test](crates/driver/tests/codegen_ir.rs) links separately compiled [C](crates/driver/tests/ir/c_abi.c) and [Ingot](crates/driver/tests/ir/c_abi.ingot) in fast and optimized builds. Both sides check layout and values across register, stack and indirect cases. |
| 5. B7 tooling, implemented | Reproducible M4 line tables and [optimized costs](docs/impl/tools.md#optimized-costs) for missed inlining, loop vectorization and stack frames. | [Rebuilds](crates/driver/tests/reproducible.rs) check source locations, matching UUIDs and byte identity of the executable, IR and dSYM. [CLI tests](crates/driver/tests/cli.rs) compare reports with native code and stack usage. |

B4 covers the portable operations defined in [§26.1–3](docs/04-hardware.md#26-simd).
The [builtin reference](docs/impl/pipeline.md#11-known-gaps-in-this-document)
still needs to specify integer overloads of the float math builtins and
which nontrapping scalar operations extend to vectors. Architecture-specific
instruction modules (§26.4) and chunk iterators are separate library work.

For each change, start with a small reproducer. Pair checker tests with a
native test in fast and optimized builds whenever behavior is observable.
Check diagnostics, cost reports and generated IR where the contract depends
on them. Use focused suites while iterating and the repository gate before
declaring a whole milestone complete.

Keep [R4 worker eligibility](docs/impl/pipeline.md#worker-eligibility-for-spawn)
separate from the C ABI. The next step there is bounded aggregate arguments and
results with explicit wrapper and stack accounting. Parking and work stealing
need their own scheduler invariants. Revisit the [Core proofs](proofs/core/README.md)
when a compiler change relies on a new safety or check-removal rule.

## Current platform direction

Ingot is moving towards broader hardware and operating-system support. The initial
M4 and Zen 4 profiles remain reference configurations. The compiler currently checks
all three initial profiles and builds native programs for `aarch64-macos-m4`.

The [platform specification](docs/04-hardware.md#24-targets) allows portable CPU
profiles alongside specialized ones. The implementation plan is to:

1. Define baseline feature sets for a wider range of AArch64 and x86-64 processors.
2. Expand native code generation, ABI, linking and runtime support across macOS,
   Linux and Windows combinations.
3. Validate each supported profile with conformance tests, including both native
   build pipelines, and retain target-specific optimization where available.

Exact new target names, minimum instruction sets and rollout order remain to be
determined. Metal and Vulkan support will cover compatible GPU devices.

## Parser milestone

The [JSON parser](packages/json/main.ingot) provides
three entry points. For flat arrays, `parse` reads a byte slice
and returns an owned `List[i64, A]`. The list keeps
the allocator and can outlive the input bytes. One `errdefer` releases
the partial list on syntax, range and allocation errors. Both native
pipelines run the [tests](packages/json/tests.ingot) with a tracking allocator that forces relocation
and can fail during growth. The [compiler regression](crates/driver/tests/phase11_entries.rs)
checks that instance discovery follows calls from generic standard library
code back into application methods.

For an array root, `parse_nested` builds a tree of `Value[A]`. For any
supported root, use `parse_value`. Each array owns its children.
If a later row fails to parse, each open array releases its completed
children. If a parent cannot grow, `push_or_return` gives the child back
to the parser, which releases it separately. A final `errdefer` covers
trailing bytes after the root closes.

Deleting that final cleanup exposed a hole in the [ownership checker](docs/impl/checker.md#3-analysis-a-moves-and-linear-values).
Extracting an enum from a result or tuple could lose its obligation.
The regression cases check for [leaks](conformance/ownership/nested_payload_leaked.ingot)
and [overwrites through a borrow](conformance/ownership/linear_overwritten_through_borrow.ingot).
The [positive case](conformance/ownership/nested_payload_consumed.ingot)
checks that each path can transfer or consume its payload independently.

## JSON serialization

[`stringify`](packages/json/main.ingot) borrows a
`Value[A]` and writes compact JSON into a single `Str[B]`. The result
retains only the output allocator. If growth fails, `errdefer` releases
the partial string and the caller can retry with the same tree.
The integer writer uses a 20-byte stack buffer and keeps the quotient
nonpositive so it can encode the minimum `i64`.

The tests check exact bytes and round trips, write the deepest
array the parser accepts and force every output allocation to fail in
turn on a mixed array. A separate test uses two `FixedBuf` allocators
and overwrites the tree's storage before reading the output. The
serializer and tree cleanup recurse once per container level. The parser
enforces the 64-level limit for trees built from input.

## JSON strings

`JsonString[A]` owns a private `Str[A]` so every string in a `Value`
contains valid UTF-8. `JsonString[A].from_bytes(a, bytes)` validates and
copies decoded text, including embedded zeros. `bytes()` returns a shared
view. Moving the string into a tree transfers responsibility for cleanup.

The parser decodes JSON escapes, including pairs of UTF-16 surrogates.
Malformed UTF-8 and escape syntax report the offending byte, or the input
length at EOF. A lone low surrogate points to its backslash. After a high
surrogate, a second Unicode escape outside the low-surrogate range points
to the second backslash. Serialization escapes quotes, backslashes and
control bytes below 0x20. It writes other characters directly as UTF-8.

The string reader exposed two errors in control-flow lowering. An
[unconditional loop](crates/driver/tests/ir/terminal_loop.ingot) reaches
its exit only through a `break` targeting that loop. An
[`else` arm](crates/driver/tests/ir/match_else.ingot) always runs if no
earlier pattern matches. Omitting that arm also hid
[unconsumed values](conformance/ownership/match_else.ingot) and
[borrow conflicts](conformance/borrows/match_else.ingot) from the checker.

## JSON objects, booleans and null

`parse_value` and the formatter accept a single value, including a scalar
at the root. Arrays and objects together may nest 64 levels deep.
`.boolean` holds a `bool`, and `.null` has no payload.

An object owns a `List[Member[A], A]`. Each member owns a decoded
`JsonString[A]` key and a `Value[A]`. Keeping a list preserves order and
duplicate names, even when different escape sequences decode to the same
key. Serialization emits every member in that order.

While reading a member, `errdefer` releases the key if the colon is
missing or parsing the value fails. If the list cannot grow,
`push_or_return` returns the completed member so the caller can release
both fields. The object releases the members already inserted. The
[object test](packages/json/tests.ingot) forces each
allocation to fail in turn, including growth after a nested value is
complete.

Taking a value out of a borrowed member exposed missing native support
for [`@replace`](crates/driver/tests/ir/replace.ingot). With
`let old = @replace(&mut member.value, .null);`, the caller owns the old
subtree and can release the object independently. The compiler checks
and saves the destination before evaluating the replacement. A failure
during that evaluation leaves the member intact. The
[borrow tests](crates/driver/tests/ownership_loans.rs) check that callers
can reuse a mutable reference and that a shared borrow of a containing
value blocks exclusive access through its fields.

## JSON floating-point numbers

The [tree parser](packages/json/main.ingot) reads the
whole number before choosing a type. Plain integers must fit `i64`. A
decimal point or exponent selects a finite binary64 value, even when the
integer part alone would overflow. Integer overflow points to the first
overflowing digit. Float overflow points to the start of the token,
including its sign. The flat integer parser still rejects both fractions
and exponents.

`JsonFloat` keeps its `f64` private. Its checked constructor excludes NaN
and infinities, so `stringify` still only needs to report allocation
failures. Both conversions use fixed-size integer buffers in Ingot.
The parser retains up to 768 significant decimal digits, enough to express
every midpoint between adjacent binary64 values. It records whether any
discarded digit was nonzero to distinguish an exact tie from a value
just above it. It rounds once to nearest, breaking ties toward even,
including at the boundary between zero and the smallest subnormal.

The writer finds the shortest sequence of significant digits that rounds
back to the same bits. It uses fixed notation for decimal exponents
from −4 through 15 and lowercase `e` elsewhere. It keeps a decimal point
or exponent so the next parse preserves the float tag, including for
`1.0` and `-0.0`.

## Standard output and the JSON CLI

The [JSON formatter](examples/jsonfmt/main.ingot) processes
one document per invocation. It releases the tree after serialization and
keeps the output string alive until `@format(env.stdout, "{}\n", text.bytes())`
finishes. Parse errors report zero-based byte offsets on standard error.
The [CLI tests](crates/driver/tests/cli.rs) check both streams, exit
status and broken pipes in both native builds.

The [writer](std/io.ingot) and [native formatting](crates/codegen/src/format.rs)
support synchronous output. The compiler evaluates arguments once before
writing and passes each fragment's status to the next runtime call.
The first failure stops output. A [formatting test](crates/driver/tests/test_cmd.rs)
checks separate streams inside a test executable as well.

## Standard input and buffered reading

`jsonfmt` and `jsonfmt -` read a pipe or redirected file through EOF.
A literal argument supplies one document.
The [reader](docs/std/plan.md#standard-input) borrows a mutable byte slice.
It returns the number of bytes read, which can be smaller than the buffer.
The [runtime tests](crates/driver/tests/test_cmd.rs) exercise interrupted
reads, short reads, EOF and read errors in both native builds.

`parse_input` reuses an 8 KiB array and appends each filled prefix to
`List[u8, Heap]`. Buffering the whole document lets the existing parser
handle tokens split across reads and report offsets from the start of
the input. Memory use grows with document size. The tree owns the parsed
values, so the list is released before serialization. Read failures exit
with status 6, including after a valid prefix. The CLI writes to standard
output only after it has read, parsed and serialized the entire document.

## Phase 3. Library extraction

The [JSON library](packages/json/README.md) depends only on `std`.
It owns the grammar, tree representation, JSON escapes and document
offsets. [`std.text`](docs/std/text.md) handles UTF-8 validation, scalar
encoding and decimal conversions independently of JSON. The
[formatter](examples/jsonfmt/ingot.toml) imports the library by path
and owns all stream handling and exit codes.

The seven former self-checks now run with `ingot test packages/json`.
The [external client](conformance/programs/json_client/main.ingot)
instantiates the parser and serializer with different allocators and
retries after an allocation failure. The [visibility checks](conformance/packages/reject_json_representation/main.ingot)
protect the private representations of finite numbers and UTF-8 strings.

## Phase 4. Compiler hardening

The [external JSON client](conformance/programs/json_client/main.ingot)
now swaps owned trees before retrying a failed serialization. The compiler
checks both addresses once, rejects overlapping loans and transfers the
ownership obligations with the values. The [slot tests](crates/driver/tests/ir/replace.ingot)
exercise indexed operands, evaluation order and bounds traps.

The [integer](conformance/arith/nontrapping_builtins.ingot) and
[floating-point](conformance/simd/float_scalar_math.ingot) regressions compare
constant evaluation with both native pipelines. The
[unchecked cases](conformance/unsafe/unchecked_arithmetic.ingot) use valid
inputs inside `unsafe` and compare against checked results.

The [formatting tests](crates/driver/tests/test_cmd.rs) check a separate
package's view of private fields, exact output on both streams, float
errors in `main` and tests, and a short write that fails inside an array.
The [library plan](docs/std/plan.md#standard-output-and-formatting)
tracks remaining differences between accepted formats and native support.
SIMD and kernel dispatch remain separate back-end milestones.

## `linefreq` phase 1. Hashing

The next independent application counts identical lines read from stdin.
It needs to look up a borrowed input slice and copy it only on the first
occurrence. [`std.hash`](docs/std/hash.md) gives `[]u8` and `Str[A]` the
same length-prefixed encoding, independent of storage location.

The [byte-key client](crates/driver/tests/data/hash_client/main.ingot)
uses a separate package for generic and dynamic calls. Its
[driver test](crates/driver/tests/hash.rs) checks both native pipelines
against independently computed hashes, including a custom implementation
inside an array of optionals.

## `linefreq` phase 2. Scalar hash table

The [`linefreq` package](packages/linefreq/README.md) counts exact byte
keys. A dense list owns the keys in first-seen order. A separate index uses
linear probing and checks key equality after a hash match. A hit increments
the count without allocating, even at the growth threshold. On a miss,
the table copies the input so the caller can immediately reuse its buffer.

The [allocator tests](packages/linefreq/tests.ingot) inject failures into
the first insert, later inserts and growth, check the old contents, retry, and
account for every allocation at destruction. An [external client](conformance/programs/linefreq_client/main.ingot)
exercises wraparound and growth. The [borrow checks](conformance/packages/reject_linefreq_borrow/main.ingot)
reject mutation and destruction while an entry key is still in use.

## `linefreq` phase 3. Streaming lines

[`count_lines`](packages/linefreq/README.md#streaming-lines) reads through
EOF and returns an owned table. LF is the only separator. A complete line
within a read goes straight to `increment`. Lines spanning reads share
one scratch list. On a read or counting error the library releases both
the list and the partial table.

The [package tests](packages/linefreq/tests.ingot) vary read sizes and
inject failures during growth and at EOF. A [separate client](crates/driver/tests/data/linefreq_stream/main.ingot)
checks real streams under a fixed allocation budget.

## `linefreq` phase 4. Standalone CLI

The [executable](examples/linefreq/main.ingot) imports the counting
library by path. It accepts stdin by default or with `-`, then prints
the completed table in first-seen order. The [CLI contract](packages/linefreq/README.md#command-line-use)
defines the byte format and exit statuses.

The [driver tests](crates/driver/tests/cli.rs) exercise both native
pipelines with binary keys, a long line, redirected input, invalid
arguments and failed streams. The CLI's own test checks the diagnostics
for count overflow and allocation failure.

## `pcmstat` phase 1. Scalar audio analysis

The [scalar analyzer](packages/pcmstat/README.md) reads mono signed 16-bit
little-endian samples through EOF. It counts samples and rail hits and
computes normalized peak and RMS. Exact integer accumulation keeps the
result independent of short reads and gives future SIMD code a reference.
The two-byte loop guard lets the compiler remove both sample bounds checks.

The [driver test](crates/driver/tests/cli.rs) compares both native builds
with an independent Rust implementation. It covers the full sample range
and a stream whose sum of squares crosses 2⁵³, where adding individual
unit squares to a floating-point total would lose them.

## `pcmstat` phase 2. Native SIMD foundations

The [M4 back end](crates/codegen/src/simd.rs) lowers fixed-width vectors,
full-width loads, splats, constant lane reads, comparisons, mask logic
and the five mask queries. The [native example](conformance/simd/vector_values.ingot)
counts both PCM rails in blocks of eight signed samples. At this stage
the streaming library still used the scalar implementation.

The compiler exposes `@lanes` as a constant to the existing bounds analysis.
The [cost case](conformance/cost/load_has_no_check.ingot) keeps a check for
a load wider than the loop guard. [Driver tests](crates/driver/tests/test_cmd.rs)
verify T14 diagnostics at both signed index limits. A load takes its
slice before evaluating the index. A [conflicting write](conformance/simd/load_borrow.ingot)
through a mutable slice during that evaluation fails borrow checking.
The type checker rejects `@bits` conversions that could construct
invalid mask bytes. The parser accepts parenthesized mask expressions
and direct slice arguments to `@store`, `@store_tail` and `@scatter`.
Those writes still need native code generation.

## `pcmstat` phase 3. SIMD arithmetic and streaming analysis

The M4 back end lowers [vector arithmetic and reductions](conformance/simd/arithmetic.ingot),
lossless lane widening and [masked tail loads](conformance/simd/load_tail.ingot).
The [dot product](conformance/simd/dot.ingot) runs in both build modes.
Floating-point sums follow the halving order in §26.2. A tail load at
the end of a slice returns zero in every lane without reading memory.

The [streaming analyzer](packages/pcmstat/main.ingot) processes eight
samples at a time. It widens before squaring and accumulates in 64-bit
lanes, preserving the exact sum across reads. [Ingot tests](packages/pcmstat/tests.ingot)
compare all eight tail lengths and short read widths with a scalar
reference. The [native client test](crates/driver/tests/cli.rs) compares
the output bits with a `u128` reference across full buffers and rounding
boundaries.

## `pcmstat` phase 4. Standalone CLI and benchmark

The [executable](examples/pcmstat/main.ingot) reads stdin through the
public analyzer. Once analysis succeeds it prints one line with the
sample count, peak, RMS and rail hits. The [driver tests](crates/driver/tests/cli.rs)
check both build modes, including a partial final vector, an incomplete
sample after a full buffer, invalid arguments and failed streams.

The [benchmark](scripts/bench_pcmstat.py) builds the same CLI with the
scalar library from `2d97b4c` and the current SIMD library. On an Apple
M4 Pro the median paired speedup on 128 MiB inputs was about 2.5× for
mixed PCM and silence, including process startup, cached file reads and output.
The [measurements and instructions](packages/pcmstat/README.md#benchmark)
record the input sizes and both runs.

## `pgmblur` phase 1. Scalar image processing

The [scalar filter](packages/pgmblur/README.md) reads and writes one
binary P5 image. It computes a 3×3 blur in two passes, replicates the
edges and rounds once. Three horizontal sum rows rotate as the image
advances. A fourth row holds the input bytes and then the output bytes.
The [driver test](crates/driver/tests/cli.rs) checks both native builds
against a direct nine-sample calculation with a fixed allocation budget.

The error tests exposed a false E1003 on `.err(.read(e))`. The compiler
now moves the chosen result payload before destructuring a nested pattern,
after the guard succeeds. The [move tests](crates/driver/tests/ownership_moves.rs)
also cover intact tuples whose optional payload is known absent. Unknown
values and live siblings retain their obligations.

## `pgmblur` phase 2. Sequential kernel dispatch

Both [row kernels](packages/pgmblur/main.ingot) run on `exec.seq`.
They share a 1-2-1 helper and use `u32` samples under the existing
[kernel rules](docs/04-hardware.md#271-rules-for-a-kernel). The extra
scratch row doubles as vertical output. Working rows now request 17
bytes per column, up from 7. The [library tests](packages/pgmblur/tests.ingot)
compare the result with a scalar 3×3 calculation and check cleanup at
each of the five allocation sites.

[Native dispatch](docs/impl/kernels.md) checks the captured domain and
each slice once (T16). Only the caller pays a bounds check for accesses
at the kernel's own index. The compiler also checks that neighbor reads
use covered inputs.

## `pgmblur` phase 3. Masked SIMD dispatch

The [same row kernels](packages/pgmblur/main.ingot) now run on
`exec.simd`. Each batch handles up to four columns. Masked stores
preserve the original row sizes, so the filter still requests 17 bytes
per column. The [driver tests](crates/driver/tests/cli.rs) cover widths
1 through 9 and larger rasters. The [IR tests](crates/driver/tests/codegen_ir.rs)
check vector arithmetic and masked memory operations in both the filter
and [SAXPY](conformance/kernels/saxpy.ingot).

[The emitter](docs/impl/kernels.md#masked-batches) widens the kernel and
helper CFGs. Each lane can branch, loop, return and contribute to a
reduction independently. This milestone covered primitive scalar
values. [B5](#current-compiler-milestones) extended the representation
to aggregates and explicit vectors. The checker
now rejects constant shifts outside the lane width so these kernels
cannot trap on an invalid shift count.

## `pgmblur` phase 4. Standalone CLI and benchmark

The [CLI](examples/pgmblur/main.ingot) reads a single P5 image from
stdin and streams the result to stdout. The [library](packages/pgmblur/main.ingot)
shares the parser, five row buffers, filter weights and encoder across
ordinary scalar loops, `exec.seq` and `exec.simd`. The [driver tests](crates/driver/tests/cli.rs)
compare all modes against a direct 3×3 calculation and check error
statuses, including a failure after output has begun.

With masked accesses in every batch, `exec.seq` had the lowest median
time at all four sizes on the M4 Pro. The CLI defaults to `--seq`.
The existing `blur` API uses `exec.simd`.

## Full SIMD batches and contiguous neighbor loads

For straight-line kernels, a [batch guard](docs/impl/kernels.md#full-batches)
lets the compiler use ordinary vector loads and stores in the interior.
This includes both horizontal neighbors in `pgmblur`. The
[guard-page tests](conformance/kernels/simd_masks.ingot) cover both edges,
tails and subranges. The [reduction cases](conformance/kernels/simd_reduce.ingot)
also exercise chained saturating offsets and transitions between paths.

In [paired M4 Pro runs](packages/pgmblur/README.md#benchmark) of the same
`pgmblur --simd` source, median speedups over the old compiler ranged
from 1.41× to 1.95×. All images matched the scalar output byte for byte.

## `bytehist` phase 1. Scalar and partitioned histograms

The [library](packages/bytehist/README.md) counts arbitrary bytes in
256 `u64` bins. Multiple input positions can select the same bin, so a
shared output array would allow conflicting writes. Instead, each
`par for` iteration borrows one caller-provided histogram exclusively
and counts a consecutive slice. The caller combines the partials in
slot order. The inline scheduler runs these iterations on one thread.

The [package tests](packages/bytehist/tests.ingot) check partition
boundaries, scratch reuse and an overflow in the last bin that must
leave earlier bins unchanged. An [external client](conformance/programs/bytehist_client/main.ingot)
compares scalar counting with two unevenly partitioned calls and a
checked merge.

## `bytehist` phase 2. Read-only chunks and split iterators

The original [`count_chunked`](packages/bytehist/README.md#choosing-the-chunk-width)
built a private histogram for each input chunk and locked once per merge.
The [inline runtime](docs/std/rt.md#4-par-for) recursively divides a
[`Split`](std/par.ingot) by remaining item count and keeps the original
indices. The [custom iterator](conformance/concurrency/par_for_split.ingot)
exercises the same code with linear items.

The compiler now uses the iterator's instantiated item type for `next`,
initializes and advances the index of ordinary iterator loops, and runs
deferred cleanup on `continue` in `par for`.

## `bytehist` phase 3. Deterministic map and reduce

[`std.par.map_reduce`](docs/03-concurrency.md#191-deterministic-reductions)
splits by remaining item count and combines left and right results in a
fixed tree. [`count_chunked`](packages/bytehist/main.ingot) now combines
private histograms without a shared lock. It runs inline on one thread.

The compiler resolves `S.Item` in callback signatures during inference
and bound checking. The formatter preserves closure result clauses.
[Conformance tests](conformance/concurrency/map_reduce.ingot) distinguish
the tree from a left fold using floating-point addition. The [package tests](packages/bytehist/tests.ingot)
compare several chunk widths with independent atomic counts.

## `bytehist` phase 4. Standalone CLI and benchmark

The [CLI](examples/bytehist/main.ingot) fills 64 KiB blocks across short
stdin reads and merges each block with checked arithmetic. It writes all
256 counts after EOF. [Driver tests](crates/driver/tests/cli.rs) compare
all three modes with a Rust reference and exercise stream errors in
both native build modes.

The [benchmark](scripts/bench_bytehist.py) compares a scalar loop, eight
partitions and a fixed reduction tree over 8 KiB chunks. In [two M4 Pro
runs](packages/bytehist/README.md#benchmark), scalar had the lowest median
on both large inputs and remains the default. All three modes currently
run on one thread.

## `b64` phase 1. Scalar codec and streaming CLI

The [Base64 library](packages/base64/main.ingot) encodes and strictly
decodes caller-provided slices. The [CLI](examples/b64/main.ingot) reuses
48 KiB of raw storage and 64 KiB of encoded storage. Full blocks can
stream before EOF. A padded block waits for EOF so trailing data is
rejected even across a block boundary.

[Driver tests](crates/driver/tests/cli.rs) exercise binary data, padding,
absolute error offsets and stream failures in both native modes. The
[scalar baseline](packages/base64/README.md#benchmark) measures both
directions against independent Python output.

## `b64` phase 2. Owned blocks and bounded channels

[`std.sync.Chan`](docs/std/sync.md#6-chant-a) supports nonblocking FIFO
transfers on the inline runtime. A failed send returns ownership of the
item. Closing preserves queued items for draining. The [Rocq model](proofs/core/channel.md)
proves sequential ownership conservation, FIFO order and exact cleanup.
The native ring and locking protocol remain outside that proof.

The [block tests](examples/b64/blocks.ingot) cycle an owned allocation
through two capacity-one channels and recover completions after failed
sends. Nested enum patterns now discharge the moved payload while retaining
obligations on other paths. Native lowering uses bulk memory operations
for large buffer moves and zero initialization, avoiding stack exhaustion
in fast builds.

## `b64` phase 3. Parking and blocking channels

The [single-worker scheduler](docs/std/sched.md#single-worker-parking)
parks tasks on channels, contended mutexes, joins and scope exit.
The native driver links the [M4 stack switch](std/sys/switch.s) from
the standard library manifest when the switch is reachable. A root
task can block without a `scope`. T13 lists the parked tasks and their
wait reasons when no runnable task remains. A `never` call in a `catch`
handler now terminates its control-flow path.

The [Base64 worker](examples/b64/blocks.ingot) stays alive for repeated
full-block encode and decode jobs on two capacity-one channels.
The [cancellation test](conformance/concurrency/channel_cancel.ingot)
checks a sender woken before cancellation and a still-parked receiver.
The [Rocq model](proofs/core/channel.md#blocking-calls-on-a-single-worker)
accounts for pending sends through wake, retry and cancellation. It
assumes atomic attempts and makes no progress guarantee.

## `b64` phase 4. Streaming CLI and benchmark

The [CLI](examples/b64/main.ingot) accepts `--pipeline` for encoding and
decoding. The main task keeps the synchronous streams and sends two
owned chunks per block to one [codec worker](examples/b64/blocks.ingot).
Both results are checked before the first write. A full unpadded block
reaches stdout before the next read. The [driver tests](crates/driver/tests/cli.rs)
check this with stdin held open and exercise errors on both sides of the
chunk boundary, broken pipes and shutdown.

Keep scalar as the default. In three [paired benchmark runs](packages/base64/README.md#benchmark)
on the M4 Pro, the pipeline took 6–12% longer to encode 32 MiB and 11–12%
longer to decode. The single worker runs the stages serially. Revisit the
comparison when the runtime can overlap work.

## `igrep` phase 1. Read-only files

[`std.fs`](docs/std/fs.md) opens a byte path through `env.fs` and returns
a linear file. The [native client](crates/driver/tests/data/fs_read/main.ingot)
reads from the file and its borrowed `std.io.Reader` at the same position.
The [driver tests](crates/driver/tests/test_cmd.rs) check the temporary
directory boundary, interrupted opens and failed closes.

On M4, `openat` and `fcntl` use the C variadic calling convention. Native
calls now preserve the fixed parameter types and pass each additional
[promoted argument](conformance/decls/variadic_scalars.ingot) to LLVM.
An opened file stays separate from stdin, stdout and stderr even if
one of those descriptors was closed.

## `igrep` phase 2. Buffered lines

[`std.io.LineReader`](docs/std/plan.md#buffered-line-reading) takes
`&Reader` and an explicit allocator. Each call borrows one line from
an 8 KiB input buffer or reusable storage for a line spanning reads.
The [same loop](crates/driver/tests/data/line_reader/main.ingot) handles
files and stdin. It preserves arbitrary bytes and removes only LF.

[Native tests](crates/driver/tests/cli.rs) compare both sources and check
that complete lines arrive before pipe EOF. [Injected failures](crates/driver/tests/test_cmd.rs)
exercise retries on the same line. The [borrow checks](conformance/borrows/line_reader_advance.ingot)
reject advancing with a live alias and resetting a borrowed allocator.

## `igrep` phase 3. Fixed-string matching and standalone CLI

The [library](packages/igrep/README.md#using-the-library) builds one
Knuth–Morris–Pratt prefix table per pattern. Search borrows each line,
calls a visitor once per matching line and returns a checked count.
The [CLI](examples/igrep/main.ingot) accepts stdin and named files in
order, including `-n` for line numbers and `-c` for counts. It continues
after a failed input and stops on stdout failure.

[Matcher tests](packages/igrep/tests.ingot) compare 32,193 pattern and
line pairs with a direct search. [Native CLI tests](crates/driver/tests/cli.rs)
check output before EOF and across buffer boundaries. [Injected failures](crates/driver/tests/test_cmd.rs)
check that a late read or close error suppresses the count for that input.

## `igrep` phase 4. Directory traversal

[`Fs.open_node`](docs/std/fs.md#directory-traversal) returns a regular
file, a linear directory or a marker for a skipped entry. Each name
borrows the directory cursor. [`igrep -r`](packages/igrep/README.md#recursive-search)
copies names into a [stack of owned paths](examples/igrep/paths.ingot)
and visits siblings in byte order, keeping the root open across the walk.
Tests cover [entry lifetimes](conformance/borrows/directory_entry.ingot),
symlink cycles, rooted lookups and directory read and close failures.

The [benchmark](packages/igrep/README.md#traversal-benchmark) compares
recursive search with supplying every file to the same executable. The
extra work was most visible on trees with many small files.

## `hexview` phase 1. Native field widths

The checker and native back end use one [format-string parser](crates/sema/src/format.rs)
for `@format` and `@debug`. A row can use `{:08x}` for its byte offset and
`{:<32x}` for up to 16 bytes of hex digits with spaces after a short row.
The [runtime](docs/std/rt.md#1-core) emits padding in bounded chunks.
No allocation depends on the requested width.

The [conformance example](conformance/format/format_width.ingot) checks
alignment, negative values and minimum widths under both native pipelines.
[Driver tests](crates/driver/tests/test_cmd.rs) cover the full row, arbitrary
bytes, integer limits, evaluation order and a failed write during padding.
The [library plan](docs/std/plan.md#standard-output-and-formatting)
tracks the remaining native formats.

## `hexview` phase 2. Incremental hex rendering

The [`hexview` package](packages/hexview/README.md) borrows a writer and
one mutable row whose length sets the width. `feed` emits complete rows
as they fill. `finish` emits any short final row once. The renderer rejects
an overflowing feed before changing the row and stops after a write error.

The [external client](conformance/programs/hexview_client/main.ingot) moves
a view with pending bytes and reuses its input buffer. [Borrow checks](conformance/packages/reject_hexview_borrow/main.ingot)
keep the scratch row exclusive. [Native tests](crates/driver/tests/cli.rs)
compare output with a Rust reference across chunk boundaries, check
delivery before EOF and exercise broken pipes in both `feed` and `finish`.

## `hexview` phase 3. Buffered output

[`std.io.BufferedWriter`](docs/std/plan.md#buffered-output) borrows a
writer and a caller-supplied buffer. `write_all` and native `@format` share
the pending bytes through `&Writer`. `flush` and `finish` deliver them
through any nested buffers. After a write failure the buffer never
replays a potentially visible prefix.

The [`hexview` client](crates/driver/tests/data/hexview_stream/main.ingot)
uses the same renderer with direct and buffered output. Tests check
delivery when the buffer fills, errors delayed until `finish` and
[short writes during formatting](crates/driver/tests/test_cmd.rs).

## `hexview` phase 4. Standalone CLI and rendering benchmark

The [Ingot CLI](examples/hexview/main.ingot) streams stdin or one file
through the same incremental view in three modes. Direct and buffered
output use native formatting. The specialized default builds a whole
line in borrowed scratch before writing to the buffer. [Driver tests](crates/driver/tests/cli.rs)
compare all three against a Rust reference and check delivery before EOF.
[Injected errors](crates/driver/tests/test_cmd.rs) check file cleanup and
exit status when both streaming and closing fail.

The [benchmark](packages/hexview/README.md#rendering-benchmark) shows the
largest gain came from buffering. At 16 bytes per row, specialized rendering
improved throughput further at the same write count. At 256 bytes per row,
buffered native formatting led on the same input.

## `itee` phase 1. Writable files

[`std.fs`](docs/std/fs.md#writing) supports exclusive creation, truncation
and append. A linear `WriteFile` lends the same `&Writer` as stdout.
[Borrow checks](conformance/borrows/file_reader.ingot) prevent closing a
handle under a live writer or buffer. [Driver tests](crates/driver/tests/test_cmd.rs)
cover confined paths, interrupted open, short writes and close failure.

## `itee` phase 2. Streaming copy

[`std.io.copy`](docs/std/plan.md#stream-copy) forwards each read to a
borrowed writer using caller-owned scratch. It leaves flushing and closing
to the caller. [Scripted tests](std/io.ingot) cover short reads, empty
scratch, output failure without replay and the `u64` limit.

## `itee` phase 3. Multiple output files

The [`itee` package](packages/itee/README.md) reserves its list of linear
file handles before opening paths. Each read feeds every healthy destination.
Failed outputs close once and retain their original path index in diagnostics.
[File identity checks](docs/std/fs.md#checking-for-the-same-file) protect
regular input from truncation or self-append, including through hard links.

## `itee` phase 4. Standalone CLI and benchmark

The [CLI](examples/itee/main.ingot) duplicates stdin to stdout and named
files with truncating, append and exclusive modes. [Driver tests](crates/driver/tests/cli.rs)
cover binary streams, hard links and broken pipes. [Injected failures](crates/driver/tests/test_cmd.rs)
exercise partial writes, adjacent removals, late input errors and cleanup.

The [benchmark](packages/itee/README.md#benchmark) compares the system
`tee` with three Ingot block sizes. The 256 KiB block led across all
four output counts on cached regular files and is the CLI default.

## `isort` phase 1. Disjoint mutable slices

[`split_at_mut` and `swap`](docs/std/plan.md#mutable-slices) partition one
exclusive slice and exchange elements without copying. The checker now
reborrows mutable slices passed as value receivers, just as it does for
ordinary call arguments. [Nested splits](conformance/programs/split_at_mut.ingot)
permit reuse after the last child access. [Live aliases](conformance/borrows/split_at_mut.ingot)
still exclude the original slice. Swapping borrowed elements keeps their
referents protected without making scalar referents loan holders themselves.

## `isort` phase 2. Sequential sorting

[`std.sort`](docs/std/plan.md#sorting) orders a mutable slice in place
by `Ord` or a stateful comparator. [`Str`](docs/std/str.md#decisions)
orders bytes lexicographically. The [`igrep` directory walk](examples/igrep/paths.ingot)
uses the comparator form to sort just the newly appended paths, replacing
its private heap and spare string.

## `isort` phase 3. Owned byte lines

[`Lines[A]`](packages/isort/README.md#using-the-library) copies each
record from a borrowed reader into an owned string. Files can close
between reads. Sorting is global across inputs, and descending or
unique output leaves all records available for another write.

## `isort` phase 4. Standalone line sorter

The [CLI](examples/isort/main.ingot) sorts files and stdin together,
supports `-r` and `-u`, and checks input closes before writing.
The first benchmark found the largest gap with system `sort` on long
common prefixes. Moving the same bytes to a suffix left comparison
and allocation counts unchanged.

## Native byte-slice comparison

[Byte-slice ordering](docs/impl/pipeline.md#7-code-generation-requirements)
checks a leading four-byte word when both slices have room. A bounded
`memcmp` resolves shorter or tied prefixes. `Str` uses the built-in
slice operations for both ordering and equality. The
[paired benchmark](packages/isort/README.md#benchmark) reduced median
`isort` time on common prefixes from 19.24 ms to 5.57 ms.
The [Rocq models](proofs/core/slice-operations.md) cover the read guards,
unsigned ordering, equality, and the disjoint slices and swaps used by
the sorter.

## `ijoin` phase 1. Owning maps

[`std.map`](docs/std/map.md) keeps keys and values in a dense list and
uses a separate scalar probe index. A duplicate or failed allocation
returns both inputs. [Nested linear values](conformance/programs/map_owners.ingot)
survive growth and [live views](conformance/borrows/map_views.ingot) prevent
invalidation.

## `ijoin` phase 2. Borrowed lookup and ownership transfer

The [map](docs/std/map.md) accepts borrowed bytes for owned string keys.
Replacement returns the displaced value, and removal transfers the whole
pair and preserves survivor order. The [Rocq model](proofs/core/map.md)
covers both operations. [`linefreq`](packages/linefreq/README.md#storage-and-failure)
now uses the shared map for lookup, counting and ordered output.

## `ijoin` phase 3. Reusable streaming join

The [join library](packages/ijoin/README.md) owns the lookup keys and
their ordered lists of values. A single index can serve multiple
streaming inner or left joins after the lookup file closes. Duplicate
keys produce every matching pair in input order, then lookup order.

## `ijoin` phase 4. Standalone byte-record join

The [CLI](examples/ijoin/main.ingot) accepts files or stdin and writes
through a 64 KiB buffer. It completes and closes the lookup before
starting the streamed input. [Native tests](crates/driver/tests/cli.rs)
cover both input positions, hard links and broken pipes. [Injected
failures](crates/driver/tests/test_cmd.rs) check the output prefix and
exit status after read, allocation and close errors. The
[benchmark](packages/ijoin/README.md#benchmark) varies key length,
match rate, duplicate counts, index size and probe clustering.

## `ifollow` phase 1. Native waitable operations

Both native pipelines run direct waits and [multi-arm selection](conformance/concurrency/select_ready.ingot).
The [scheduler](docs/std/sched.md#native-selection) polls prepared
operations without replacement and commits only the first ready result.
The [test driver](crates/driver/tests/test_cmd.rs) checks replay across
the two builds, including seeds that differ only above bit 31.

## `ifollow` phase 2. Clocks and deadlines

[Waitable timers](docs/std/time.md) let one task sleep while others
run. The [scheduler](docs/std/sched.md#timers) distinguishes a real
deadline from a deadlock. Tests control time explicitly, including when
several timers compete in a `select`.

## `ifollow` phase 3. Selectable receives

[`Chan.recv`](docs/std/sched.md#selecting-on-channels) competes with
other receives and timers. One parked task has one registration for
the entire round. The [ownership test](conformance/concurrency/select_channel.ingot)
checks duplicate arms, competing queues and cancellation after a wake.
The [Rocq model](proofs/core/ChannelSelect.v) covers the first winning
poll, conservation across retries and removal of stale registrations.

## `ifollow` phase 4. Standalone log follower

The [CLI](examples/ifollow/main.ingot) follows append-only files from
byte zero. The [library](packages/ifollow/main.ingot) opens each file
in its own task, checks every source against the writer before reading
and selects between tagged data and idle expiry. Empty polls leave
the deadline alone. A four-slot queue bounds the data in transit.

The first fast build exhausted the task stack sending an 8 KiB block.
Native lowering now uses bulk operations for large aggregate fields,
construction, payload copies and indirect result handling. A [regression](conformance/concurrency/channel_large.ingot)
exercises a non-word-sized field and overlapping array assignment.
The [benchmark](packages/ifollow/README.md#benchmark) measures quiet CPU
time, append latency, throughput, shutdown and peak RSS.

## `jsonlcheck` phase 1. Task stack budgets

The [root manifest](docs/05-tooling.md#33-packages-and-builds) sets the
stack reservation for spawned tasks. The [M4 runtime](docs/std/sched.md#task-stacks)
reports T11 on a child guard fault and T12 on task allocation failure.
Tests cover recursive calls on recycled stacks and a [single frame
larger than the default reservation](conformance/concurrency/stack_exhausted.ingot).

## `jsonlcheck` phase 2. Scheduling and replay

The [single worker](docs/std/sched.md#scheduling-and-replay) offers an
explicit yield. Tests use their seed for task dispatch and a separate
stream for `select`. [Replay checks](crates/driver/tests/test_cmd.rs)
cover both native modes. The [Rocq model](proofs/core/scheduler.md)
accounts for records through wake, requeue, completion and reuse.

## `jsonlcheck` phase 3. Bounded JSON Lines validation

The [library](packages/jsonlcheck/README.md) runs scoped file tasks in
bounded batches. Workers release the tree for each line and send indexed
reports through a bounded channel. The caller delivers reports in input
order, including partial counts on file errors. [Tests](packages/jsonlcheck/tests.ingot)
exercise depth limits, scheduling, cancellation and early callback exit.

## `jsonlcheck` phase 4. Standalone validator

The [CLI](examples/jsonlcheck/main.ingot) reports counts in argument
order and identifies the first invalid line and byte in each file.
It checks regular stdout for aliases across all batches before writing.
[Driver tests](crates/driver/tests/test_cmd.rs) inject read, close,
line-buffer and tree allocation failures. The [benchmark](packages/jsonlcheck/README.md#benchmark)
compares 1, 4 and 16 jobs on a single worker and measures child stack
use separately in both native modes.

## `mandel` phase 1. Escape counts and rendering baseline

The [renderer](packages/mandel/README.md) computes raw iteration counts
using an ordinary loop and a kernel on `exec.seq` and `exec.simd`. The
caller owns the pixel buffer. [Tests](packages/mandel/tests.ingot)
compare counts across modes before applying the grayscale conversion.

An optimized 1024 × 1024 full view at 256 iterations took 91.53 ms
scalar, 90.44 ms sequential and 114.50 ms SIMD on arm64 macOS. These
are local medians of five warm renders into the same buffer, excluding
allocation, shading and output. The masked loop can spend time on
lanes whose pixels have already escaped.

## `mandel` phase 2. Kernel worker pool

The [runtime](docs/std/rt.md#41-parallel-kernel-workers) distributes
synchronous batches over a reusable group of pthreads and the caller.
[Worker tests](std/par.ingot) check actual overlap and exactly-once
execution. [Driver tests](crates/driver/tests/test_cmd.rs) inject partial
initialization failures and count joins. The [proof](proofs/core/kernel-pool.md)
covers claims, acknowledgements and reuse.

## `mandel` phase 3. Parallel CPU dispatch

[`exec.par`](docs/impl/kernels.md#parallel-dispatch) divides a checked
domain into disjoint SIMD chunks. Each callback sees the original
buffers. The caller combines scalar partials by chunk index after all
workers return. The [range proof](proofs/core/kernel-pool.md#chunk-and-lane-coverage)
connects completed chunk IDs to active lanes and partial slots. The
[renderer](packages/mandel/main.ingot) uses the same kernel on all
three CPU executors.

## `mandel` phase 4. Standalone renderer and scaling

The [CLI](examples/mandel/main.ingot) emits binary PGM, supports four
views and reports render duration separately from shading and output.
The [benchmark](packages/mandel/README.md#benchmark) checks every image
against the scalar implementation. In the initial benchmark at
2048 × 2048 and 256 iterations, four workers rendered the full view
3.81× faster than single-thread SIMD and 2.98× faster than scalar.
Single-thread SIMD trailed scalar in all six cases, including the
uniform interior.

## SIMD loop lowering

For [loops with a common exit](docs/impl/kernels.md#single-loop-with-a-common-exit),
`exec.simd` and `exec.par` run setup and final stores once per batch.
The [Rocq model](proofs/core/kernel-pool.md#delayed-loop-exits) checks
that delaying the exit preserves each lane's observable state. The
[paired benchmark](packages/mandel/README.md#effect-of-simd-loop-lowering)
measured a 2.35–2.91× SIMD speedup over the initial compiler. SIMD now
beats scalar on five of six inputs. The one-iteration exterior remains
faster on scalar.

## `nbody` phase 1. Double-buffered simulation

The [library](packages/nbody/README.md) computes two-dimensional
gravitational interactions in `f64`. Each step reads a shared frame
and writes a disjoint output frame. Both the scalar loop and `par for`
call the same ordinary function in a fixed source order. The [tests](packages/nbody/tests.ingot)
check the physical update, buffer boundaries and bitwise agreement
over multiple steps. At this stage both loops still run on the caller.

## `nbody` phase 2. Worker eligibility

After the normal `Send`, `Sync` and capture checks, the M4 compiler
[inspects the item body](docs/impl/pipeline.md#worker-eligibility-for-par-for)
and its direct callees. The [IR tests](crates/driver/tests/ir/par_for.ingot)
distinguish numeric helpers from loops that need the caller, including
a nested dispatch and a helper that yields. This phase records the
choice in IR and leaves execution on the caller.

## `nbody` phase 3. Parallel range and slice loops

Eligible `par for` loops now [share the kernel pool](docs/std/rt.md#indexed-worker-batches).
The caller waits for every chunk before reusing its captures or reading
the next frame. The [Rocq proof](proofs/core/kernel-pool.md#indexed-par-for-jobs)
connects chunk completion to disjoint, exhaustive item intervals. The
[tests](crates/driver/tests/test_cmd.rs) exercise pool reuse across
ordinary loops and kernels, startup rollback and concurrent bounds traps.

## `nbody` phase 4. Standalone simulation and scaling

The [CLI](examples/nbody/main.ingot) emits the final state as TSV and
can time simulation separately from initialization and output. The
[benchmark](packages/nbody/README.md#benchmark) compares complete output
at every worker count. For 4096 bodies over eight steps the ordinary
parallel loop ran 3.88× faster than scalar with four workers and 8.49×
faster with twelve. At 256 bodies, four workers finished fastest.

## `iwc` phase 1. Composable byte counts

The [library](packages/iwc/README.md) counts LF bytes, words and bytes
without retaining the input. Each summary carries two edge bits so a
word spanning any number of partitions counts once. The [tests](packages/iwc/tests.ingot)
compare a scalar scan, explicit `par for` partitions and a reduction
over `chunks`, including empty blocks, short tails and counter overflow.

## `iwc` phase 2. Reduction worker eligibility

The [compiler](docs/impl/pipeline.md#worker-eligibility-for-map_reduce)
classifies individual calls to `std.par.map_reduce` over read-only
chunks. It checks the mapper, combiner and direct helpers before
marking a call eligible. The [IR tests](crates/driver/tests/ir/map_reduce.ingot)
keep indirect and task-dependent calls inline even when the function
types match. This phase leaves the execution order unchanged.

## `iwc` phase 3. Deterministic parallel reductions

The [M4 runtime](docs/std/rt.md#deterministic-reduction-batches)
distributes up to 64 whole subtrees over the same workers as `par for`
and `exec.par`. After the barrier the caller combines adjacent results
to restore the exact midpoint tree. The [Rocq model](proofs/core/kernel-pool.md#deterministic-map_reduce)
checks that schedule without assuming associativity. The [native test](conformance/concurrency/map_reduce_workers.ingot)
covers odd splits, short tails, worker reuse and floating-point cancellation.

## `iwc` phase 4. Streaming CLI and scaling

The [CLI](examples/iwc/main.ingot) reads stdin or one file in 4 MiB
windows and defaults to `map_reduce`. The [benchmark](packages/iwc/README.md#benchmark)
checks every mode against independent byte counts. On 256 MiB of
text the default reduction counted 3.86× faster than scalar with four
workers and 7.05× faster with twelve. End-to-end speedups were 2.66×
and 3.48×. On 1 MiB four workers counted faster than twelve.

## `iechod` phase 1. Linear TCP handles

[`std.net`](docs/std/net.md) accepts IPv4 connections with nonblocking
operations. A listener or stream can move into one task. The [checker
cases](conformance/ownership/tcp_handles.ingot) require consumption even
on error paths. A [sequential echo program](crates/driver/tests/data/tcp_echo/main.ingot)
handles two connections on a kernel-selected loopback port.

## `iechod` phase 2. Parking for TCP readiness

[Blocking socket operations](docs/std/net.md#task-aware-operations)
park the current task on a one-shot kqueue registration. A [root-only
program](crates/driver/tests/data/tcp_root.ingot) now starts the scheduler
without a spawn. The [cancellation test](crates/driver/tests/data/tcp_park.ingot)
reuses a listener and stream after interrupted operations. The [Rocq
model](proofs/core/scheduler.md#one-shot-io-registrations) tracks tickets
through wakeup, cancellation and record reuse.

## `iechod` phase 3. Bounded concurrent sessions

The [server library](packages/iechod/README.md) transfers each stream
to one session, drains short writes before reading again and yields
after a configurable byte budget. A bounded completion channel lets
any finished peer release a slot. [Loopback tests](crates/driver/tests/tcp.rs)
exercise cancellation while the server waits for either a connection
or a free slot.

## `iechod` phase 4. Standalone TCP server and benchmark

The [CLI](examples/iechod/main.ingot) announces the bound port and
serves until an optional connection count or deadline. The count
drains accepted sessions. The deadline cancels them and joins their
tasks. [Loopback measurements](packages/iechod/README.md#benchmark)
cover binary round trips, resets, descriptor reuse and slow readers.
With 256 clients the concurrent server delivered 2.42× the sequential
throughput. A slow reader delayed a second client's probe for 108 ms
in sequential mode and 0.14 ms in concurrent mode.

## `ifetch` phase 1. Selectable task completion

[`Task.wait()`](docs/std/sched.md#selecting-on-task-completion)
borrows the handle while polling. A later join takes the result.
The [checker](docs/impl/checker.md#61-returns) tracks input loans
through preparation even when the selected output is owned. The
[echo server](examples/iechod/main.ingot) now races its service
task against a deadline and joins it on either path. It no longer
needs a completion channel for the deadline.

## `ifetch` phase 2. Outbound TCP

[`Net.connect`](docs/std/net.md#task-aware-operations) yields one linear
stream on success. A pending connection parks until writable and checks
the socket error before exposing the stream. [Scripted tests](crates/driver/tests/test_cmd.rs)
force immediate and delayed outcomes and cancel a parked connect. The
[Ingot client](crates/driver/tests/data/tcp_connect.ingot) exchanges
binary data with `iechod` and checks refusal after shutdown.

## `ifetch` phase 3. Incremental HTTP downloads

The [GET library](packages/ifetch/README.md#library) decodes length-delimited,
chunked and EOF-delimited responses. It bounds metadata and payload
separately and transfers a linear byte list only on success. The
[loopback tests](crates/driver/tests/tcp/ifetch.rs) hold framed
connections open to check that the client finishes at the message
boundary.

## `ifetch` phase 4. Standalone client and mirror benchmark

The [CLI](examples/ifetch/main.ingot) shares one deadline across a
primary download and an optional mirror. It writes the first complete
successful body, cancels pending work and joins every task. The compiler
now [initializes the result](conformance/errors/void_handlers.ingot)
when a `void` handler block in `catch` or `orelse` reaches its end.
In the [loopback benchmark](packages/ifetch/README.md#benchmark), a
mirror cut median time from 56.50 ms to 11.11 ms with a delayed primary.
For a healthy 1 MiB body, racing took 18% longer and doubled the payload
sent by the servers.

## `iserve` phase 1. Shared positional reads

A linear [`ReadAtFile`](docs/std/fs.md#positional-reads) lets scoped
tasks read independent byte offsets through shared borrows. The file
has no cursor. The checker [rejects closing it](conformance/ownership/read_at_file.ingot)
while a task still holds a borrow. The synchronous implementation
provides a baseline for measuring the cost of handing reads to workers.

## `iserve` phase 2. Task-aware positional reads

[`read_at`](docs/std/fs.md#positional-reads) posts a borrowed buffer to
a bounded [pool](docs/std/sched.md#positional-file-reads). The scheduler
continues serving sockets and timers. Cancellation stops a caller waiting
for capacity. An already submitted read keeps its loans until the worker
finishes. [Rocq](proofs/core/scheduler.md#positional-file-reads) checks
the handoff even when a completion precedes the caller parking.
`read_at_sync` retains the direct system call for comparison.

## `iserve` phase 3. A bounded HTTP file service

The [library](packages/iserve/README.md#library) serves GET and HEAD
for one preopened file. It fixes the response length at startup, streams
through a 64 KiB buffer per transfer and limits both live sessions and
request time. [Native tests](crates/driver/tests/tcp/iserve.rs) send
fragmented requests alongside a download, change file length between
requests and verify a multi-megabyte transfer with `ifetch`.

## `iserve` phase 4. Standalone HTTP server and benchmark

The [CLI](examples/iserve/main.ingot) serves one file on IPv4. It can
drain a fixed number of connections or cancel all sessions on a timer.
The [benchmark](packages/iserve/README.md#benchmark) compares sequential,
concurrent synchronous and pooled reads. With a controlled 80 ms read
stall, an unrelated HEAD took 83.04 ms in concurrent synchronous mode
and 0.41 ms with the pool. On cached bulk downloads the pool reduced
throughput by 5.4% compared with concurrent synchronous reads.

## `ipack` phase 1. Scalar block compression

The [IPK1 codec](packages/ipack/README.md#ipk1-format) compresses
independent 256 KiB blocks. Literal runs and overlapping matches share
one token stream. A block that would expand uses raw storage. A separate
[Python decoder](scripts/bench_ipack.py) checks the encoded bytes. The
[scalar baseline](packages/ipack/README.md#scalar-baseline) shows why a
pipeline must handle out-of-order results. Compression of pseudorandom
input took nearly five times as long as repeated text.

## `ipack` phase 2. Bounded positional pipeline

The [pipeline](packages/ipack/README.md#ordered-pipeline) transfers
owned buffers through a bounded channel and emits results in file order.
A [controlled test](crates/driver/tests/test_cmd/ipack.rs) holds the
first read until three later blocks finish. A four-slot window suffices
and reuses the same buffers for the next three blocks. Generic returns
now select their native calling convention after type substitution.
This fixed a crash when returning an optional aggregate in fast builds.

## `ipack` phase 3. Parallel compute tasks

[Direct numeric spawns](docs/impl/pipeline.md#worker-eligibility-for-spawn)
can use [CPU workers](docs/std/sched.md#spawn-workers). Both block
transforms qualify. The positional reader and channel coordinator
remain cooperative, as do the worker bodies in `b64` and `jsonlcheck`.
The [Rocq model](proofs/core/scheduler.md#spawn-workers) checks exclusive
routing, capacity and retirement. [Native tests](crates/driver/tests/test_cmd/task_workers.rs)
cover overlap, queue saturation, cancellation, stack limits, seeded
replay, startup rollback and concurrent traps. The next scheduler step
is parallelism for tasks that can park.

## `ipack` phase 4. Standalone CLI and worker scaling

The [CLI](packages/ipack/README.md#command-line) accepts files and
scalar stdin. Its [benchmark](packages/ipack/README.md#benchmark)
checks canonical bytes and round trips outside the timer. With 12
CPU helpers, 32 MiB mixed compression took 24.50 ms versus 124.26 ms
scalar. Peak RSS remained 14.41 MiB at 128 MiB with the same 16-job
window. Scalar mode stays the default. Decoding 32 MiB of verbatim
pseudorandom blocks took 8.17 ms scalar and 14.26 ms with 12 helpers.

## `isudoku` phase 1. Scalar search

The [solver](packages/isudoku/README.md) uses a bounded record reader,
bitmasks and an explicit backtracking stack. It distinguishes conflicting
givens, no solution, a unique solution and multiple solutions. An
[independent exact-cover implementation](scripts/bench_isudoku.py)
checked 160 records, including eight generated puzzles selected for
their higher search cost. Both builds agreed on all 81,526 visits.

## `isudoku` phase 2. Explain worker eligibility

[`ingot cost`](docs/impl/tools.md#spawn-cost-details) reports a route,
reason and cancellation polling flag per spawn site. The compiler
recognizes polling through a helper and distinguishes it from a
scheduling operation in either call order. This phase preserves the
existing execution routes.

## `isudoku` phase 3. Cancellable CPU search

[Nonparking spawns](docs/impl/pipeline.md#worker-eligibility-for-spawn)
can poll `task.canceled()` directly or through a helper. Yielding
and parking still use the dispatcher. [Rocq](proofs/core/scheduler.md#worker-cancellation)
checks flag reuse, propagation, isolation and retirement. At eight
workers [one poll per ipack block](packages/ipack/README.md#cost-of-a-cancellation-poll)
retained baseline throughput, up from 20% before this change.

[Parallel Sudoku search](packages/isudoku/README.md#parallel-search)
splits into at most 16 disjoint branches. Finding a second solution
can cancel remaining work. Every branch still reports and joins.

## `isudoku` phase 4. Streaming CLI and measurements

The [CLI](packages/isudoku/README.md#command-line) classifies one
record at a time from a file or stdin. It preserves output order
and separates work and cancellation statistics from the answers.
In the [M4 Pro benchmark](packages/isudoku/README.md#benchmark),
eight helpers ran 2.50× faster on hard unique puzzles and 3.51×
faster on hard ambiguous puzzles. They ran 1.44× faster on the
mixed stream. Empty grids took 3.78× as long because most branches
finished before cancellation. Scalar remains the default.

## Core checkpoint

The [guarded reads](proofs/core/replay.md) cover a removed and a retained
bounds check. The [current borrow comparison](proofs/core/borrowing/reservation/README.md#current-comparison)
matches all 464 points in seven acyclic callers and preserves the original
comparison. The [growing list](conformance/borrows/reservation_loop_growth.ingot)
also runs through repeated automatic receiver reservations. Compiler
tests cover that loop. The seven-body proof does not cover it.

## Baseline before the redesign

The last completed runtime milestone is **R2c** (`9b74e43`). The compiler then
made `scope` and `spawn` contextual keywords (`cd6052d`). The B4 specification
update (`afad4aa`) clarifies vector operations and traps and records LLVM
measurements. SIMD code generation was still open at that point.

The [specification](docs/README.md) defines the language. The
[compiler steps](COMPILER.md#steps) record how the bootstrap compiler was built.
The milestones below describe that architecture and its outstanding work.
Their order may change during the redesign.

The [Ingot Core design](docs/impl/core.md) records the verification goal and the
boundary between the language, the checker and native code. The first
[Rocq proofs](proofs/core/README.md) cover a guarded slice read, a
[sequential loan model](proofs/core/loans.md), [last-use checking](proofs/core/borrowing.md),
[joins across multiple allocations](proofs/core/joins.md),
[loop invariants](proofs/core/loops.md),
[automatic loan endings across iterations](proofs/core/automatic.md),
[linear ownership at exits](proofs/core/linear.md),
[dynamic allocation inside loops](proofs/core/creation.md),
[ownership across calls and failures](proofs/core/calls.md),
[borrowing contracts for each outcome](proofs/core/borrowed-calls.md),
[retained loans in aggregates](proofs/core/aggregates.md),
[list insertion, growth and failure](proofs/core/list.md),
[list removal and destruction](proofs/core/list-removal.md),
[list borrowing and invalidation](proofs/core/list-borrowing.md),
[automatic endings for nested list views](proofs/core/list-reborrowing.md),
[forward inference for nested list loans](proofs/core/list-inference.md)
and [dynamic list lengths and runtime indices](proofs/core/list-dynamic.md).
The bootstrap compiler still uses the pipeline described below.

### How to check the baseline

Run `scripts/verify.sh` on the M4 with Homebrew LLVM 22. At this baseline it
passes, including the standard library tests under both pipelines and the
determinism check. The [conformance suite](conformance/README.md) reports
748 passes, five known failures and no skips. All four [example programs](conformance/programs/)
run on the M4. Both the examples and `std` pass `ingot check --all-targets`.

### Open dependencies in the current architecture

| Area | What remains |
|---|---|
| SIMD and kernels | Finish the [builtin reference](docs/impl/pipeline.md#11-known-gaps-in-this-document). Evaluate gathering only the projected fields when a kernel reads part of a record. |
| Runtime (R4) | Parallel scheduling of tasks that can park and work stealing. See the [scheduler stages](docs/std/sched.md). |
| Library (R5) | Finish §35 formatting, extend task-aware file operations beyond positional reads and extend [networking](docs/std/net.md) to IPv6 and UDP. |
| Editors | Bring the [Tree-sitter grammar](editors/README.md) up to date with builtin calls and contextual `spawn`. Remaining [LSP work](LSP.md#status) includes references, rename and formatting. |

## 0. Design questions to revisit

Test the bets listed in section 13 of [docs/rationale.md](docs/rationale.md) on
paper, by writing real programs in the language as specified and checking them by hand:

1. A hash map and a JSON parser, to see whether linear cleanup is tolerable.
2. Iterator adaptors, to see whether one origin set per struct is enough.
3. A recursive-descent parser running as a task, to size task stacks.
4. An integer-heavy kernel (a hash function, a bytecode interpreter), to see whether the
   required check removals in section 31 are enough.
5. A stencil and a histogram as kernels, to see whether the kernel subset is too narrow.
6. A pipeline of tasks joined by channels, to see what the `Owned` rule and
   scope-long borrows cost.

Source the facts in section 4 of [docs/research.md](docs/research.md) on the real
machines.

## 1. First target: `aarch64-macos-m4`

Follow [docs/impl/](docs/impl/README.md). Each step is done when the conformance tests
for its area pass, and each new rule or error code gets a test before it is
implemented.

1. **Done.** Front end, in Rust: lexer, parser, modules, name resolution, JSON
   diagnostics with fix edits.
2. **Done.** Types and checking: structs, enums with payloads, `match`, `?T`, `T ! E`, tuples,
   interfaces and `impl`, generics with bounds, trapping arithmetic and the conversion
   builtins, compile-time evaluation.
3. **Done.** A control-flow-graph IR, and on it the ownership checker: moves, linear
   consumption, borrows, origins, scopes and tasks. Everything in the standard library
   depends on this.
4. **B1–B3 complete.** LLVM IR, Mach-O linking, scalar and pointer `extern` calls,
   reproducible builds, `run` and `test`.
5. **R1 complete.** The macOS layer supports `std.mem`, including `Heap`, `Vm`,
   `Arena`, `FixedBuf` and `Box`. `std.list` and `std.str` use those allocators.
   The [library plan](docs/std/plan.md) tracks the remaining modules.
6. **B4–B7 implemented on M4.** Native portable vector operations
   and [CPU kernels](docs/impl/kernels.md) work across the three executors.
   The [C ABI](docs/impl/pipeline.md#m4-c-abi) supports aggregate arguments
   and results. Both build modes emit reproducible source line tables.
   [Optimized cost reports](docs/impl/tools.md#optimized-costs) use LLVM's
   measurements.
7. **R4 in progress.** The [scheduler](docs/std/sched.md) parks tasks on
   one dispatcher. Channels, timers, `select` and cancellation can wake
   parked tasks. Parallel kernels, eligible loops and reductions share
   synchronous workers. Positional file reads and eligible compute tasks
   have separate asynchronous pools. TCP operations use kqueue on macOS.
8. **Tools.** Packages, workspaces, dependencies, `check`, `fix`, `fmt`, reports,
   cost analysis, queries and the language server work. The server implements a
   subset of the [tool protocol](docs/impl/tools.md). Open work includes
   `ingot bench` and `ingot asm`.

## 2. Initial Linux native target: `x86_64-linux-znver4`

1. x86-64 code generation with AVX-512, ELF, the System V AMD64 C ABI.
2. `sys.linux` with direct system calls, io_uring in the runtime, thread affinity.
3. **Done.** `ingot check --all-targets`.

## 3. Initial Windows native target: `x86_64-windows-znver4`

1. PE/COFF and the Microsoft x64 C ABI. Code generation is shared with the Linux target.
2. `sys.windows`: `kernel32`/`ntdll` imports, UTF-16 conversion at the boundary.
3. Runtime: stack switching that follows the Windows rules, I/O completion ports.

## 4. Kernels and the GPU

1. Kernel IR, and `exec.seq`, `exec.simd`, `exec.par` on all targets.
2. Metal backend for compatible macOS devices, starting with the M4 reference machine.
3. Vulkan backend for compatible Linux and Windows devices, starting with the RTX 4070
   reference configuration.

## 5. Later

The original plan calls for `ingot build --profile` and an `ingot profile`
report for the author, then profile-guided optimization, under the
constraints in section 10 of [docs/impl/pipeline.md](docs/impl/pipeline.md).
Post-link layout optimization only if a measured program shows the need.

See [docs/later.md](docs/later.md) for features deferred past v1 and the
reasons for deferring them. Self-hosting the compiler is a longer-term goal.
