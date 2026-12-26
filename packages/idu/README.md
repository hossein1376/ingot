# Directory usage

`idu` counts the apparent byte lengths of regular files under a path.
Sparse holes count toward the total. Each name for a hard-linked file
contributes its full size. Directories contribute no bytes.

## Command line

```sh
target/release/ingot build examples/idu -o target/idu
target/idu packages examples
target/idu --jobs 4 --counts .
```

The [command](../../examples/idu/main.ingot) accepts
`idu [--jobs N] [--counts] [--] [PATH ...]`. Give each option at most
once, before the first path. Use `--` before a name starting with a dash.
With no paths it walks `.`. The default is one job. `--jobs N` requests
up to 16 tasks and the same number of cooperative dispatchers.

Each successful input produces one line, in argument order. The fields
are tab-separated. The default is `bytes path`. With `--counts` the
fields are `bytes files dirs skipped path`. Path bytes are printed
verbatim, including tabs or newlines in filenames.

The exit status is 0 on success. An input error prints a diagnostic,
skips that input and continues with status 1. A usage error or failure
writing standard output stops the command with status 2.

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

## Measuring directory walks

Run `python3 scripts/bench_idu.py --rounds 7` after building the release
compiler. The [benchmark](../../scripts/bench_idu.py) uses an optimized
binary. It verifies all four counters against a separate filesystem walk
and measures process launch through exit. Each configuration warms up
once. Timed rounds alternate job order and report median elapsed time,
total CPU time and peak resident memory.

With 8,192 generated files plus two names for one extra file, the
following were median elapsed times in milliseconds over seven runs.
The Linux run used the same trees and a four-vCPU x86-64 Apple container
under Rosetta. These figures describe cached metadata on the two local
filesystems.

| Host and tree | 1 job | 2 jobs | 4 jobs | 8 jobs |
|---|---:|---:|---:|---:|
| M4 Pro, balanced | 24.14 | 14.67 | 9.69 | 10.91 |
| M4 Pro, skewed | 26.07 | 16.22 | 12.90 | 11.01 |
| Linux VM, balanced | 14.87 | 15.58 | 17.12 | 20.92 |
| Linux VM, skewed | 16.53 | 15.84 | 18.11 | 19.85 |

On the balanced tree, moving from one job to four increased CPU time
from 23.63 to 29.91 ms on the Mac and from 13.81 to 20.11 ms in Linux.
Peak memory grew from 1.55 to 1.75 MiB and 2.79 to 3.16 MiB respectively.
Keep the serial default for a single flat directory. There is no subtree
to share. For larger trees, measure on the intended filesystem.
