# Fixed-string search in Ingot

[`igrep`](../../examples/igrep/main.ingot) searches files and standard
input for a literal sequence of bytes. It reads one line at a time and
writes each matching line once, even if the pattern occurs several times.

## Command-line use

```sh
cargo build --locked --release --bin ingot
target/release/ingot build examples/igrep -o target/igrep
printf 'ready\nerror 1\nerror 2' | target/igrep -n error
# 2:error 1
# 3:error 2
target/igrep -c 'pub fn' std/fs.ingot std/io.ingot
target/igrep -r -n 'open_node' examples/igrep
printf 'use --opt\n' | target/igrep -- --opt
```

`igrep [-n] [-c] [-r] [--] PATTERN [FILE ...]`

| Argument | Behavior |
|---|---|
| `-n` | Prefix matches with the one-based line number and a colon. Numbering restarts for each input. |
| `-c` | Print the number of matching lines for each successful input, including zero. Takes precedence over `-n`. |
| `-r` | Search directory operands recursively. Skip symlinks and special files. With no operands, still read stdin. |
| `--` | End option parsing so the pattern may start with a dash. |
| `PATTERN` | Search case-sensitively. A dot, star or bracket matches itself. The empty pattern matches every existing line. |
| `FILE` | Read the named file. A single dash reads stdin at that point in the argument list. Omitting files also reads stdin. |

Pass flags as separate arguments before the pattern. They may repeat.
A lone `-` in the pattern position is a literal dash. Use `./-` to name
a file called `-`. With multiple inputs, each output line starts with
the supplied path or `(standard input)`, followed by a colon. Inputs
are processed in order.

Only LF separates lines. The matcher sees the CR in CRLF, NUL and
non-UTF-8 bytes. A pattern containing LF cannot match across lines.
The library accepts NUL in patterns, though process arguments cannot
contain it. The CLI appends LF to every emitted line, including a match
at the end of an unterminated input. Empty input has no lines.

| Exit status | Meaning |
|---|---|
| 0 | At least one line matched and all inputs succeeded |
| 1 | No lines matched and all inputs succeeded |
| 2 | Invalid usage, allocation failure, line number overflow or I/O error |

Diagnostics go to stderr. A source error skips the rest of that input
and leaves the final status at 2. Later inputs are still searched.
Ordinary output streams immediately, so earlier lines can already be
visible. Counts are printed only after EOF and successful file close.
A stdout failure stops the command. A partial write can leave an
incomplete output line.

## Recursive search

`igrep -r` processes each operand in order. It visits a directory
depth-first, sorting the names in each directory by unsigned byte value.
Hidden entries are included. For example, `tree/a/z` precedes `tree/a-file`
because `a` sorts before `a-file`. Each discovered file gets a path prefix,
even if the directory contains just one file. A single explicit regular
file keeps its usual unprefixed output. Paths are written as raw bytes.

The walk skips `.`, `..`, symlinks and special files such as FIFOs.
This includes a final symlink given directly as an operand, even with a
trailing slash. Intermediate components of a command-line path use normal
process resolution. Below an open root, [`Dir.open_node`](../../docs/std/fs.md#directory-traversal)
refuses to follow links in any component. Without `-r`, opening an explicit
path still follows symlinks.

The [walker](../../examples/igrep/main.ingot) keeps the root directory
open and uses a [stack of owned paths](../../examples/igrep/paths.ingot).
It copies names before advancing the cursor and closes each subdirectory
before visiting its children. Descriptor and call stack usage stay bounded
as depth grows. Memory grows with pending paths and the current line.
On macOS the 1023-byte limit applies separately to the root operand
and each root-relative path. If a listing fails, paths already queued are still
searched and the final status is 2. An empty tree produces no counts and
returns 1 when searched alone.

## Traversal benchmark

Run the [benchmark](../../scripts/bench_igrep.py) from the repository
root with Python 3.9 or later.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_igrep.py --rounds 6
```

One optimized executable runs `-c level=warn` with an explicit list of
paths and `-r -c level=warn` on the same tree. Both modes read the same
128-byte log lines. Every eighth file has no matches. The script checks
exit status, stderr and every output byte against a Python reference.
It warms both modes, then alternates the order in six timed pairs.
Times include process launch, argument passing, file reads and output
capture. They exclude fixture generation, building the path list and
checking results.

Sample warm-cache results on an Apple M4 Pro, macOS 27.3.1, LLVM 22.1.8.
Times are medians. The last column is the median of the six individual
recursive-to-explicit time ratios.

| Tree | Explicit files | Recursive | Paired ratio |
|---|---:|---:|---:|
| 2,048 × 4 KiB | 46.59 ms | 72.68 ms | 1.558× |
| 16 × 4 MiB | 110.88 ms | 112.73 ms | 1.013× |

The small-file run spent about 26 ms more with traversal enabled. That
comparison includes sorting and descriptor-relative lookups. On the
larger files the timing ranges overlapped. These measurements describe
cached local reads and do not predict cold-storage performance.

## Using the library

For a package under `examples/`, add this dependency to `ingot.toml`.

```toml
[deps]
igrep = { path = "../../packages/igrep" }
```

```ingot
import igrep.Matcher;
import igrep.SearchErr;
import igrep.search;
import std.Env;
import std.io.WriteErr;
import std.mem.AllocErr;
import std.mem.Heap;

enum Failure { alloc: from AllocErr, search: from SearchErr }

pub fn main(env: &Env) -> void ! Failure {
    let matcher = try Matcher[Heap].init("TODO", env.heap);
    defer { matcher.deinit(); }
    let out = env.stdout;
    let emit = fn [out](number: u64, line: []u8) -> void ! WriteErr {
        try @format(out, "{}:{}\n", number, line);
    };
    _ = try search(&matcher, env.stdin, env.heap, emit);
}
```

[`Matcher[A]`](main.ingot) borrows the pattern and owns a Knuth–Morris–Pratt
prefix table. Building it takes linear time and space in the pattern length.
Empty and one-byte patterns need no allocation. `matcher.matches(bytes)`
takes linear time in the candidate length and retains no candidate bytes.
Reuse the matcher across inputs and call `deinit` once.

`search` accepts a `&Reader` such as `env.stdin` or [`file.reader()`](../../docs/std/fs.md).
It uses the supplied allocator for [split lines](../../docs/std/plan.md#buffered-line-reading).
The callback receives the line number and a slice valid for that call.
Copy the slice to keep its bytes. The result is the `u64` count of matching
lines. `SearchErr.line` wraps a read or allocation failure, `.write` reports
a callback error and `.overflow` reports a line number beyond `u64::MAX`.
On error, search stops and discards any unread prefetched bytes. The
caller remains responsible for closing an open file.
