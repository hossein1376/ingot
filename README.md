<h1 align="center">
  <img src="assets/logo.jpg" alt="Ingot" width="520">
</h1>

<p align="center">
  <strong>A safe, performance-oriented systems language for AI agents to write.</strong>
</p>

Ingot is designed for multiple hardware and operating-system platforms, with portable
source code and target-specific optimization. It has no garbage collector, no hidden
allocation and no implicit behavior. Safe code has no undefined behavior: memory
errors and data races are compile errors, and bugs such as
an out-of-range index or an integer overflow are deterministic traps. Parallelism is
part of the language.

The example below shows the language design. It still needs `fs.read_all`.
For runnable examples, see
[the word counter](conformance/programs/arena_list.ingot),
[the JSON formatter](examples/jsonfmt/main.ingot),
[the line counter](examples/linefreq/main.ingot),
[the PCM analyzer](examples/pcmstat/main.ingot),
[the grayscale blur filter](examples/pgmblur/main.ingot),
[the byte histogram CLI](examples/bytehist/main.ingot),
[the Base64 codec](examples/b64/main.ingot),
[fixed-string search](examples/igrep/main.ingot),
[the hex dump CLI](examples/hexview/main.ingot),
[the stream duplicator](examples/itee/main.ingot),
[the line sorter](examples/isort/main.ingot),
[the streaming join](examples/ijoin/main.ingot),
[the log follower](examples/ifollow/main.ingot),
[the JSON Lines validator](examples/jsonlcheck/main.ingot),
[the Mandelbrot renderer](examples/mandel/main.ingot),
[the N-body simulator](examples/nbody/main.ingot),
[the streaming word counter](examples/iwc/main.ingot),
[the TCP echo server](examples/iechod/main.ingot),
[the HTTP download client](examples/ifetch/main.ingot) and
[the HTTP file server](examples/iserve/main.ingot).

```ingot
import std.Env;
import std.fs;
import std.mem.Arena;
import std.mem.AllocErr;
import std.simd;
import std.sync.Atomic;

enum AppErr { io: from fs.IoErr, alloc: from AllocErr, usage }

/// Counts newline bytes using the selected target's native vector width.
fn count_lines(data: []u8) -> i64 {
    let n = @lanes(simd.U8);
    let nl = @splat(simd.U8, '\n');
    var total: i64 = 0;
    var i: i64 = 0;
    while i + n <= data.len {
        total += @count(@load(simd.U8, data, i) == nl);    // bounds check removed by the loop condition
        i += n;
    }
    return total + @count(@load_tail(simd.U8, data, i) == nl);
}

pub fn main(env: &Env) -> void ! AppErr {
    if env.args.len != 2 { fail .usage; }

    let arena = try Arena.init(env.vm, 1 << 30);
    defer { arena.deinit(); }                              // forgetting this line is a compile error

    let data: []u8 = try fs.read_all(env.fs, env.args[1], &arena);

    let total = Atomic[i64].init(0);
    par for chunk in data.chunks(1 << 20) {                // all cores; `data` is shared read-only
        _ = total.add(count_lines(chunk), .relaxed);
    }
    @format(env.stdout, "{}\n", total.load(.relaxed)) catch _ => {};
}
```

## Design goals

| For the agent writing it | For the machine running it |
|---|---|
| A signature is a complete contract: errors, what the result borrows from, what is consumed | Portable source, explicit compile-time target profiles and hardware-specific optimization |
| Every check is local to one function body | No GC, no hidden calls, no dynamic dispatch unless written `dyn` |
| Syntax close to Rust, Zig, Go and Swift, new only where it removes a class of mistake | Arenas as the primary memory strategy, allocators with static dispatch |
| JSON diagnostics with fix edits, and no warnings | Portable vector types up to 512 bits, with comparisons giving lane masks |
| `ingot cost` reports surviving checks, allocations, indirect calls, missed inlining, loop vectorization and stack frames | Structured tasks and `par for` on a work-stealing runtime that is linked only when used |
| The same semantics in every build mode | One kernel form that runs as SIMD, across cores, or on the GPU (Metal, Vulkan) |

