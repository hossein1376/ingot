# Execution profile counters

[ProfileCounts.v](ProfileCounts.v) models a single profiling run. A native
thread starts with a zero thread-local index. At its first active hit it
reserves the next row in `1..K` or records the sentinel `K+1` to use row
zero. This also works with `K = 0`. A thread ID denotes one thread lifetime.

* `assign`, `routing` and `private` show that assignments stay fixed, each
  positive row has at most one owner, and only exhausted registrations
  share row zero. Exiting a thread never recycles its assignment.
* `padding` and `layout` bound offsets in 64-bit words and separate distinct
  row/site pairs when rows are rounded up to a multiple of 128 bytes.
* `ownership` accounts for each cell by filtering the hit history using the
  final assignments. `snapshot` sums all rows, including zero. For any finite
  interleaving it gives the sum of the site's weights modulo `2^64`. Weights
  include unit hits and requested byte counts. `overflow` checks wrapping
  additions by two overflow threads alongside a private row and a second site.
* `unused` proves that every row above the last reservation stays zero.
  Thus `snapshot_used` gives the same total for the [runtime loop](../../std/sys/posix.ingot)
  over rows zero through `profile.next` inclusive, even when no thread registered.

The [instrumentation](../../crates/codegen/src/profile.rs) must supply valid
sites, weights, sufficient zeroed storage and representable index arithmetic.
The model linearizes a successful reservation at its bounded compare/exchange
and treats failed retries as stuttering. It assumes fresh thread-local storage
and no reentry during assignment. Each counted hit performs one atomic add,
including on private rows. The model assumes atomic modification order per
cell and a snapshot after all writers have stopped and their updates to both
`profile.next` and the counters are visible. Normal exit takes the snapshot
after dispatcher, service and kernel helper joins. Disabling probes alone
cannot establish that condition.

The proof covers completed active hits. It does not verify probe placement,
the target memory model, thread joins, crash recovery or file serialization.
