# `itee`

The [Ingot library](main.ingot) copies binary data from one `&Reader`
to an optional borrowed `&Writer` and any number of named files.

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
