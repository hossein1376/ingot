# Files and directories with `std.fs`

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

Paths are borrowed `[]u8`. `open` copies the bytes into a stack buffer
(1024 bytes on macOS, 4096 on Linux) and adds the terminating NUL. It does
no UTF-8 decoding and retains no borrow of the path. The process capability
accepts absolute paths and paths relative to the working directory. It
follows ordinary symlinks and opens read-only, without creating a file.

| `OpenErr` | Meaning |
|---|---|
| `.invalid_path` | Empty path or embedded NUL |
| `.too_long` | More than 1023 bytes on macOS or 4095 on Linux, or the OS reported a name length limit |
| `.not_found` | Missing file or a prefix that is not a directory |
| `.denied` | Permission error, symlink loop or violation of the test directory restrictions |
| `.failed` | Other open or descriptor setup failure |

In [tests](env.md), `@test_env().env.fs` resolves relative paths from
the test's temporary directory, even if the process changes its working
directory. Pass `"input"` to open a fixture there. Absolute paths, `..`
components and symlinks anywhere in the path are denied by `Fs`. These
rules apply to the safe filesystem API. Unsafe foreign calls have direct
access to the process.

## Reading

`file.read(buf)` and `file.reader().read(buf)` use the same position and
return `i64 ! std.io.ReadErr`. Only `buf[..n]` holds new input. A positive
count can be short. Zero means EOF for a nonempty buffer. An empty buffer
always returns zero. Reading a directory into a nonempty buffer on macOS or Linux
fails with `.failed`. A borrowed reader cannot outlive the file or be used
after close.

