# `isort`

The [library](main.ingot) collects byte lines from one or more streams
and sorts them together in memory. A line ends at LF or at the end of
its input. Empty input contributes no rows, a lone LF contributes one
empty row, and a trailing LF adds no extra row. CR, zero bytes and
invalid UTF-8 are data. Every output row ends in LF.

## Command-line use

```text
isort [-ru] [--] [FILE ...]
```

```sh
target/release/ingot build examples/isort -o target/isort
printf 'pear\nkiwi\npear' | target/isort -u
# kiwi
# pear
printf 'banana\n' | target/isort -r first.txt - last.txt
```

The [CLI](../../examples/isort/main.ingot) reads stdin when given no
files. Each `-` operand reads stdin from its current position. Each file
is a separate input. All lines participate in one unsigned byte ordering.

| Option | Effect |
|---|---|
| `-r` | Write in descending order. |
| `-u` | Write each distinct line once across all inputs. |
| `--` | End option parsing. The first operand also ends option parsing. |

Flags can be combined or repeated. Use `-- -r` for a file named `-r`
and `./-` for a file named `-`. The sort ignores locale settings and
performs no numeric conversion. All records must fit in memory.

The CLI stops at the first failed input and closes each file it opens.
It starts writing only after every input and close has succeeded.
Output uses a 64 KiB buffer. A write or final flush failure may leave
a prefix on stdout. Diagnostics go to stderr.

| Status | Meaning |
|---:|---|
| 0 | All input and output succeeded. |
| 3 | Allocation failed. This takes precedence over a simultaneous close failure. |
| 4 | Invalid option. |
| 5 | Writing or flushing stdout failed. |
| 6 | Opening, reading or closing an input failed. |

## Using the library

From a package under `examples/`, add a path dependency.

```toml
[deps]
isort = { path = "../../packages/isort" }
```

```ingot
import isort.Lines;
import std.Env;
import std.mem.Heap;

pub fn main(env: &Env) -> u8 {
    var lines = Lines[Heap].init(env.heap);
    defer { lines.deinit(); }
    lines.read(env.stdin) catch _ => { return 6; };
    // Ascending order, one copy of each distinct line.
    lines.write_sorted(env.stdout, false, true) catch _ => { return 5; };
    return 0;
}
```

- `read(input)` appends one stream through EOF. It copies each line
  before advancing the [line reader](../../docs/std/plan.md#buffered-line-reading).
  Close a file as soon as `read` returns. A missing final LF never joins
  its last line to the next file's first line.
- `len()` counts all stored lines, including duplicates. If `read` fails
  with `LineErr.read` or `LineErr.alloc`, the collection still owns every
  successfully appended line. The reader may have read ahead. Retrying
  from the current position can lose data.
- `write_sorted(output, reverse, unique)` sorts by [unsigned byte order](../../docs/std/str.md#decisions).
  A shorter prefix comes first. Reverse walks the order backwards.
  Unique emits one row from each run of byte-identical lines. Neither
  flag removes any rows, so the caller can write the same collection
  again. A `WriteErr` can leave a prefix in the output. The caller
  finishes any buffered writer.
- `deinit()` releases each owned string and the list storage, including
  after a partial read or write. Readers and writers belong to the caller.

For `n` rows with `b` bytes of content, the heap holds O(b + n) data.
[Sorting](../../docs/std/plan.md#sorting) takes O(n log n) comparisons
and constant extra space. A comparison can scan the entire common prefix.
The collection keeps duplicates in memory even when writing unique rows.

```sh
target/release/ingot test packages/isort
target/release/ingot test --opt packages/isort
```

## Benchmark

Run the [benchmark](../../scripts/bench_isort.py) from the repository
root on macOS with Python 3.9 or later.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_isort.py --lines 65536 --rounds 6
```

The optimized CLI and `/usr/bin/sort` run without flags under `LC_ALL=C`.
Both read the same cached file through stdin and write stdout to a fresh
file. Timings include process startup through exit and exclude file setup,
verification and cleanup. There is no `fsync`. Every run checks the exit
status, stderr and every output byte against Python's unsigned byte order.

The first three inputs use the same 65,536 random 16-byte hex keys.
The duplicate workload draws from 64 of those keys. The two long-line
inputs attach 512 identical bytes to the same 4,096 keys. The binary
workload has 65,536 records of length 0–64, with embedded LF replaced by
NUL. The generator uses seed 42.

Results on an Apple M4 Pro, macOS 27.3.1, LLVM 22.1.8. After one warm-up
per command, six timed pairs alternated which command ran first. Each
timing cell gives median milliseconds and input MiB/s. The final column
gives warm-up peak RSS in KiB, measured by `wait4`.

| Input | `sort` ms / MiB/s | `isort` ms / MiB/s | RSS `sort` / `isort` |
|---|---:|---:|---:|
| Random | 10.61 / 100.2 | 16.18 / 65.7 | 8,880 / 5,696 |
| Sorted | 8.50 / 125.1 | 11.18 / 95.0 | 6,096 / 5,696 |
| Reversed | 8.71 / 122.0 | 11.85 / 89.7 | 6,096 / 5,696 |
| Duplicates | 11.74 / 90.5 | 15.20 / 69.9 | 6,448 / 5,696 |
| Common suffix | 3.51 / 588.1 | 3.95 / 523.5 | 4,240 / 4,400 |
| Common prefix | 5.13 / 402.4 | 19.51 / 105.9 | 4,256 / 4,400 |
| Binary | 13.76 / 149.8 | 18.20 / 113.2 | 7,536 / 7,248 |

A separate untimed build counts `Str.cmp` calls and nonzero `Heap.alloc`
requests in a temporary copy of `std`. The random input took 1,894,776
comparisons and 65,553 allocations. Both long-line cases took 85,706
comparisons and 4,109 allocations. Moving the shared bytes from the end
to the beginning increased median `isort` time by 4.9×. The
[native slice comparison](../../crates/codegen/src/lib.rs) compares
elements one by one. This pair of inputs can measure the effect of a
specialized unsigned byte comparison.
