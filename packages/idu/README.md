# Directory usage

`idu` counts the apparent byte lengths of regular files under a path.
Sparse holes count toward the total. Each name for a hard-linked file
contributes its full size. Directories contribute no bytes.

## Library

`idu.serial(fs, path, alloc)` returns `Usage ! WalkErr`. Pass `env.fs`
and `env.heap` for a command-line program. The input itself contributes
to the counts.

| Field | What it counts |
|---|---|
| `bytes` | Sum of regular file lengths |
| `files` | Regular file entries, including empty files |
| `dirs` | Directories visited, including the root directory |
| `skipped` | Symlinks and special entries such as FIFOs |

All four counters are `u64`. `total.merge(part)` checks each addition
and leaves `total` unchanged if any counter would overflow.

The walk uses [entry metadata](../../docs/std/fs.md#inspecting-an-entry)
and never reads file contents. It resolves a command-line path using
the supplied `Fs` and keeps the root directory open. It queues relative
paths only for directories. Each new lookup beneath the root rejects
intermediate symlinks. The serial walker uses a fixed number of open
descriptors regardless of depth. Memory for pending paths depends on
the shape of the tree.

A changing tree can produce observations from different moments. If
a queued directory becomes a different kind of entry, opening it can
fail or return `.changed`. A lookup, read, close, allocation or overflow
error also fails the whole input. The caller never receives a partial
summary. Path limits apply to the input and to each queued relative path.

## Parallel traversal

`idu.parallel(fs, path, heap, jobs)` accepts 1 through 16 jobs, including
the caller. One job uses the serial walk. The library leaves the process
[dispatcher count](../../docs/std/sched.md#multiple-dispatchers) alone.
The caller handles a chain of single directories by itself. Once there
are independent subtrees, scoped tasks share a [borrowed directory
base](../../docs/std/fs.md#directory-traversal) and open their own cursors.

Each task works through a local stack of paths. It offers spare subtrees
to a channel holding at most `jobs - 1` paths. If the channel is full,
the task visits the path itself. A counter tracks active, queued and
in-flight subtrees. The sender counts an offer before publishing it and
undoes the increment if the offer fails. Receiving transfers that count
to the new owner. The last task to finish a subtree closes the channel
when the count reaches zero, waking idle tasks.

After an error the team closes the channel early, waits for every worker
and frees unvisited paths. When several operations fail concurrently,
the first error recorded can vary. The root stays open through the wait.
Cancellation is cooperative. `parallel` checks before starting and
before returning a successful total. With multiple jobs, workers also
check between directory visits. A scan already in progress can finish.

Run the library tests with `target/release/ingot test packages/idu`.