The [POSIX implementation](../../std/sys/posix.ingot) retries interrupted
opens and reads. Open runs on the calling worker. Reads with other tasks
present [park the caller](sched.md#file-and-stream-io). A `.canceled`
result can leave the position advanced and a prefix of the buffer changed.
See the [native test client](../../crates/driver/tests/data/fs_read/main.ingot)
for a complete read loop.

For [buffered line reading](plan.md#buffered-line-reading), pass
`file.reader()` to `LineReader[A].init`. Register the file's deferred close
first so the line reader's deferred `deinit` runs before it.

## Positional reads

`fs.open_read_at(path)` opens a regular file as a linear `ReadAtFile`.
It uses the same path resolution as [`open_node`](#directory-traversal).
Directories, special files and final symlinks give `OpenErr.failed`.
A test root denies symlinks with `.denied`. The handle retains no
borrow of the path.

`ReadAtFile` is `Send` and `Sync`. Several scoped tasks can borrow the
same file and read independent offsets. Each supplies its own mutable
buffer. A single owner calls `close` once, after the borrows end. A
failed close consumes the file. The existing `File` with a shared
cursor stays task-local.

- `file.regular_file()` returns `?std.io.FileId ! std.io.ReadErr`.
  Pass the identity to `Writer.same_file` before streaming output to
  reject an alias, including a hard link. Keep the file open through
  the comparison.
- `file.size()` returns `i64 ! std.io.ReadErr`. It queries the current
  length each time. Other writers can change the contents or length
  between calls. Opening a file does not freeze its contents.
- `file.read_at(offset, buf)` reads from the absolute byte offset without
  changing a cursor. The offset must be nonnegative and `offset + buf.len`
  must fit in `i64`, even if the file is shorter. Invalid ranges fail
  before any OS read. An empty buffer at a valid offset returns zero
  unless the task-aware call observes cancellation.
- A positive result initializes the prefix `buf[..n]` and may be short.
  Advance the offset by `n`. With a nonempty buffer, zero signals EOF.
  If a caller promised a specific byte count, early EOF is truncation.

`read_at` returns `i64 ! std.fs.ReadAtErr`. It can fail with `.failed`
or `.canceled`. On both platforms, [I/O workers](sched.md#file-and-stream-io)
run `pread` and retry interruptions. If the queue fills, the calling task
parks until there is space or its scope is canceled.

Once submitted, a read holds the file and buffer until the worker has
finished with them. Cancellation can delay a join while the read drains.
A canceled read can leave bytes in the buffer. Use the returned count
only on success. To race a read against a deadline, put the call in a
child task, select on `Task.wait` and a timer, then join the child.

`read_at_sync(offset, buf)` uses the same range checks and returns
`i64 ! std.io.ReadErr`. It ignores cancellation, runs the system call
directly and can block the entire scheduler. Open, size and close also run on the calling
worker. Neither positional method allocates a payload buffer.

## Writing

Each operation accepts a byte path and returns `WriteFile ! CreateErr`.
The handle is linear and task-local. It retains neither the path nor `Fs`.

| Operation | Existing file | Missing file |
|---|---|---|
| `fs.create_new(path)` | Fail with `.exists` | Create exclusively |
| `fs.open_write(path)` | Start at offset zero, preserve existing contents | Create |
| `fs.create(path)` | Truncate at open | Create |
| `fs.append(path)` | Append at the end on each OS write | Create |

The same path limits and test roots apply as for reading. The final
`openat` requests permissions `0666` subject to the process umask
for new files. Exclusive creation does not follow a final symlink.
Process `create` and `append` follow ordinary symlinks. Test roots
prohibit traversal through symlinks. No operation creates parent
directories. `CreateErr` includes the errors listed under [Paths](#paths),
plus `.exists` and `.is_dir`.

`file.writer()` lends an `&Writer` for `write_all`, `@format` and
[buffered output](plan.md#buffered-output). Finish or discard each buffered
wrapper before closing the handle. This function preserves a write error
even if cleanup also fails.

```ingot
import std.fs.CloseErr;
import std.fs.CreateErr;
import std.fs.Fs;
import std.io.WriteErr;

enum SaveErr {
    create: from CreateErr,
    write: from WriteErr,
    close: from CloseErr,
}

fn save(fs: &Fs, path: []u8, bytes: []u8) -> void ! SaveErr {
    let file = try fs.create_new(path);
    {
        errdefer { file.close() catch _ => {}; }
        try file.writer().write_all(bytes);
    }
    try file.close();
}
```

`close` consumes the handle even on error. A failed write can leave a
prefix in the file. A single `write_all` may issue several OS writes and
can interleave with another appender. Closing provides no durability
guarantee. [Task-aware writes](sched.md#file-and-stream-io) can report
`.canceled` after writing some or all of the bytes. Opening, truncating
and closing a file still run on the calling worker.

### Checking for the same file

When copying to a named file, truncating at open can erase the input.
Use `input.regular_file()` on a `&Reader` to obtain `?FileId ! ReadErr`
once. Keep the input open during comparisons. Open the destination with
`fs.open_write`, then call `file.writer().same_file(id)`. This works
through buffered writers without flushing them. It returns `false` for
non-regular streams and reports inspection failures through `WriteErr`.
On both platforms it compares the device and inode of the open descriptors, so
hard links and paths resolved through symlinks work too.

`writer.is_regular_file()` returns `bool ! WriteErr` and looks through
buffered writers without flushing. The [JSON Lines validator](../../examples/jsonlcheck/main.ingot)
uses it to skip checking every input for aliases when stdout is a pipe.

If the check succeeds and the files differ, `file.truncate_regular()`
can clear a regular destination before the first write. This takes
`&mut WriteFile`, preserves the current offset and leaves pipes and
other non-regular destinations alone. [`itee`](../../packages/itee/main.ingot)
also checks append destinations to avoid extending its input indefinitely.

## Inspecting an entry

`fs.metadata(path)` and `dir.metadata(relative)` return `Metadata ! OpenErr`.
They inspect the final entry without following it or opening it for I/O.
This works for a FIFO even when no other process has opened the pipe.

| Result | Meaning |
|---|---|
| `.file(bytes)` | Regular file with nonnegative apparent length in bytes (`i64`), including holes in sparse files |
| `.dir` | Directory |
| `.symlink` | Symbolic link, including a dangling link |
| `.other` | Any other entry, such as a device, socket or FIFO |

The process `Fs` follows intermediate links. A `Dir` rejects intermediate
links, absolute paths and `..`. The test `Fs` also rejects final links
with `.denied`. As with [directory traversal](#directory-traversal),
a trailing slash on a regular file produces `.not_found` and a trailing
slash on a link never makes the lookup follow it.

The result is a copy. It holds no handle and gives no guarantee about a
later open. Use [positional reads](#positional-reads) when a size and the
data must refer to the same open file.

## Directory traversal

`fs.open_node(path)` returns `Node ! OpenErr`. Match all three variants.

| Result | What the caller owns |
|---|---|
| `.file(file)` | An open regular file. Read it as above and call `file.close()`. |
| `.dir(dir)` | A linear, task-local directory with its own cursor. Call `dir.close()` once, even after an enumeration error. |
| `.other` | No handle. The final component is a symlink or a special file such as a FIFO. |

The process `Fs` resolves intermediate components normally. A trailing
slash on a regular file produces `.not_found`. A final symlink still yields
`.other` with a trailing slash. The test `Fs` returns `.denied` for symlinks
even at the end.

`dir.next()` takes `&mut Dir` and returns `?[]u8 ! ReadErr from self`.
Each successful step borrows one name in native order, without a path
prefix or terminating NUL. It skips `.` and `..` and includes hidden
names. `.none` means EOF. A read failure produces `ReadErr.failed`.
The [borrow ends at last use](../../conformance/borrows/directory_loop.ingot).
Copy the bytes to keep the name across calls or to pass it back to the
same directory. A [live alias](../../conformance/borrows/directory_entry.ingot)
prevents advancing or closing the cursor.

`dir.open_node(relative)` returns the same variants, resolving from the
open directory. It denies absolute paths, `..` components and intermediate
symlinks. A final symlink yields `.other`. A returned handle is independent
of its parent. [`igrep`](../../examples/igrep/main.ingot) uses this to
resolve queued paths beneath one open root. A listing is not a snapshot.
Entries can disappear or change between listing and opening.

`dir.base()` returns a copyable `DirBase` borrowed from the open directory.
Its only operation, `base.open_node(relative)`, uses the same lookup rules
as `dir.open_node`. Scoped tasks can share the base and open independent
handles. The cursor stays with the task that owns `Dir`. While a task has
the base, its owner cannot advance or close the directory. End the scope
before reusing the cursor.

[`std.sys.posix`](../../std/sys/posix.ingot) checks the
kind with `fstatat` before opening, uses a nonblocking open that refuses a
final symlink and checks the descriptor with `fstat`. Parent paths under
a directory use `O_NOFOLLOW_ANY` and `O_RESOLVE_BENEATH` on macOS. Linux
opens each intermediate component with `O_PATH | O_NOFOLLOW`, checks that
the descriptor names a directory and resolves the next component relative
to that descriptor. The last open uses `O_NOFOLLOW`. `fdopendir`
takes ownership on success. `readdir` lends its buffer to `next` and
`closedir` consumes the stream even on error. This code depends on the
native `stat` and `dirent` layouts. All operations run on the calling worker.
