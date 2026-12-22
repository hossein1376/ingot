# Reading files with `std.fs`

Pass `&Fs` to code that needs to open paths. Pass `&Reader` to a parser or
filter that only needs input. Both `env.stdin` and `file.reader()` supply
that interface. The caller keeps ownership of the file.

## Opening and closing

```ingot
import std.fs.CloseErr;
import std.fs.Fs;
import std.fs.OpenErr;
import std.io.ReadErr;

enum Failure {
    open: from OpenErr,
    read: from ReadErr,
    close: from CloseErr,
}

fn read_prefix(fs: &Fs, path: []u8, out: []mut u8) -> i64 ! Failure {
    let file = try fs.open(path);
    let n = file.read(out) catch e => {
        file.close() catch _ => {};
        fail .read(e);
    };
    try file.close();
    return n;
}
```

The example preserves the read error if both operations fail. After a
successful read it propagates any close error.

`fs.open(path)` returns `File ! OpenErr`. An open file is linear and
task-local. Move it to a new owner or call `file.close()` exactly once.
Close consumes the file even on `CloseErr.failed`. Retrying could close a
descriptor that the OS has already reused.

## Paths

Paths are borrowed `[]u8`. On the native macOS target, `open` copies the
bytes into a 1024-byte stack buffer and adds the terminating NUL. It does
no UTF-8 decoding and retains no borrow of the path. The process capability
accepts absolute paths and paths relative to the working directory. It
follows ordinary symlinks and opens read-only, without creating a file.

| `OpenErr` | Meaning |
|---|---|
| `.invalid_path` | Empty path or embedded NUL |
| `.too_long` | More than 1023 bytes on macOS, or the OS reported a name length limit |
| `.not_found` | Missing file or a prefix that is not a directory |
| `.denied` | Permission error, symlink loop or violation of the test directory restrictions |
| `.failed` | Other open or descriptor setup failure |

In [tests](env.md), `@test_env().env.fs` resolves relative paths from
the test's temporary directory, even if the process changes its working
directory. Pass `"input"` to open a fixture there. Absolute paths, `..`
components and symlinks anywhere in the path are denied. These rules
apply to the safe filesystem API. Unsafe foreign calls have direct
access to the process.

## Reading

`file.read(buf)` and `file.reader().read(buf)` use the same position and
return `i64 ! std.io.ReadErr`. Only `buf[..n]` holds new input. A positive
count can be short. Zero means EOF for a nonempty buffer. An empty buffer
always returns zero. Reading a directory into a nonempty buffer on macOS
fails with `.failed`. A borrowed reader cannot outlive the file or be used
after close.

The [macOS implementation](../../std/sys/macos.ingot) retries interrupted
opens and reads. Both are synchronous and can block the single worker.
See the [native test client](../../crates/driver/tests/data/fs_read/main.ingot)
for a complete read loop.

For [buffered line reading](plan.md#buffered-line-reading), pass
`file.reader()` to `LineReader[A].init`. Register the file's deferred close
first so the line reader's deferred `deinit` runs before it.
