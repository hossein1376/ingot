# Standard library status and design order

## Implemented in the bootstrap compiler

The [library source](../../std/) contains the process and test entries, traps,
the macOS system interface and [single-worker parking](sched.md#single-worker-parking).
The following modules have implementations.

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
| [task](../../std/task.ingot) | `Scope`, cancellation, [`Task.wait`](sched.md#selecting-on-task-completion) and `Task.join` on one thread |
| [par](../../std/par.ingot) | `Split`, read-only `[]T.chunks(width)` and deterministic `map_reduce` |
| [io](../../std/io.ingot) | Synchronous streams through `Reader.read` and `Writer.write_all`, [copying](#stream-copy), [buffered line reading](#buffered-line-reading) and [buffered output](#buffered-output) |
| [fs](fs.md) | Byte paths, linear files and directories, [shared positional reads](fs.md#positional-reads), borrowed readers, writers and entry names, isolated test roots |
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
borrows the buffer only for the call and allocates nothing. An empty
buffer returns zero immediately. Otherwise the call may block the
runtime thread until data, EOF or an error arrives. An interrupted
system call is retried. Other system errors produce `.failed`.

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

`LineErr.read(e)` and `LineErr.alloc(e)` leave the unfinished line available
for retry. The next call resumes where it stopped. Reads are synchronous
and can block the worker. Avoid interleaving reads through another handle
to the same stream because the wrapper reads ahead.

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
Empty input succeeds without a system call. There is no hidden buffer or
allocation. A failure can leave a prefix on the stream, so retrying the
whole operation can duplicate bytes.

The M4 bootstrap runtime writes synchronously. A blocked write can stall
the single runtime thread. A [timer](sched.md#timers) cannot interrupt
a synchronous write. See [the runtime boundary](rt.md#1-core) for
the process-wide broken-pipe policy.

The compiler checks format strings against [§35](../05-tooling.md).
`@format` accepts a `&std.io.Writer` and returns `void ! std.io.WriteErr`.
`@debug` writes to standard error and discards write failures. Both
evaluate their arguments once before writing. A failed write stops
output even in the middle of a nested value.

| Native format | Output |
|---|---|
| `{{`, `}}` | One literal brace |
| `{}` on integers and booleans | Decimal digits or `true` / `false` |
| `{}` on `f32` and `f64` | [Round-tripping decimal](text.md#decimal-numbers), `inf`, `-inf` or `NaN` |
| `{}` on byte slices | Exact bytes at the top level, a quoted and escaped literal inside a structural value |
| `{}` on structs, enums, tuples, arrays, other slices and optionals | Structural form for supported fields, with `..` for fields hidden from the caller |
| `{:b}`, `{:o}`, `{:x}`, `{:X}` on integers | Magnitude in the requested base, with a leading minus for negative values |
| `{:x}`, `{:X}` on byte slices | Two lowercase or uppercase hex digits per byte |
| `{:8}`, `{:<8}`, `{:>8}` on integers and byte slices | Minimum width in output bytes, with default, left or right alignment. Integers default to right and byte slices to left. |
| `{:08x}` on integers | Pad with zeros after any sign. Also works in decimal, binary, octal and uppercase hex. |
| `{:<32x}` on byte slices | Print hex digits, then spaces up to 32 bytes. A longer slice prints in full. |

Native field widths currently cover integers and byte slices. Float
precision and user-defined `Format` implementations also remain open.
A type with an explicit implementation opts out
of structural printing. Pointers, references, function values, `&dyn`,
closures, `Idx`, vectors and masks also lack native printers. A checked use
of an unsupported form reports a build error.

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
records the failure. Later calls to `write_all`, `flush` and `finish`
return `WriteErr.failed` without sending any more bytes. This includes
empty writes. Consume the buffer once with `finish` or `discard`. A new
writer cannot determine how much of a failed write reached the destination.

`Writer` can now hold borrows and is a view type. A function returning a
`Writer` by value needs a `from` clause. Helpers taking `&Writer` work with
both process streams and buffered streams. See the [`hexview` example](../../packages/hexview/README.md#buffered-output).

## 1. Modules

**`std.time`.** The [timer API](time.md#3-clock) supports direct waits
and `select`. The [scheduler](sched.md#timers) handles deadlines,
cancellation and manually stepped test time.

**`std.sys`.** The `unsafe` OS layer: `std.sys.macos`, `std.sys.linux`,
`std.sys.windows` behind one internal interface. Needs `when @target.os`, `extern`,
`unsafe`, and the OS declarations already listed in `rt.md` §5. It is the only module
that knows about file descriptors, `HANDLE`s, `kqueue`, `io_uring` and IOCP. The
public API above it must not expose those types. It is not designed as one surface
up front: each module above it defines the slice it needs, and its items are
`pub(pkg)`.

**`std.io`.** The synchronous standard streams, line reader and buffered
writer are described above. Task-aware operations remain open. Parking calls need
`rt.park`/`rt.wake`, `std.sys`, `std.mem` buffers and `std.time` for deadlines.
They must report cancellation in a canceled scope.

**`std.fmt`.** `Formatter`, `Format` implementations for every scalar, vector, slice
and structural value, and the compile-time format string. Needs `std.io` for the
writer and error, `std.text` for number printing, and the compiler's checked format
string. The `Format` interface is built in and cannot move.

**`std.fs`.** [Files and directories](fs.md) use the `Fs` capability in `Env`.
[Writable files](fs.md#writing) support exclusive creation, truncation and
append. Public metadata queries and memory mapping remain open.
The portable design keeps paths as `[]u8` and accepts `/` everywhere.
Windows will convert at the OS boundary with WTF-8.

**`std.net`.** The [TCP implementation](net.md) opens and accepts IPv4
connections through `env.net`. IPv6 and UDP remain open.

**`std.text`.** The [first conversions](text.md) work on byte slices and
caller-owned strings. The [JSON package](../../packages/json/) uses them
for strings and numbers. Native float formatting shares the finite decimal
printer. Decoding to scalar values, splitting and searching remain open.

**`std.list`, `std.map`, `std.set`, `std.str`, `std.ring`, `std.heap`.** Owning
containers. `List[T, A]` is a growable array and `Str[A]` is a byte string.
[`Map[K, V, A]`](map.md) uses scalar probing and [`std.hash`](hash.md).
SIMD group probing is a possible optimization. `Set` is the
key-only form, `ring` is a fixed ring buffer and `heap` is a binary heap.
All use `std.mem` for allocation.
Every one is linear, carries its allocator, and uses `deinit` for `Discard` elements and
`deinit_with` for linear elements. The linear-argument failure shape of mem.md L2
applies to `push`, `insert` and `reserve`.

**`std.par`.** Eligible range and slice loops use the [M4 worker pool](rt.md#indexed-worker-batches).
Loops over a [`Split`](rt.md#4-par-for) run inline.
The compiler can check `par for` over `Chunks[T]` with `T: Sync`
and over user-defined iterators with a known `Send` item. The language
cannot yet express a bound on `S.Item` for an arbitrary `S: Split`.
[`map_reduce`](../03-concurrency.md#191-deterministic-reductions) works
with a generic `S` because each leaf consumes its own item. It splits by
remaining length alone. [Eligible reductions](rt.md#deterministic-reduction-batches)
over `Chunks[T]` distribute subtrees among workers and keep the same grouping.

Remaining work includes `chunks_mut`, `zip`, `enumerate`, `sum`, `try_each`,
`sort` and `Arenas`. `try_each` and `first_of` share the cancellation rule in task.md D2.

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
candidate match. [`std.map`](map.md) provides this lookup for
[`linefreq`](../../packages/linefreq/README.md).
Seeded hashing remains open.

**`std.rand`.** `Rand` capability and PRNGs. Needs `std.sys` for OS entropy,
`std.mem` for state buffers, and the `Rand` in `Env`. The PRNG algorithms are fixed and
documented; no language gap.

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

## 2. Order

Replaced by the language designer's second review (S6). Two rules first:

1. **A std design document is accepted only when its declarations pass `ingot check`
   as stubs** (signatures with trivial bodies). Three of review 2's findings (the
   `thread.group` design, the missing `from` clauses, the `from` on `first_of`) would
   have been found by compiling the declarations, and none by reading.
2. **Implement before designing further.** After the first runnable programs (step B3),
   write `rt` core, `mem`, `list` and `str`, `sync` and `task` for real, with `test`
   blocks, before `io`, `fs` and `net` are designed. A design document comes one step
   before the step that implements it (COMPILER.md's step plan: R1 to R5).

`std.sys` is not designed as one surface up front: each module above it defines the
part it needs, and `pub(pkg)` keeps it internal.

The order: `rt` core; `mem`; `list`, `str` (`list` is the first real user of the
allocator and of the `_or_return` convention, and needs no operating system); `sync`;
`task` and the scheduler (its own document, `sched.md`, built in three stages: inline,
parking, workers); `time`; the rest of `io`, `fmt` and the number printing of `text`;
`fs`, `net`; `map`, `set`, `ring`,
`heap`; `par`, `simd`, `sort`; `math`, `hash`, `rand` when needed; `exec`, `gpu`,
`linalg` last; `arch.*` with the first intrinsic a module needs.

## Decisions for the human

- **D1. `@format`'s type.** The caller supplies a `&std.io.Writer`. The result is
  `void ! std.io.WriteErr`. The formatter records the first error (§4.4).
- **D2. Design order.** **Decided: replaced by review 2.** The order and the two rules
  in §2 above.
- **D3. `std.sys` visibility.** **Decided: settled by review 2.** `std.sys` items are
  `pub(pkg)` (01-core §2), so programs cannot import them and `ingot api std` does not
  print them.
- **D4. Container error names.** **Decided: changed by review 2.** Per-container error
  enums with a `from AllocErr` variant; the ordinary functions require `T: Discard`, and
  the `_or_return` forms return `AllocFail[T]` (05-tooling §35).
- **D5. `std.math` scope.** **Decided: accepted.** A fixed correctly rounded set, not a
  full libm.

## Language questions

- **L1. `@format`'s type.** Settled by D1 and §35.
- **L2. Kernel IR and the GPU emitters.** Pipeline §11 says the kernel IR and its
  three emitters (masked vector code, Metal Shading Language, SPIR-V) are not
  specified. Review 2 (B6) proposes a structured kernel IR in a new
  `docs/impl/kernels.md`, written with step B5. `std.exec` and `std.gpu` cannot be implemented against a contract that
  does not exist. Sections 27 and 28 are involved.
- **L3. `@format` and the structural `Format` form.** Settled by review 2 (05-tooling
  §35): it is not an `impl` or an item, is generated per printed instance, is not shown
  by `ingot api`, prints the value as the language writes it and only visible fields,
  and a type opts out by implementing `Format`. What the generated code calls is listed
  in pipeline §8 once `std.fmt` exists.
- **L4. `std.sys` in `ingot api`.** Settled by review 2: `pub(pkg)` (D3).

## Traps in std

Section 35: "Nothing in `std` panics on bad input. A trap in `std` is a bug in the
caller's use of indices or in `std`." The named runtime failures of section 16.1
(T11–T13 and T17) are allowed. Every other case below is an error or a no-op, never a
trap.

| Place | What the document said | Classification |
|---|---|---|
| `rt.md` §1 `trap` | the compiler's trap entry, codes T01–T17 | named runtime failure, section 16.1 |
| `rt.md` §1 `stack_probe` / `stack_overflow` | guard page | T11, named in section 16.1 |
| `rt.md` §2 `spawn` | no task record or stack | T12, named in section 16.1 |
| `rt.md` L2 | `scope`, `spawn`, `par for`, `select` or parking in an `export fn` body | T17, named in section 16.1 |
| `mem.md` §9 `copy` | short destination | T02, index/slice misuse; allowed by section 35 |
| `mem.md` §1 `Allocator` | negative size or non-power-of-two alignment | neither; now `AllocErr.bad_request` |
| `mem.md` §3 `Vm.reserve` | negative or too-large size | neither; now `.bad_request` |
| `mem.md` §4 `Arena.init` | negative or too-large size | neither; now `.bad_request` |
| `mem.md` §11 `Allocator::free`/`resize` | broken safety precondition | section 16.2 undefined behavior, not a trap |
| `sync.md` §2 `Atomic` order | invalid order | neither; orders are typed, so an invalid one cannot be written |
| `sync.md` §7 `WaitGroup.add` | negative `n` | neither; now `WaitGroupErr.negative` |
| `sync.md` §6 `Chan.init` | capacity less than 1 | neither; now `.bad_capacity` |
| `time.md` §3 `after`, `after_ms` | negative delay | neither; now a zero delay |
| `time.md` §4 `ManualClock.step` | negative step | neither; now a zero step |
| `time.md` §4 manual test clock | every task parked with a timer that can never fire | T13, named in section 16.1 |
| `time.md` §1 `Duration` | arithmetic overflow | no trap; checked methods return `.none` and saturating methods clamp |

`T01`, `T03`–`T10`, `T14`, `T15` and `T16` are not raised by any design above; they
come from user expressions and remain the compiler's traps. T02 is the slice check on
the short destination in `mem.copy`, not a library trap entry. `T12` and `T13` are the
only runtime failures the library itself initiates.
