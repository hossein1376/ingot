# Standard library guide

## Implemented in the bootstrap compiler

Use this table to find the [source](../../std/) and available APIs.
The [module notes](#module-notes) also cover proposals. Check the implementation
before relying on a proposed type or operation. See [the runtime boundary](rt.md)
for the compiler's entry points and [the scheduler](sched.md) for blocking behavior.

| Module | Available in the bootstrap compiler |
|---|---|
| [core](../../std/core.ingot) | Slice iteration, shared reborrowing, [disjoint mutable halves and element swaps](#mutable-slices), option `take` |
| [mem](../../std/mem.ingot) | `Heap`, `Vm`, `Arena`, `FixedBuf`, `Box`, `copy`, `fill` and `eq` |
| [list](../../std/list.ingot) and [str](../../std/str.ingot) | Allocator-backed `List` and `Str` |
| [sort](../../std/sort.ingot) | [In-place unstable sorting](#sorting) with `Ord` or a comparator |
| [text](text.md) | UTF-8 validation and scalar encoding, decimal conversion for `i64` and finite `f64` |
| [hash](hash.md) | Allocation-free 64-bit hashing, byte keys and native structural `Hash` methods |
| [map](map.md) | Scalar open addressing, linear keys and values, fallible insertion and borrowed lookup |
| [sync](../../std/sync.ingot) | `Cell`, `Atomic`, `Mutex`, `Guard`, [channels](sync.md#6-chant-a) and [selectable receives](sched.md#selecting-on-channels) |
| [task](../../std/task.ingot) | `Scope`, cancellation, [`Task.wait`](sched.md#selecting-on-task-completion) and `Task.join` on the dispatcher, optional [CPU helpers](sched.md#spawn-workers) |
| [par](../../std/par.ingot) | `Split`, [`chunks` and `chunks_mut`](../03-concurrency.md#19-par-for), [`zip`](../03-concurrency.md#193-pairing-iterators), [`enumerate`](../03-concurrency.md#194-numbering-remaining-items), [`for_each`](../03-concurrency.md#192-visiting-each-item), [`try_each`](../03-concurrency.md#195-fallible-traversal), deterministic `map_reduce` and [`sort` and `sort_by`](../03-concurrency.md#196-sorting-mutable-slices) |
| [simd](../../std/simd.ingot) and [exec](../../std/exec.ingot) | Native-width aliases and [CPU kernel executors](../impl/kernels.md) |
| [fmt](../../std/fmt.ingot) | [Checked format strings](#standard-output-and-formatting), structural output and user-defined printers |
| [io](../../std/io.ingot) | [Task-aware streams](sched.md#file-and-stream-io), [copying](#stream-copy), [buffered line reading](#buffered-line-reading) and [buffered output](#buffered-output) |
| [fs](fs.md) | Byte paths, [entry metadata](fs.md#inspecting-an-entry), linear files and directories, [shared positional reads](fs.md#positional-reads), borrowed readers, writers and entry names, isolated test roots |
| [net](net.md) | IPv4 TCP listeners and linear streams, with nonblocking and task-aware operations |
| [time](time.md) | Durations, monotonic instants, waitable timers and a manually stepped test clock |

### Mutable slices

The [slice methods](../../std/core.ingot) use the ordinary receiver and
origin rules in [section 12](../02-memory.md#12-borrows). After checking the
split point `m` against length `n`, the left half maps index `i` to `i`,
and the right maps `j` to `m + j`. These ranges partition the original
logical elements, including for zero-sized types. For nonzero stride the
two byte ranges are disjoint and retain the original allocation. An empty
tail uses the original aligned pointer to avoid a wrapping one-past
address. Its address is unspecified.

The only raw construction is in `split_at_mut`. For distinct indices,
`swap` splits at the larger index and uses `@swap` between the smaller
index in the left half and element zero of the right half. This keeps
the checker's conservative rule for two indices of the same slice.

### Sorting

`std.sort.unstable(xs)` orders a mutable slice by `Ord`.
`std.sort.unstable_by(xs, compare)` accepts a `FnMut(&T, &T) -> Ordering`.
Use a consistent total order. Equal elements can change their relative
order. The comparator may keep state, for example to count comparisons.
The [directory walk](../../examples/igrep/paths.ingot) reverses the
arguments to the comparison so that popping from the stack yields the
smallest [byte string](str.md#decisions) first.

Both functions use an in-place heapsort. Building a max-heap and
repeatedly moving the root to the end takes O(n log n) comparisons in
the worst case and constant auxiliary space. Comparisons borrow the
elements. Every exchange uses `swap`, so linear elements can be sorted
without a spare value, allocation, `Copy` or `Discard`.

### Standard input

`env.stdin` gives the current task a `&std.io.Reader`. The runtime owns
the reader and initializes it for standard input. Only `std` can construct
one. Like a writer, a reader is neither `Send` nor `Sync`.

`reader.read(buf)` takes a `[]mut u8` and returns `i64 ! ReadErr`. It
borrows the buffer only for the call. An empty buffer returns zero
immediately. With peers present, a read [parks the caller](sched.md#file-and-stream-io).
Interrupted reads are retried. Other system errors produce `.failed`.
After `.canceled`, the stream may have advanced and the buffer may
contain an unknown number of new bytes.

Use a nonempty buffer in a loop. Stop at zero and process only
`buf[..n]` after each positive count, even when `n` is smaller than the
buffer length. A read can end in the middle of a UTF-8 sequence. The
[JSON formatter](../../examples/jsonfmt/main.ingot) appends
each prefix to an explicitly allocated byte list and parses once at EOF.

### Stream copy

`std.io.copy(input: &Reader, output: &Writer, scratch: []mut u8) -> u64 ! CopyErr`
borrows both streams and uses only caller-provided storage. Each positive
read goes to `output.write_all` before the next read. Short reads continue
until EOF. The result counts bytes accepted by the writer. The caller still
owns the streams and must finish any buffered writer and close files.
Choose independent streams so that output cannot extend the input.

| `CopyErr` | Effect |
|---|---|
| `.empty_scratch` | Reject an empty slice before either stream is touched. |
| `.read(error)` | Stop on read failure. Previously written chunks stay written. |
| `.write(error)` | A prefix of the last chunk may have reached the destination. The input has advanced by the whole chunk. No replay or further reads. |
| `.overflow` | The count would exceed `u64`. Stop after reading the offending chunk and before writing it. |

### Buffered line reading

Pass `env.stdin` or [`file.reader()`](fs.md#reading) to the same function.
This example writes one length per line in bytes, excluding the LF.

```ingot
import std.io.LineErr;
import std.io.LineReader;
import std.io.Reader;
import std.io.WriteErr;
import std.io.Writer;
import std.mem.Allocator;

enum ReportErr { input: from LineErr, output: from WriteErr }

fn lengths[A: Allocator](input: &Reader, out: &Writer, a: A) -> void ! ReportErr {
    var lines = LineReader[A].init(input, a);
    defer { lines.deinit(); }
    loop {
        let bytes = try lines.next() orelse { return; };
        try @format(out, "{}\n", bytes.len);
    }
}
```

`next()` returns `?[]u8 ! LineErr from self`. Each LF ends a line,
including an empty one. CR, NUL and non-UTF-8 bytes are data. At EOF
a nonempty suffix is returned once. Further calls return `.none` without
reading the stream again. For example, `"a\r\n\nb"` yields `"a\r"`, `""`,
`"b"`, then `.none`.

The reader holds an 8 KiB buffer. Lines ending within one read borrow
that buffer directly. A line split across reads, including a final suffix
waiting for EOF, uses a reusable [`Str`](str.md) with the supplied allocator.
Finish using the slice before calling `next` again or moving the reader.
Copy the bytes if they must outlive that borrow.

`LineErr.read(.failed)` and `LineErr.alloc(e)` leave the unfinished line
available for retry. Calling `next` in an already canceled scope returns
`.read(.canceled)` without consuming buffered input. If cancellation
interrupts a refill, the underlying position may have advanced. Later
calls keep returning `.read(.canceled)` to avoid joining fragments of
different lines. Avoid interleaving reads through another handle to the
same stream because the wrapper reads ahead.

`LineReader` is linear. `deinit()` releases its storage and discards any
unread buffered bytes. The caller still owns the underlying file and must
close it after releasing the wrapper.

### Standard output and formatting

`Env` supplies two distinct handles, `stdout` and `stderr`, each a shared
borrow of a concrete `std.io.Writer`. The runtime owns both. Safe code outside
`std` can wrap an existing stream but cannot choose a descriptor. Writers
are local to the task and writes do not retain the input slice.

`writer.write_all(bytes)` takes a `[]u8` and returns `void ! WriteErr`.
On a process stream it advances past a positive short write, retries an
interrupted call and reports `.failed` on zero progress or a system error.
Empty input succeeds without a system call. Like reads, direct writes
[park when there are peers](sched.md#file-and-stream-io). On `.failed`
or `.canceled`, retrying the whole operation can duplicate bytes already
written. See [the runtime boundary](rt.md#1-core) for the process-wide
broken-pipe policy.

The compiler checks format strings against [§35](../05-tooling.md#35-standard-library-outline).
`@format` accepts a `&std.io.Writer` and returns `void ! std.io.WriteErr`.
`@debug` writes to standard error and discards write failures. Both
evaluate their arguments once before writing. A failed write stops
output even in the middle of a nested value.

| Native format | Output |
|---|---|
| `{{`, `}}` | One literal brace |
| `{}` on integers and booleans | Decimal digits or `true` / `false` |
| `{}` on `f32` and `f64` | [Round-tripping decimal](text.md#decimal-numbers), `inf`, `-inf` or `NaN` |
| `{:.2}` on floats | Round to two decimal places with ties to even. `{:.0}` omits the point. |
| `{:08.2}` on floats | Pad with zeros after any minus sign. For example, `-1.5` prints as `-0001.50`. Nonfinite values ignore precision and use spaces. |
| `{}` on byte slices | Exact bytes at the top level, a quoted and escaped literal inside a structural value |
| `{}` on a value with an explicit `Format` implementation or an `&dyn Format` | Whatever its `format` method writes, including when nested in a structural value |
| `{}` on structs, enums, tuples, arrays, other slices, optionals and results | Structural form with `..` for fields hidden from the caller. Only the active variant prints. |
| `{}` on vectors and masks | Type name and lanes in index order, for example `i64x2.{ -1, 2 }` and `boolx2.{ true, false }` |
| `{}` on pointers, ordinary borrows, functions, closures and other dynamic borrows | Opaque [markers](../05-tooling.md#35-standard-library-outline) that keep addresses and captures private |
| `{}` on `void` | `()` |
| `{}` on `Idx` | `Idx(n)` using the signed position. [Kernel restrictions](../04-hardware.md#27-kernels) still apply. |
| `{:b}`, `{:o}`, `{:x}`, `{:X}` on integers | Magnitude in the requested base, with a leading minus for negative values |
| `{:x}`, `{:X}` on byte slices | Two lowercase or uppercase hex digits per byte |
| `{:8}`, `{:<8}`, `{:>8}` on any value | Minimum width of the complete field in output bytes. Integers and floats default to right alignment. Other types default to left alignment. |
| `{:08x}` on integers | Pad with zeros after any sign. Also works in decimal, binary, octal and uppercase hex. |
| `{:<32x}` on byte slices | Print hex digits, then spaces up to 32 bytes. A longer slice prints in full. |

Custom printers receive an exclusive borrow of a [`Formatter`](../../std/fmt.ingot).
Use `out.write(bytes)` for raw bytes and `@format(out, "{}", value)` for
checked fields. Both return `void` and leave error reporting to the
outer call. A generic printer can use `value.format(out)` with a
`T: Format` bound. A shared borrow can have its own explicit implementation.

Padding never calls a printer twice. When right-aligning a structural
or custom field, the [runtime](rt.md#1-core) may hold a prefix until
it can decide how many spaces to write. Widths through 257 always fit
inline. For wider fields, `ingot cost` flags possible temporary VM storage.

### Buffered output

`BufferedWriter.init(out, scratch)` borrows an existing `&Writer` and a
caller-provided `[]mut u8`. The scratch length sets the capacity. A zero
capacity forwards each write immediately. No heap allocation is needed.

```ingot
import std.io.BufferedWriter;
import std.io.WriteErr;
import std.io.Writer;

fn report(out: &Writer, bytes: []u8) -> void ! WriteErr {
    var scratch: [4096]u8 = @zero;
    let buffer = BufferedWriter.init(out, &mut scratch[..]);
    {
        errdefer { buffer.discard(); }
        let writer = buffer.writer();
        try writer.write_all("bytes ");
        try @format(writer, "{:08x}  {:x}\n", bytes.len, bytes);
    }
    try buffer.finish();
}
```

The inner block limits `errdefer` to operations that leave the buffer
live on failure. `finish` consumes the buffer even when its flush fails.
The caller still owns the underlying stream.

All borrows from `buffer.writer()` share the same pending bytes. A full
buffer forwards its contents to the next writer. When empty it forwards a
write at least as large as its capacity directly. A successful write
accepts every input byte, but delivery may be delayed. Newlines do not
force a flush.

| Operation | Effect |
|---|---|
| `buffer.flush()` | Deliver pending bytes through all layers to the stream. Keep the buffer open. |
| `buffer.finish()` | Flush and consume the buffer. |
| `buffer.discard()` | Consume the buffer without writing. Bytes already passed to a downstream writer stay there. |

Use `flush` before waiting for input or switching to direct output on the
same stream. `@debug` always goes directly to stderr. Flushing does not
guarantee storage durability.

If a downstream write fails, a prefix may already be visible. The buffer
records the first error, including cancellation on a nonempty write
before buffering. Later calls to `write_all`, `flush` and `finish` return
that error (`.failed` or `.canceled`) without sending any more bytes. This
includes empty writes. Consume the buffer once with `finish` or `discard`. A new
writer cannot determine how much of a failed write reached the destination.

`Writer` can now hold borrows and is a view type. A function returning a
`Writer` by value needs a `from` clause. Helpers taking `&Writer` work with
both process streams and buffered streams. See the [`hexview` example](../../packages/hexview/README.md#buffered-output).

## Module notes

**`std.time`.** The [timer API](time.md#3-clock) supports direct waits
and `select`. The [scheduler](sched.md#timers) handles deadlines,
cancellation and manually stepped test time.

**`std.sys`.** The [POSIX interface](../../std/sys/posix.ingot) selects
Darwin or glibc layouts at compile time. Stack switches are specific to
[Apple arm64](../../std/sys/switch.s) and [System V AMD64](../../std/sys/switch_linux.s).
Windows needs its own OS interface. Keep system handles, readiness
queues and completion ports behind package-private APIs.

**`std.sync`.** The [implementation](../../std/sync.ingot) includes
atomics, mutex guards and bounded channels. The [synchronization design](sync.md)
also specifies `RwLock`, `Once` and `WaitGroup`, which remain open.

**`std.fs`.** [Files and directories](fs.md) use the `Fs` capability in `Env`.
[Writable files](fs.md#writing) support exclusive creation, truncation and
append. [Metadata](fs.md#inspecting-an-entry) reports the entry kind and
regular file length. Memory mapping remains open.
The portable design keeps paths as `[]u8` and accepts `/` everywhere.
Windows will convert at the OS boundary with WTF-8.

**`std.net`.** The [TCP implementation](net.md) opens and accepts IPv4
connections through `env.net`. IPv6 and UDP remain open.

**`std.text`.** The [first conversions](text.md) work on byte slices and
caller-owned strings. The [JSON package](../../packages/json/) uses them
for strings and numbers. Native float formatting shares the finite decimal
printer. Decoding to scalar values, splitting and searching remain open.

**Owning containers.** `List[T, A]` is a growable array and `Str[A]` is a byte string.
[`Map[K, V, A]`](map.md) uses scalar probing and [`std.hash`](hash.md).
SIMD group probing is a possible optimization. Planned additions include a
key-only `Set`, a fixed ring buffer and a binary heap.
All use `std.mem` for allocation.
Every one is linear, carries its allocator, and uses `deinit` for `Discard` elements and
`deinit_with` for linear elements. The linear-argument failure shape of mem.md L2
applies to `push`, `insert` and `reserve`.

**`std.par`.** Eligible direct loops over ranges, slices, `Chunks` and
`ChunksMut` use the [native worker pool](rt.md#indexed-worker-batches).
Direct [`for_each`](../impl/pipeline.md#worker-eligibility-for-for_each) and
[`try_each`](../impl/pipeline.md#worker-eligibility-for-try_each)
calls on the two standard chunk iterators can use the same workers.
All three forms support nested [`zip`](../03-concurrency.md#193-pairing-iterators)
and [`enumerate`](../03-concurrency.md#194-numbering-remaining-items)
over shared and mutable chunks within the [worker limits](../impl/pipeline.md#worker-eligibility-for-par-for).
Other [`Split`](rt.md#4-par-for) loops run inline.
For a generic `par for`, write
[`S: Split + Send + Discard, S.Item: Send`](../01-core.md#8-generics).
For `Chunks[T]`, `T: Sync` makes both the iterator and its shared slices
safe to send. For [`ChunksMut[T]`](../../proofs/core/kernel-pool.md#mutable-chunks),
`T: Send` suffices because successive items have disjoint exclusive access.
[`map_reduce`](../03-concurrency.md#191-deterministic-reductions) works
with a generic `S` because each leaf consumes its own item. It splits by
remaining length alone. [Eligible reductions](rt.md#deterministic-reduction-batches)
over `Chunks[T]` distribute subtrees among workers and keep the same grouping.

[`try_each`](../03-concurrency.md#195-fallible-traversal) accepts a
fallible callback. Its stop signal belongs to one traversal. All admitted
callbacks finish before the caller gets the first claimed error.

[`sort` and `sort_by`](../03-concurrency.md#196-sorting-mutable-slices)
order mutable slices of `Send` elements in place. Both use three-way
introsort with [heapsort](#sorting) as the depth fallback. A custom
comparator must support shared calls. [Eligible sites](../impl/pipeline.md#worker-eligibility-for-sort)
can sort large inputs in batches of at most 64 disjoint ranges. The fixed
descriptor array uses 2 KiB on the stack, independent of element size.

Remaining work includes `sum` and `Arenas`.

**`std.simd`.** The [native-width aliases](../../std/simd.ingot) cover all
ten numeric lane types. The selected profile's `@target.simd_bits` sets
the width at compile time. For example, `@lanes(simd.F32)` is 4 on M4
and 16 on both Zen 4 profiles. Chunked iteration helpers remain open.

**`std.sort`.** [Sequential unstable sorting](#sorting) is available.
Stable sorting with scratch space and parallel sorting over `Split` remain open.

**`std.math`.** Correctly rounded elementary functions with the same bits on every
target. Needs scalar floating point and the compiler's math library; `@fma` is explicit.
It must not use a target's libm, because that would make results differ. No runtime
dependency. No language gap.

**`std.hash`.** The [bootstrap hasher](hash.md) accepts fixed-width words
and length-prefixed byte slices. A table can look up a borrowed slice
against an owned `Str` using the same hash. It must check equality on a
candidate match. [`std.map`](map.md#counting-by-borrowed-bytes) reuses
the query hash when [`linefreq`](../../packages/linefreq/README.md)
inserts a new key.
Seeded hashing remains open.

**`std.rand`.** The [module](../../std/rand.ingot) declares the `Rand`
capability. The design calls for OS entropy through `std.sys` and
reproducible pseudorandom generators with documented algorithms.

**`std.exec`, `std.gpu`.** `exec.seq`, `exec.simd`, `exec.par` are the CPU executors;
`gpu.Device`, `Queue`, `Buffer`, `Grid` are the GPU side. The M4 backend
implements [CPU kernels](../impl/kernels.md) with `rt.kernel_chunks` for
`exec.par`. GPU support needs `std.sys` for Metal/Vulkan and
`std.mem` for buffers. The GPU API is the least mature part of the specification;
`f64` is excluded from Metal, `view` exists only under `when @target.gpu_unified`, and
grid kernels are reserved and must not be accepted. GPU emitters remain
a pipeline gap (pipeline §11).

**`std.linalg`.** Dense vectors and matrices, `matmul` with target-specific optimizations such as SME on M4 and AVX-512
on Zen 4. Needs `std.simd`, `std.exec`, `std.gpu` and `std.math`; it is the first
consumer of `arch.aarch64.sme`. No language gap beyond the SIMD and kernel gaps.

**`arch.aarch64`, `arch.x86_64`.** Per-instruction intrinsics, under `when`. Needs the
target feature queries of `@target` and the `extern`/`unsafe` machinery. A program that
imports one compiles only for that target. No runtime dependency.

## Adding a library API

Check the proposed declarations with `ingot check` using minimal bodies
before accepting the design. Include a caller that exercises ownership,
error propagation and any `from` or `into` clauses. Implement the operation
with adjacent `test` blocks and run them under both native modes.

Keep platform-specific handles and system calls inside `std.sys` with
`pub(pkg)` visibility. For fallible insertion of linear values, follow the
[allocation failure convention](../05-tooling.md#35-standard-library-outline)
so callers recover ownership on failure.

## Traps in std

Section 35: "Nothing in `std` panics on bad input. A trap in `std` is a bug in the
caller's use of indices or in `std`." The named runtime failures of section 16.1
(T11–T13 and T17) are allowed. Every other case below is an error or a no-op, never a
trap.

| Operation | Condition | Required behavior |
|---|---|---|
| `rt.md` §1 `trap` | the compiler's trap entry, codes T01–T17 | named runtime failure, section 16.1 |
| `rt.md` §1 `stack_probe` / `stack_overflow` | guard page | T11, named in section 16.1 |
| `rt.md` §2 `spawn` | no task record or stack | T12, named in section 16.1 |
| `rt.md` L2 | `scope`, `spawn`, `par for`, `select` or parking in an `export fn` body | T17, named in section 16.1 |
| `mem.md` §9 `copy` | short destination | T02, index/slice misuse; allowed by section 35 |
| `mem.md` §1 `Allocator` | negative size or non-power-of-two alignment | `AllocErr.bad_request` |
| `mem.md` §3 `Vm.reserve` | negative or too-large size | `.bad_request` |
| `mem.md` §4 `Arena.init` | negative or too-large size | `.bad_request` |
| `mem.md` §11 `Allocator::free`/`resize` | broken safety precondition | section 16.2 undefined behavior, not a trap |
| `sync.md` §2 `Atomic` order | invalid order | neither; orders are typed, so an invalid one cannot be written |
| `sync.md` §7 `WaitGroup.add` | negative `n` | `WaitGroupErr.negative` |
| `sync.md` §6 `Chan.init` | capacity less than 1 | `.bad_capacity` |
| `time.md` §3 `after`, `after_ms` | negative delay | Zero delay |
| `time.md` §4 `ManualClock.step` | negative step | neither; now a zero step |
| `time.md` §4 manual test clock | every task parked with a timer that can never fire | T13, named in section 16.1 |
| `time.md` §1 `Duration` | arithmetic overflow | no trap; checked methods return `.none` and saturating methods clamp |

`T01`, `T03`–`T10`, `T14`, `T15` and `T16` are not raised by any design above; they
come from user expressions and remain the compiler's traps. T02 is the slice check on
the short destination in `mem.copy`, not a library trap entry. `T12` and `T13` are the
only runtime failures the library itself initiates.