## Platforms

The project is expanding platform support beyond its original hardware profiles. The
direction is to support a wider range of 64-bit little-endian systems, including
AArch64 and x86-64 across macOS, Linux and Windows, with portable standard library
APIs and CPU-specific tuning where appropriate. General-purpose CPU profiles and
additional architecture/OS combinations are planned work.

The bootstrap compiler currently recognizes the following profiles. The machines
listed are reference configurations for implementation and testing.

| Target | Reference configuration | Bootstrap compiler |
|---|---|---|
| `aarch64-macos-m4` | Apple M4 Pro, macOS | Check, build, run and test |
| `x86_64-linux-znver4` | AMD Ryzen 7 7800X3D, Linux | Check only |
| `x86_64-windows-znver4` | AMD Ryzen 7 7800X3D, Windows | Check only |

Run `ingot targets` to inspect the profiles known to the installed compiler and
whether native builds are available. See the [target specification](docs/04-hardware.md#24-targets)
for the platform model.

## Status

**In active development.** The Rust bootstrap compiler supports single-worker
task parking, B4–B5 SIMD and kernel features and parts of the R5 standard
library. It checks types, generics,
interfaces, constants and ownership for all currently recognized targets. Its
LLVM 22 back end builds native M4 programs with closures, `&dyn`, error returns,
atomics, scoped tasks and the [M4 C ABI](docs/impl/pipeline.md#m4-c-abi).
Ingot and C can pass and return compatible `copy struct` records by
value, including through callbacks. Both native build modes produce
[reproducible source line tables](crates/driver/tests/reproducible.rs)
and a matching `.dSYM` bundle beside the executable.

The [task scheduler](docs/std/sched.md) uses one dispatcher. Tasks can park on
channels, contended mutexes, joins, timers, scope exit, TCP operations and
[positional file reads](docs/std/sched.md#positional-file-reads). `select` can
wait for channel receives, task completion and timers. `par for` supports ranges, slices
and [`std.par.Split`](docs/03-concurrency.md#19-par-for) iterators.
[`std.par.map_reduce`](docs/03-concurrency.md#191-deterministic-reductions)
combines results in a fixed binary tree. [`std.sync.Chan`](docs/std/sync.md#6-chant-a)
supports bounded FIFO transfers with `send`, `recv`, `try_send` and `try_recv`.
On M4, [`exec.par`](docs/impl/kernels.md#parallel-dispatch), eligible
range and slice loops and eligible reductions over read-only `chunks`
share [native workers](docs/std/sched.md#kernel-worker-count).
For direct numeric `spawn` calls, [`std.task.set_workers`](docs/std/sched.md#spawn-workers)
can enable a separate CPU pool. Cooperative execution is the default.
The standard library includes allocators, `List`, `Str`, `Cell`, `Atomic`,
`Mutex`, `Guard`, `Scope` and `Task`.
[`std.text`](docs/std/text.md) handles UTF-8 validation and encoding
and decimal conversions for `i64` and finite `f64`.
[`std.hash`](docs/std/hash.md) supports allocation-free hashing of
borrowed and owned byte keys, including through generic `Hash` bounds.

The compiler supports workspaces, path and pinned Git dependencies, formatting,
diagnostics with fixes, cost and API reports, queries and an LSP adapter. See
[COMPILER.md](COMPILER.md#steps) for the milestones and [LSP.md](LSP.md) for
editor coverage.

The M4 runtime supports synchronous standard streams and access to
[files and directories](docs/std/fs.md). `env.fs.open(path)` takes a byte slice
and returns a linear `File`. Its borrowed reader shares the file position
and uses the same interface as standard input.
[`env.fs.open_read_at(path)`](docs/std/fs.md#positional-reads) returns a
linear file that scoped tasks can share for independent positional reads.
`env.fs.create_new`, `create` and `append` return a linear
[`WriteFile`](docs/std/fs.md#writing) that lends an `&Writer`.
`env.fs.open_node(path)` distinguishes regular files, directories and other
entries. A linear `Dir` lends one entry name at a time.
`env.stdin.read(&mut buf[..])` returns `i64 ! std.io.ReadErr`. The
[reader](docs/std/plan.md#standard-input) can fill part of the buffer.
With a nonempty buffer, zero means end of input.
[`std.io.LineReader`](docs/std/plan.md#buffered-line-reading) buffers
either source and returns borrowed byte slices with the LF removed.
`env.stdout.write_all(bytes)` and `@format(env.stdout, "{}\n", n)` both
return `void ! std.io.WriteErr`. Native `@format` and `@debug` print integers,
floats, booleans, byte slices and structured values. They support
binary, octal and hexadecimal conversions, field widths and alignment
for integers and byte slices, and zero padding for integers. See [supported formats and
writer semantics](docs/std/plan.md#standard-output-and-formatting).
For [buffered output](docs/std/plan.md#buffered-output), `std.io.BufferedWriter`
uses caller-provided storage and lends an `&Writer` to the same functions.

[`env.net.listen` and `env.net.connect`](docs/std/net.md) open a linear
IPv4 TCP listener or an outgoing stream. On macOS the scheduler uses
[kqueue](docs/std/sched.md#tcp-readiness) to park tasks waiting to
connect, accept, read or write.

The M4 back end supports 128-, 256- and 512-bit vectors. Use
[`std.simd`](std/simd.ingot) to select the target's native width.
Operations include [arithmetic and reductions](conformance/simd/arithmetic.ingot),
[masks and lane selection](conformance/simd/lanes.ingot), [shuffles](conformance/simd/shuffle.ingot),
[table lookup](conformance/simd/lookup.ingot), [conversions](conformance/simd/vector_conversions.ingot),
full and tail [loads](conformance/simd/load_tail.ingot) and [stores](conformance/simd/store.ingot),
and [gather and scatter](conformance/simd/gather_scatter.ingot). Kernels
can run on [`exec.seq`, `exec.simd` or `exec.par`](docs/impl/kernels.md)
with vectors and masks of up to four lanes, payload-free copy enums
and nested copy structs. Eligible `par for` loops
over ranges and slices share the [native worker pool](docs/std/rt.md#indexed-worker-batches).
[`ingot cost`](docs/impl/tools.md#optimized-costs) measures missed inlining,
loop vectorization and stack frames in the optimized build. Use `--fast`
for the checked program's costs without invoking LLVM.
The [roadmap](ROADMAP.md#current-compiler-milestones) also covers IPv6 and UDP, additional
native targets and GPU execution. The [conformance passing list](conformance/README.md)
contains all **878 cases**.

The [Ingot Core design](docs/impl/core.md) and [Rocq proofs](proofs/core/README.md)
are developing a formal account of ownership, borrowing and check removal.
This verification work is in progress alongside the bootstrap compiler.

## Trying it

```sh
cargo build --release --bin ingot
```

```sh
target/release/ingot check --all-targets conformance/programs/arena_list.ingot
```

```sh
target/release/ingot cost --fast conformance/cost/call_borrow_keeps_second_check.ingot
target/release/ingot cost --json --fn ipack.pipeline.buffer examples/ipack
```

```sh
target/release/ingot build conformance/types/aggregate_arguments.ingot -o target/aggregate_arguments
```

Run a [growing list](conformance/borrows/reservation_loop_growth.ingot) that
reads two elements while preparing each push and checks the result at runtime.

```sh
target/release/ingot build conformance/borrows/reservation_loop_growth.ingot -o target/fibonacci
target/fibonacci
```

The [JSON formatter](examples/jsonfmt/main.ingot) uses the
[JSON package](packages/json/README.md) to read one JSON value and
write compact JSON followed by a newline. It reads standard input through
EOF by default or with `-`. You can also pass the JSON itself as one argument.

```sh
target/release/ingot build examples/jsonfmt -o target/jsonfmt
printf '%s\n' '{ "value": [1.2500, true] }' | target/jsonfmt
# {"value":[1.25,true]}
target/jsonfmt '{ "value": 1.2500, "enabled": true }'
# {"value":1.25,"enabled":true}
target/jsonfmt '["hello", ["雪", "\uD83D\uDE03"], 42]'
# ["hello",["雪","😃"],42]
target/jsonfmt '{"value":1e}'
# jsonfmt: syntax error at byte 11
```

For a file, use `target/jsonfmt - < input.json`. The formatter buffers the
whole document in memory. Empty input and a second value are syntax errors.
Objects and arrays share a nesting limit of 64 levels, counting the outer
container. Diagnostics on standard error use zero-based byte offsets.
The formatter finishes reading, parsing and serializing before writing
to standard output. A write failure may leave a partial line.

| Exit status | Meaning |
|---|---|
| 0 | Success |
| 1 | Syntax error or excessive nesting |
| 2 | Numeric overflow |
| 3 | Allocation failure |
| 4 | Extra arguments |
| 5 | Standard output failure |
| 6 | Standard input failure |

To use the library from another program, see the [package example and
ownership rules](packages/json/README.md) and the
[client with separate allocators](conformance/programs/json_client/main.ingot).
Run the library tests directly with the Ingot test runner.

```sh
target/release/ingot api packages/json
target/release/ingot test packages/json
target/release/ingot test --opt packages/json
```

The [`linefreq` CLI](examples/linefreq/main.ingot) counts identical lines
from standard input. After EOF it prints each count, a tab and the original
line in first-seen order.

```sh
target/release/ingot build examples/linefreq -o target/linefreq
printf 'orange\npear\norange\n' | target/linefreq
# 2	orange
# 1	pear
```

For a file, use `target/linefreq - < input.txt`. Only LF separates lines.
Empty lines count, a final LF is optional and CR stays in the key.
See the [CLI contract and exit statuses](packages/linefreq/README.md#command-line-use).
The [library](packages/linefreq/README.md#streaming-lines) reads incrementally
with an 8 KiB buffer and reuses scratch space across reads.

```sh
target/release/ingot test packages/linefreq
target/release/ingot test --opt packages/linefreq
target/release/ingot test examples/linefreq
target/release/ingot test --opt examples/linefreq
```

The [`pcmstat` CLI](examples/pcmstat/main.ingot) reads raw mono signed
16-bit little-endian PCM from stdin. These four bytes encode two samples,
+16384 and −16384.

```sh
target/release/ingot build examples/pcmstat -o target/pcmstat
printf '\000\100\000\300' | target/pcmstat
# samples=2 peak=0.5 rms=0.5 rail_hits=0
```

For a raw file, use `target/pcmstat - < audio.pcm`. The
[library](packages/pcmstat/README.md) processes eight samples at a time
with a fixed buffer and an exact integer sum of squares. See the
[exit statuses](packages/pcmstat/README.md#command-line-use) and
[scalar and SIMD benchmark](packages/pcmstat/README.md#benchmark).

```sh
target/release/ingot test packages/pcmstat
target/release/ingot test --opt packages/pcmstat
target/release/ingot test examples/pcmstat
target/release/ingot test --opt examples/pcmstat
```

The [`pgmblur` CLI](examples/pgmblur/main.ingot) reads one binary P5
grayscale image from stdin and writes the blurred image to stdout.
Its 3×3 filter replicates edge pixels and rounds once after two passes.
Five rows of storage suffice for any image height.

```sh
target/release/ingot build examples/pgmblur -o target/pgmblur
target/pgmblur < input.pgm > output.pgm
```

The CLI defaults to `--seq`. Use `--scalar` or `--simd` to compare the
other implementations. See the [M4 Pro benchmark](packages/pgmblur/README.md#benchmark)
and the [image format and exit statuses](packages/pgmblur/README.md#command-line-use).

```sh
target/release/ingot test packages/pgmblur
target/release/ingot test --opt packages/pgmblur
target/release/ingot test examples/pgmblur
target/release/ingot test --opt examples/pgmblur
```

The [`bytehist` CLI](examples/bytehist/main.ingot) reads binary stdin in
64 KiB blocks. It prints one tab-separated row per byte value from 0 to
255, including zero counts. To show only the bytes that occurred, use
`awk` to filter the second column.

```sh
target/release/ingot build examples/bytehist -o target/bytehist
printf '\000A\377A' | target/bytehist | awk '$2 > 0'
# 0   1
# 65  2
# 255 1
```

The default is `--scalar`. Use `--partitioned` for `par for` over private
histograms or `--chunked` for [`std.par.map_reduce`](docs/03-concurrency.md#191-deterministic-reductions).
See the [CLI contract](packages/bytehist/README.md#command-line-use) and
[benchmark](packages/bytehist/README.md#benchmark).

```sh
target/release/ingot test std --filter map_reduce
target/release/ingot test --opt std --filter map_reduce
target/release/ingot test packages/bytehist
target/release/ingot test --opt packages/bytehist
target/release/ingot test examples/bytehist
target/release/ingot test --opt examples/bytehist
```

The [`b64` CLI](examples/b64/main.ingot) encodes binary stdin as standard
Base64 without line breaks. Use `--decode` to recover the original bytes.
Decoding requires canonical padding and rejects whitespace, including a
trailing newline. The default scalar loop is faster on large inputs on
the current single worker. Add `--pipeline` in either direction to stream
blocks through a scoped task over bounded channels.

```sh
target/release/ingot build examples/b64 -o target/b64
printf 'Ingot' | target/b64
# SW5nb3Q=
printf 'SW5nb3Q=' | target/b64 --decode
# Ingot
target/b64 --pipeline < input.bin | target/b64 --pipeline --decode > restored.bin
cmp input.bin restored.bin
```

See the [streaming and error behavior](packages/base64/README.md#command-line-use),
[slice API](packages/base64/README.md#using-the-library),
[owned block transfers](packages/base64/README.md#owned-blocks-and-channels) and
[scalar and pipeline benchmark](packages/base64/README.md#benchmark).

```sh
target/release/ingot test packages/base64
target/release/ingot test --opt packages/base64
target/release/ingot test std --filter Chan
target/release/ingot test --opt std --filter Chan
target/release/ingot test std --filter parking
target/release/ingot test --opt std --filter parking
target/release/ingot test examples/b64
target/release/ingot test --opt examples/b64
```

The [`igrep` CLI](examples/igrep/main.ingot) searches for a literal byte
pattern in stdin or named files. Use `-n` for line numbers, `-c` for matching
line counts and `-r` to search directory trees. See the [CLI contract](packages/igrep/README.md#command-line-use),
[traversal benchmark](packages/igrep/README.md#traversal-benchmark)
and [reusable matcher](packages/igrep/README.md#using-the-library).

```sh
target/release/ingot build examples/igrep -o target/igrep
printf 'ready\nerror 1\nerror 2' | target/igrep -n error
# 2:error 1
# 3:error 2
target/igrep -c 'pub fn' std/fs.ingot std/io.ingot
target/igrep -r -n 'open_node' examples/igrep
target/release/ingot test packages/igrep
target/release/ingot test --opt packages/igrep
target/release/ingot test examples/igrep
target/release/ingot test --opt examples/igrep
```

The [`hexview` CLI](examples/hexview/main.ingot) dumps stdin or one file
as byte offsets, hex digits and printable ASCII. It uses 16 bytes per row
by default. See the [command-line options](packages/hexview/README.md#command-line-use),
[reusable renderer](packages/hexview/README.md#using-the-library) and
[rendering benchmark](packages/hexview/README.md#rendering-benchmark).

```sh
target/release/ingot build examples/hexview -o target/hexview
printf 'Ingot!\0' | target/hexview -w 4
# 00000000  496e676f  |Ingo|
# 00000004  742100    |t!.|
target/hexview examples/hexview/ingot.toml
target/release/ingot test packages/hexview
target/release/ingot test --opt packages/hexview
target/release/ingot test examples/hexview
target/release/ingot test --opt examples/hexview
```

The [`itee` CLI](examples/itee/main.ingot) copies stdin to stdout and
multiple files. It keeps writing to healthy destinations after an error.
Use `-n` to create exclusively or `-a` to append. The default truncates
existing regular files. See the [CLI contract](packages/itee/README.md#command-line-use),
[reusable library](packages/itee/README.md#using-the-library) and
[comparison with system `tee`](packages/itee/README.md#benchmark).

```sh
target/release/ingot build examples/itee -o target/itee
printf 'Ingot!\0' | target/itee -n target/sample.bin | target/hexview -w 4
target/release/ingot test packages/itee
target/release/ingot test --opt packages/itee
target/release/ingot test examples/itee
target/release/ingot test --opt examples/itee
```

The [`isort` CLI](examples/isort/main.ingot) sorts byte lines across
files and stdin in memory. Use `-r` for descending order and `-u` for
distinct lines. See the [CLI contract](packages/isort/README.md#command-line-use),
[library](packages/isort/README.md#using-the-library) and
[comparison with system `sort`](packages/isort/README.md#benchmark).

```sh
target/release/ingot build examples/isort -o target/isort
printf 'kiwi\npear\nkiwi\n' | target/isort -ru
# pear
# kiwi
target/release/ingot test packages/isort
target/release/ingot test --opt packages/isort
target/release/ingot test examples/isort
target/release/ingot test --opt examples/isort
```

The [`ijoin` CLI](examples/ijoin/main.ingot) indexes the first file
and matches the second file or stdin by the bytes before the first tab.
It preserves the input order and emits every lookup match. Use `--left`
to keep unmatched input rows. See the [CLI contract](packages/ijoin/README.md#command-line-use),
[library](packages/ijoin/README.md#using-the-library) and
[benchmark](packages/ijoin/README.md#benchmark).

```sh
target/release/ingot build examples/ijoin -o target/ijoin
printf '42\tAlice\n17\tBob\n' > target/users.tsv
printf '17\tKeyboard\n42\tMonitor\n42\tMouse\n' | target/ijoin target/users.tsv
# 17	Keyboard	Bob
# 42	Monitor	Alice
# 42	Mouse	Alice
target/release/ingot test packages/ijoin
target/release/ingot test --opt packages/ijoin
target/release/ingot test examples/ijoin
target/release/ingot test --opt examples/ijoin
```

The [`ifollow` CLI](examples/ifollow/main.ingot) reads append-only files
from byte zero and prints each path and line separated by a tab. It
keeps following until interrupted unless `--idle-ms` sets a deadline.
See the [CLI contract](packages/ifollow/README.md#command-line-use),
[library](packages/ifollow/README.md#using-the-library) and
[benchmark](packages/ifollow/README.md#benchmark).

```sh
target/release/ingot build examples/ifollow -o target/ifollow
printf 'listening\n' > target/server.log
printf 'ready\n' > target/worker.log
target/ifollow --poll-ms 20 --idle-ms 500 target/server.log target/worker.log
target/release/ingot test packages/ifollow
target/release/ingot test --opt packages/ifollow
target/release/ingot test examples/ifollow
target/release/ingot test --opt examples/ifollow
```

The [`jsonlcheck` CLI](examples/jsonlcheck/main.ingot) validates one JSON
value per line. It reports the path, record count and invalid count in
argument order. See the [CLI contract](packages/jsonlcheck/README.md#command-line-use),
[library](packages/jsonlcheck/README.md#using-the-library) and
[benchmark](packages/jsonlcheck/README.md#benchmark).

```sh
target/release/ingot build examples/jsonlcheck -o target/jsonlcheck
printf '{"id":1}\n{"id":2}\n' > target/events.jsonl
printf 'true\nnull\n' > target/flags.jsonl
target/jsonlcheck --jobs 2 target/events.jsonl target/flags.jsonl
target/release/ingot test --seed 42 packages/jsonlcheck
target/release/ingot test --opt --seed 42 packages/jsonlcheck
target/release/ingot test examples/jsonlcheck
target/release/ingot test --opt examples/jsonlcheck
```

The [`mandel` CLI](examples/mandel/main.ingot) renders a binary PGM image
with a scalar loop or the sequential, SIMD or parallel kernel executor.
See the [CLI contract](packages/mandel/README.md#command-line-use),
[library](packages/mandel/README.md#using-the-library) and
[scaling results](packages/mandel/README.md#benchmark).

```sh
target/release/ingot build examples/mandel -o target/mandel
target/mandel --executor par --workers 4 --timing > target/mandel.pgm
target/release/ingot test packages/mandel
target/release/ingot test --opt packages/mandel
target/release/ingot test examples/mandel
target/release/ingot test --opt examples/mandel
```

The [`nbody` CLI](examples/nbody/main.ingot) simulates a rotating cloud
with an ordinary scalar loop or `par for`. Each output row contains one
body's final position, velocity and mass. See the [CLI contract](packages/nbody/README.md#command-line-use),
[stepping rule](packages/nbody/README.md#stepping-rule) and [benchmark](packages/nbody/README.md#benchmark).

```sh
target/release/ingot build examples/nbody -o target/nbody
target/nbody --bodies 4096 --steps 8 --mode par --workers 4 --timing > target/bodies.tsv
target/release/ingot test packages/nbody
target/release/ingot test --opt packages/nbody
target/release/ingot test examples/nbody
target/release/ingot test --opt examples/nbody
```

The [`iwc` CLI](examples/iwc/main.ingot) counts lines, words and bytes
from stdin or one file. It uses `std.par.map_reduce` by default.
See the [CLI contract](packages/iwc/README.md#command-line-use) and
[benchmark](packages/iwc/README.md#benchmark) for the scalar and explicit
partition alternatives.

```sh
target/release/ingot build examples/iwc -o target/iwc
printf 'one two\nthree' | target/iwc
target/iwc --workers 4 --timing README.md
target/release/ingot test packages/iwc
target/release/ingot test --opt packages/iwc
target/release/ingot test examples/iwc
target/release/ingot test --opt examples/iwc
```

The [`iechod` CLI](examples/iechod/main.ingot) echoes binary TCP
streams. This command listens on loopback for ten seconds and prints
the selected port. See the [CLI options](packages/iechod/README.md#command-line-use)
and [sequential and concurrent measurements](packages/iechod/README.md#benchmark).

```sh
target/release/ingot build examples/iechod -o target/iechod
target/iechod --listen 127.0.0.1:0 --duration-ms 10000
target/release/ingot test packages/iechod
target/release/ingot test --opt packages/iechod
target/release/ingot test examples/iechod
target/release/ingot test --opt examples/iechod
```

The [`ifetch` CLI](examples/ifetch/main.ingot) downloads a bounded HTTP
response with a shared deadline and an optional mirror. The last command
assumes a plaintext server on loopback serving `/data.json`. The
[benchmark](packages/ifetch/README.md#benchmark) starts its own servers.

```sh
target/release/ingot build examples/ifetch -o target/ifetch
target/release/ingot test packages/ifetch
target/release/ingot test --opt packages/ifetch
target/release/ingot test examples/ifetch
target/release/ingot test --opt examples/ifetch
target/ifetch --timeout-ms 3000 127.0.0.1:8080 /data.json
```

The [`iserve` CLI](packages/iserve/README.md) serves one file at `/file`.
Start the server in one terminal and fetch it from another. The server
prints its port and stops after the single connection. The
[benchmark](packages/iserve/README.md#benchmark) compares sequential,
concurrent synchronous and pooled reads.

```sh
target/release/ingot build examples/iserve -o target/iserve
target/iserve --file README.md --bind 127.0.0.1:8080 --connections 1

# Second terminal
target/release/ingot build examples/ifetch -o target/ifetch
target/ifetch 127.0.0.1:8080 /file
```

The [`ipack` CLI](packages/ipack/README.md#command-line) compresses and
decompresses independent 256 KiB blocks. The default scalar mode accepts
files or stdin. The [ordered pipeline](packages/ipack/README.md#ordered-pipeline)
uses positional reads and optional CPU workers for regular files.
See the [benchmark](packages/ipack/README.md#benchmark) for worker scaling.

```sh
target/release/ingot build examples/ipack -o target/ipack
target/ipack compress --mode pipeline --workers 4 --stats README.md > target/readme.ipk
target/ipack decompress target/readme.ipk > target/readme.out
cmp README.md target/readme.out
target/release/ingot test packages/ipack
target/release/ingot test examples/ipack
```

The [`isudoku` CLI](packages/isudoku/README.md#command-line) reads
one Sudoku puzzle per line. It reports invalid givens, no solution,
a unique solved grid or multiple solutions. The optional
[parallel search](packages/isudoku/README.md#parallel-search)
can stop other branches once it finds two solutions.

```sh
target/release/ingot build examples/isudoku -o target/isudoku
echo '1....7.9..3..2...8..96..5....53..9...1..8...26....4...3......1..4......7..7...3..' | target/isudoku --mode parallel --workers 4 --stats
target/release/ingot test packages/isudoku
target/release/ingot test examples/isudoku
```

Run the standard library tests, formatting check and conformance suite together.

```sh
target/release/ingot test std
target/release/ingot fmt --check std
target/release/ingot conformance
```

`check` prints diagnostics (add `--json` for the machine form), `cost` lists the
checks that survived check removal, `build` writes an executable, `test` builds and
runs the `test` blocks, `fmt` puts source in the canonical layout, and `conformance`
runs the whole suite. Native builds and tests on the current macOS target need
Homebrew's `llvm@22` (`brew install llvm@22`).
Run `scripts/verify.sh` to check formatting, Clippy, the workspace tests, the
exact set of passing cases and deterministic diagnostics.

For editors, `cargo build --release --bin ingot-lsp` builds the language server, and
[editors/](editors/README.md) has the Tree-sitter grammar and a Zed extension.

## Repository layout

| Path | What it holds |
|---|---|
| [docs/](docs/README.md) | The specification: the definition of the language |
| [docs/impl/](docs/impl/README.md) | How to implement it: glossary, error and trap catalog, compiler pipeline, ownership checker, tools |
| [docs/std/](docs/std/) | Standard library design drafts, under review |
| [conformance/](conformance/README.md) | The programs every implementation must agree on |
| `crates/` | The compiler: `syntax`, `sema`, `cfg` (CFG, ownership, check removal), `codegen` (LLVM IR), `diag`, `driver` (the `ingot` command) and `lsp` |
| [std/](std/) | Runtime, memory, containers, synchronization, tasks and declarations for the remaining [library modules](docs/std/plan.md) |
| [editors/](editors/README.md) | Tree-sitter grammar and Zed extension |
| [COMPILER.md](COMPILER.md) | How this compiler is built, its rules and its step plan |
| [LSP.md](LSP.md) | The language server and its current limitations |
| [ROADMAP.md](ROADMAP.md) | The longer-term plan; [docs/later.md](docs/later.md) has what waits until after v1 |

## Reading the specification

To write Ingot, read [docs/primer.md](docs/primer.md): a few hundred lines that cover
what differs from the languages a model already knows.

Start with [docs/README.md](docs/README.md). It maps the goals to the design, gives the
whole design on one page and records the decisions that shaped it.

To implement the language, read [docs/impl/](docs/impl/README.md) next: the glossary,
the catalog of every error code and trap, the compiler pipeline, and the ownership
checker written out as algorithms.

## History

An earlier prototype compiler for a smaller language of the same name was removed from
the tree when the specification in `docs/` became the definition of Ingot. It is in git
history at commit `ab090de`. A first MVP of the current compiler is tagged
`mvp-reference`; its lexer, parser, diagnostics and fix engine were kept, and the rest
was rebuilt from the specification.

## License

Licensed under either of

* Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <https://www.apache.org/licenses/LICENSE-2.0>)
* MIT license ([LICENSE-MIT](LICENSE-MIT) or <https://opensource.org/licenses/MIT>)

at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for
inclusion in the work by you, as defined in the Apache-2.0 license, shall be dual
licensed as above, without any additional terms or conditions.
