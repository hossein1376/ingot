# `itee`

The [Ingot library](main.ingot) copies binary data from one `&Reader`
to an optional borrowed `&Writer` and any number of named files.

## Command-line use

The [CLI](../../examples/itee/main.ingot) reads stdin and copies each
chunk to stdout and every named file. With no operands it copies to
stdout alone. It preserves binary data and forwards short reads without
waiting for a full 256 KiB block.

```text
itee [-a|-n] [--] [FILE ...]
```

```sh
target/release/ingot build examples/itee -o target/itee
printf 'first\n' | target/itee -n target/a.log target/b.log
printf 'more\n' | target/itee -a target/a.log target/b.log
```

By default, `itee` creates missing files and truncates existing regular
files before copying. Use `-a` to append or `-n` to create exclusively.
Repeated identical flags are allowed. Mixing the two is a usage error.
The first operand or `--` ends option parsing. A lone `-` names a file.
Passing the same file twice opens it twice, so `-a` appends each chunk twice.

A destination that aliases a regular input file is skipped. This includes
hard links and redirected stdout. Shell redirection with `>` can already
have truncated a destination before `itee` starts. Supply output operands
directly when relying on this check.

Each failed destination gets a diagnostic on stderr. Healthy destinations
keep receiving input. A file may be empty or partially written after an
error. The CLI does not synchronize data to persistent storage.

| Status | Meaning |
|---:|---|
| 0 | All destinations succeeded. |
| 2 | The byte count would overflow. |
| 3 | Reserving space for the destinations failed. |
| 4 | Invalid options. |
| 5 | At least one destination failed, including a close error or an input alias. |
| 6 | Failed to read or inspect stdin. This takes precedence over output errors. |

## Using the library

From a package under `examples/`, add a path dependency.

```toml
[deps]
itee = { path = "../../packages/itee" }
```

```ingot
import itee.OutputErr;
import itee.TeeErr;
import itee.tee;
import std.Env;

fn duplicate(env: &Env, paths: [][]u8) -> u64 ! TeeErr {
    var scratch: [65536]u8 = @zero;
    let stderr = env.stderr;
    let report = fn [stderr, paths](index: ?i64, error: OutputErr) {
        let name = match index {
            .some(i) => paths[i],
            .none => "stdout",
        };
        @format(stderr, "{}: {}\n", name, error) catch _ => {};
    };
    return try tee(
        env.stdin, .some(env.stdout), env.fs, paths, .exclusive,
        &mut scratch[..], env.heap, report,
    );
}
```

Choose `.truncate`, `.append` or `.exclusive` for all paths. Each operand
is an independent destination. The caller owns both borrowed streams
and must finish any buffered writer. `tee` owns and closes all files
it opens. With no paths it uses [`std.io.copy`](../../docs/std/plan.md#stream-copy).

## Transfer and failure semantics

- Empty scratch or no destinations fail before I/O. The library reserves
  space for the file handles before opening any paths. A reservation failure
  leaves existing files untouched. There is no allocation in the copy loop.
- Each successful read is offered to stdout first, then to the remaining
  files in operand order. Writes are synchronous. A slow destination delays
  the next read. The success count is input bytes, independent of the number
  of destinations.
- [Regular input aliases](../../docs/std/fs.md#checking-for-the-same-file)
  are refused before truncation or writing. Exclusive creation refuses
  any existing name. No rollback is attempted after a destination changes.
- The callback receives `.none` for stdout or the original zero-based
  path index, even after earlier removals. `OutputErr` distinguishes
  `.open`, `.same_file`, `.write` and `.close`. A failed write can leave a
  prefix. That destination is retired immediately and never retried.
  A close failure is reported separately.
- Healthy destinations continue through EOF. When the last fails,
  reading stops. `TeeErr.output` records any destination failure. A read
  error or count overflow ends the transfer and takes precedence. Cleanup
  still attempts every outstanding close.

## Benchmark

Run the [benchmark](../../scripts/bench_itee.py) on macOS with Python 3.9
or later from the repository root.

```sh
cargo build --locked --release --bin ingot
python3 scripts/bench_itee.py
```

The benchmark sends 4 MiB plus 13 deterministic bytes to stdout and 0,
1, 4 or 16 additional files. All streams use cached regular files. Every
run starts with an empty stdout file and absent named destinations.
Timings include launch, file creation, copying and exit. They exclude
setup, cleanup and verification. The script checks status, stderr and
every byte of every output, including warm-ups and instrumentation runs.
There is no `fsync`. Pipes, terminals and sustained disk writes can give
different results.

Eight timed rounds after one warm-up per command, with balanced order,
on an Apple M4 Pro running macOS 27.3.1 with LLVM 22.1.8. Each cell gives
median elapsed milliseconds and input MiB/s. The optimized Ingot builds
differ only in the CLI's scratch size.

| Additional files | `/usr/bin/tee` | `itee` 4 KiB | `itee` 64 KiB | `itee` 256 KiB |
|---:|---:|---:|---:|---:|
| 0 | 3.07 / 1,301 | 4.83 / 829 | 2.04 / 1,957 | 1.89 / 2,118 |
| 1 | 4.97 / 805 | 8.30 / 482 | 2.76 / 1,447 | 2.43 / 1,645 |
| 4 | 9.77 / 410 | 17.01 / 235 | 4.22 / 947 | 3.41 / 1,174 |
| 16 | 29.86 / 134 | 53.92 / 74 | 10.04 / 398 | 7.72 / 518 |

The CLI uses 256 KiB because it led at every output count in repeated
runs. At 16 files plus stdout, the 4, 64 and 256 KiB builds issued
17,425, 1,105 and 289 write attempts, respectively. Separate builds
counted calls in temporary copies of `std`. The system command was
uninstrumented. Peak RSS measured with `wait4` on warm-up was 1,440,
1,472 and 1,664 KiB respectively, versus 1,024 KiB for the system command
at 16 files. Library callers can choose a smaller buffer.
