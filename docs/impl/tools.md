# Tool protocol

How every `ingot` command is invoked and what it prints in `--json` mode. Agents drive
the compiler through this interface, and editor integrations are adapters over it, so
it is specified as carefully as the language.

Section 33 of the specification lists the commands. This file fixes their output.

## 1. Conventions

* **JSON Lines.** With `--json`, a command writes one JSON object per line to standard
  output, UTF-8, no pretty-printing. Nothing else is written to standard output.
* **Every line has a `type`.** A consumer dispatches on it and ignores types it does not
  know.
* **The last line is always a `summary`.** In an [incremental build session](#incremental-builds) this rule applies per request. If it is missing, the command crashed.

  ```json
  {"type":"summary","command":"check","ok":false,"protocol":1,"errors":3,"ms":41}
  ```

* **Exit status.** 0 when `ok` is true, 1 when the command ran and found problems, 2 when
  the compiler itself failed. A consumer should trust `ok`, not the absence of lines.
* **Failures.** A command that stops before doing its work, with status 2, for a reason
  it can name (a path that does not exist, a command or option that is not written yet)
  writes `{"type":"error","message":M}` and then its summary, with `ok` false. Only a
  crash leaves the summary out.
* **Compatibility.** `protocol` is 1. Within a protocol version, fields are added but
  never removed, renamed or given another type. Consumers must ignore unknown fields.
* **Paths** are relative to the package root and use `/` on every system. When `PATH`
  is a single file inside a package (an `ingot.toml` in its directory or an ancestor),
  the package is checked and only the diagnostics of that file are printed; paths stay
  relative to the package root. `build`, `test`, `bench` and `asm` print all
  diagnostics because an error anywhere in the package stops the build.
  A file with no manifest above it is a package of its own. Its name is the
  file's stem, its root is the containing directory and its only dependency
  is `std`. It has one module and uses bare file names for paths. A stem
  that is not a value identifier is made one: uppercase ASCII is lowered, every other
  character that cannot be in an identifier becomes `_`, a leading digit gets a `_`
  before it, and a keyword or type name gets a `_` after it (`my-tool.ingot` is
  `my_tool`, `test.ingot` is `test_`).
* **Positions** are objects `{"line":L,"col":C,"offset":O}`: line and column are
  1-based, the column counts bytes, and `offset` is the 0-based byte offset in the file.
  A **span** is `{"file":F,"start":P,"end":P}`, half-open. Offsets are there so that an
  edit can be applied without counting lines.
* **A position argument** on the command line is `FILE:LINE:COL`. It selects the token
  that contains that byte, or the one that ends there.
* **Names** of items are written as full paths: `pkg.module.Type.method`.
* Without `--json` a command prints text meant for a person. That text is not specified
  and must not be parsed.
* **Determinism.** The same inputs give the same lines in the same order, except for
  measurements (`ms`, `timings_ns`, `llvm_ns`, `ns_per_iter`, `cycles_per_iter` and `instructions_per_iter`)
  and the `seed` that `ingot test` draws when `--seed` is not given.

### Compiler timings

Use `ingot check --timings` or `ingot build --timings` to see where the
compiler spends time. The table on stderr uses milliseconds. With `--json`
the final summary instead gains one `timings_ns` object whose values are
integer nanoseconds. The usual `ms` field keeps its existing meaning. The
option works with `--fast`, `--emit=obj`, `--incremental` and executable `--profile` builds.
Only [execution profiles](#execution-profiles) instrument the program.

The compiler measures elapsed wall time with a monotonic clock. Each
interval belongs to one phase, including time waiting for subprocesses.
Repeated visits add to the same key, including all targets in a single
`check --all-targets` command. Skipped phases report zero. If the command
fails, its summary includes work so far, including the incomplete phase.

| Key | Work measured |
|---|---|
| `load` | Read package graphs, manifests, dependencies and standard library sources, verify the implicit library digest during builds and revalidate inputs for editor requests |
| `cache` | Session snapshot lookup and retention, validation of cached parses, preparation, restoration and saving of reusable bodies and graphs |
| `parse` | Lexing, parsing and preparing new or [shared syntax trees](pipeline.md#sharing-parsed-syntax) for resolution |
| `resolve` | Matching and loading the [embedded standard library](pipeline.md#reusing-the-resolved-standard-library), selecting target branches, resolving names and imports, and building the resolved tree |
| `declarations` | Signatures, properties, layouts and declaration checks across the graph |
| `typecheck`, `cfg`, `ownership`, `removal` | Body checking, control-flow lowering, ownership analysis and guaranteed check removal on the checked packages, including their dependencies |
| `std_typecheck`, `std_cfg`, `std_removal` | Corresponding separate work on the implicit standard library. A check can type library bodies on demand during specialization. A build also lowers them and removes checks. When checking std itself the ordinary package keys apply. |
| `specialization` | Instance discovery and checking, worker classification and native instance collection, including generated helper dependencies |
| `ir` | Native lowering and LLVM IR generation, including source debug metadata |
| `toolchain` | Locating the pinned compiler and checking Linux link requirements when needed |
| `llvm` | Writing the LLVM input, compiling objects and verifying Clang's version. In build sessions this includes partitioning, object lookup and reuse. On M4 this includes any overlapping stack-switch assembly, counted once as elapsed time. |
| `link` | Linking the executable, including any SDK lookup performed by the link driver and stack-switch assembly on Linux |
| `debug` | Running `dsymutil` for the macOS debug bundle. Embedded ELF debug information needs no separate step. |
| `other` | Remaining time through the timing snapshot, including compiler setup, diagnostic processing and artifact publication |
| `total` | Sum of the preceding intervals for this command or request |

When a build reaches LLVM, the indented rows under `llvm` break down
that phase. In JSON the sibling object `llvm_ns` sums to
`timings_ns.llvm`. Count that time only once in the total.

| Key | Elapsed time |
|---|---|
| `inline` | Run the mandatory inliner before splitting the module |
| `extract` | Extract a unit and read its bitcode |
| `reuse` | Match and stage retained object bytes |
| `compile` | Compile a unit or the whole module |
| `assembly` | Wait for macOS stack-switch assembly after object work finishes |
| `other` | Remaining LLVM time, including tool checks, staging and worker coordination |

For concurrent units, only the last unit to finish contributes its
extraction, reuse and compilation times. For example, a build may reuse two
objects and report zero reuse time if it waits longest for a third unit to
compile. Read `objects` in the [session summary](#incremental-builds) for
the actual counts. Linux stack-switch assembly runs in the link step.

When a build checks the implicit standard library, `--timings` also reports
body counts. With `--json` these are in a separate `std_bodies` object on
the summary. A request that skips checking omits this object. Each source
definition counts once per stage. Nested closure
and parallel-loop graphs count with their containing body. Different
generic instantiations of the same definition share one count.

| Key | Bodies counted |
|---|---|
| `typed` | Bodies visited by standard-library type checking |
| `lowered` | Bodies successfully lowered to control-flow graphs |
| `removal` | Bodies processed by the check-removal pass |
| `needed` | Bodies collected for native code, including callbacks, runtime functions and dependencies of generated helpers |

Compare counts on successful builds. With the [verified implicit library](pipeline.md#implicit-standard-library),
the compiler types all bodies and lowers them on first use. A change to
the library sources or manifest restores eager lowering so unused bodies
still get diagnostics.

A failed build reports only completed work. The `needed` count stays zero
until native collection finishes. It precedes LLVM optimization, which may
inline or eliminate functions.

## 2. Checking and fixing

### `ingot check [PATH] [--target T | --all-targets] [--timings]`

Runs the front end, ownership checker and [instance discovery](pipeline.md#6a-instance-discovery-phase-11a)
(phases 1 to 10 and 11a). `PATH` is a package directory or a single file.
The default is the current package.

```json
{"type":"diagnostic","code":"E1104","name":"move_while_borrowed",
 "message":"`buf` is moved while it is borrowed",
 "span":{"file":"src/io.ingot","start":{"line":41,"col":18,"offset":1203},"end":{"line":41,"col":21,"offset":1206}},
 "related":[{"role":"borrow","span":{...}},{"role":"later_use","span":{...}}],
 "fixes":[],
 "targets":["aarch64-macos-m4"]}
```

* Codes, names, roles and fixes are defined in [diagnostics.md](diagnostics.md).
* `targets` lists the targets on which the diagnostic occurs. With `--all-targets` an
  identical diagnostic on several targets is one line with several entries.
* Summary fields: `errors`, `files`, `targets`.
* At a workspace root, `check` runs over every member (and the root, if it is a
  package) and prints one sorted list of diagnostics; `files` counts each file once.

### `ingot fix [PATH] [--dry-run]`

Applies fixes until a round applies nothing, then reports what is left.

```json
{"type":"edit","code":"E0312","span":{...},"text":"let","round":1}
{"type":"diagnostic", ...}
{"type":"summary","command":"fix","ok":false,"protocol":1,"applied":4,"rounds":2,"errors":1}
```

* `edit` lines are in the order applied. With `--dry-run` the files are not written and
  the lines show what would be done.
* `ok` is true only if no diagnostic remains.

### `ingot explain CODE | --all`

```json
{"type":"explain","code":"E1003","name":"linear_not_consumed",
 "condition":"a linear value is still owned at an exit of its scope on some path",
 "sections":["10","11"],
 "bad":"...source...","good":"...source...","fix":"inserts a defer when exactly one consuming function applies"}
```

Everything comes from two sources the compiler embeds when it is built, so the answer
cannot drift from them: the code's row in [diagnostics.md](diagnostics.md) and the
conformance suite.

* `name` and `condition` are the row's name and "Reported when" column (for a trap, its
  "Raised by" column), as plain text: Markdown backticks and emphasis are removed.
* `fix` is the row's "Fix" column, absent when the column is `—`. A trap has none.
* `sections` is the union of the `//! section:` headers of every conformance test that
  marks the code, sorted as section numbers (`2` before `10`, `33` before `33.2`).
* `bad` is the text of the first `reject` test, in byte order of its path, that marks
  this code and no other and has a `.fixed.ingot`, or else of the first that marks this
  code and no other; for a trap, the first `trap` test that marks it. `good` is the
  `.fixed.ingot` of that test, when it has one. Directive lines are removed from both.
  Each is absent when there is no such test.
* A retired code (its row says **retired**) has `"retired":true` and its row's text as
  `condition`.
* `--all` prints one line per code in catalog order. A code that is not in the
  catalog is a failure (§1).

### `ingot fmt [PATH] [--check] [--stdin]`

* Default: rewrites files in place and prints one `{"type":"formatted","file":F}` per
  file changed.
* `--check`: writes nothing and prints `{"type":"unformatted","file":F}` per file that
  would change. `ok` is false if there is any.
* `--stdin`: reads one file from standard input and writes the formatted text to
  standard output with no JSON. A file with a lexical or syntax error is returned
  unchanged, with exit status 1.

## 3. Building and running

### `ingot build [--fast] [--target T] [--emit=obj | --profile | --incremental] [--timings] [-o PATH] [PATH]`

Prints diagnostics as `check` does, then a summary with `artifact` (the path written)
and `target`.

Use `--profile` to collect [execution counts](#execution-profiles) in a
native executable. It works with both pipelines.

On M4, both modes of `ingot build -o dir/prog` write the executable,
the compiler's LLVM input `dir/prog.ll` and a matching `dir/prog.dSYM`.
Keep the bundle with the executable for source-level debugging. The bundle
contains qualified function names, package-relative lines and columns,
source types, parameters and scoped locals. Use `--fast` to inspect values
that optimization can remove. See [M4 source debugging](pipeline.md#m4-source-debugging)
for how LLDB displays slices, enum payloads and generic records.

For both Linux profiles, `ingot build` links a dynamically loaded ELF
executable and writes the LLVM input beside it. See the
[Linux toolchain instructions](../../COMPILER.md#local-linux-tests)
for native and cross builds. `run`, `test` and `bench` use the host profile.

For either x86-64 Linux profile, `--emit=obj` writes a relocatable ELF
object and its LLVM input. The default paths are `target/ingot/NAME.o`
and `target/ingot/NAME.ll`. With `-o dir/name.o` they become `dir/name.o`
and `dir/name.ll`. LLVM 22 on the host is sufficient. The compiler skips
linking and leaves external C references for the consumer to resolve.

An object must contain a root `main` or an `export fn`. Its ordinary
`main` keeps the Ingot calling convention. A C program calls
[exported functions](pipeline.md#system-v-amd64-c-abi). The object supplies
no process entry. A dependency on the system runtime, including task
scheduling or stream I/O, fails the build with status 2.

### Incremental builds

Run `ingot build --incremental --json --timings -o out/prog app` to
rebuild one executable as files change. It waits for input before the
first build. Send `build` or an empty line on standard input for each
build, with surrounding whitespace allowed. A terminal user can press
Enter to build and Ctrl-D to finish. The command never watches files
or runs a background service.

With `--json`, read through the build summary for each request. A
successful summary includes, for example,
`"objects":{"compiled":1,"reused":2}`. These count LLVM compilation
units, excluding assembly and link inputs. Timing starts after reading
the request. A failed build reports its usual diagnostics. An unknown
request reports an error with status 2. Both allow another request.
EOF returns the status of the last request, or 0 if there were none.

The path, flags and process environment stay fixed. Each request reads
the current sources and manifests. An exact match can skip checking and
IR generation. A source edit can still reuse all objects if it produces
the same IR. Each successful request links a fresh executable, even if
all objects were reused. [Reuse](pipeline.md#native-build-sessions)
lasts only for this process. Keep the toolchain installation stable for
the session. The command needs the LLVM 22 `llvm-extract` tool alongside
Clang. Both `--fast` and optimized builds work. `--emit=obj` and
`--profile` are incompatible with this option.

Separating compilation units limits optional inlining. For release
measurements use ordinary `ingot build`, which optimizes the whole program.

### `ingot run [--fast] [-- ARGS]`

Builds, then runs the program with its standard streams inherited. It has no JSON mode.
An agent that wants structured output runs `ingot build --json` and then the artifact.

### `ingot test [PATH] [--filter TEXT] [--seed N] [--opt]`

Builds the `test` blocks of the package at `PATH` (default: the current directory; a
single file as in §1) with the `--fast` pipeline, or with the optimizing one under
`--opt`. Tests in a dependency are not built. `--filter TEXT` keeps the tests whose
name contains `TEXT`; the others print no line.

Build diagnostics first, if any; when the build fails no test runs. Then one line per
test, in source order (modules by path, then tests by position):

```json
{"type":"test","name":"find reports the first match","module":"t.search",
 "span":{...},"status":"ok","ms":0.4}
{"type":"test","name":"parses empty input","module":"t.parse","span":{...},
 "status":"trapped","trap":{"code":"T01","text":"index 0 out of bounds for length 0","span":{...}},"seed":7731}
{"type":"test","name":"rejects junk","module":"t.parse","span":{...},
 "status":"failed","error":"ParseErr.bad_digit(120)","seed":7731}
```

* `module` is the module's full path; `span` is the whole `test` item.
* `status` is `ok`, `failed` (an error value reached the end of the test block),
  `trapped`, or `crashed` (the process ended any other way: a signal, or an exit status
  other than 0, 1 and 101; the line carries `exit` or `signal`, an integer). `error` is
  the text following `error: ` on the first such line of standard error.
  Use a single line for a custom error printer to preserve its full text
  in this field. `trap` is the trap line: its code, the text after `trap Tnn: `, and the span of
  its position.
* `seed` is present on a test that did not pass, so the run can be repeated with
  `--seed`. Without `--seed`, the seed is drawn from the operating system's entropy once
  per run. The [scheduler](../std/sched.md#scheduling-and-replay) uses
  separate streams from that seed for task dispatch and `select` poll
  order. A generated seed and an explicit seed follow the same rules.
* Summary fields: `passed`, `failed` (every test that did not pass), `seed`. `ok` is
  true when the build succeeded and no test failed.
* Each test runs in its own process, so a trap in one does not hide the others. Its
  standard streams are captured; the text form prints them for a test that did not
  pass. The harness makes the test's temporary directory (`TestEnv.dir`) before the
  process starts and removes it after the process ends, whatever the outcome.

**The test executable.** One executable holds every selected test. Its generated entry
(pipeline §8) calls `std.sys.rt.test_start` with the tests as a table of functions in
the order above; the harness runs it once per test with two arguments, the test's index
in that table and its temporary directory. The test's `env.args` holds `argv[0]` only.
A test block is compiled as a function that takes the `&TestEnv` and returns 0 when it
passes. A `try` that leaves the block writes `error: `, the error formatted
as [`{}`](../05-tooling.md#35-standard-library-outline) and a newline to standard
error and returns 1. `@test_env()` is that parameter, so repeated
calls give the same `&TestEnv` and no global state is needed.

### `ingot bench [PATH] [--filter TEXT] [--iterations N]`

Builds the selected `bench` blocks with the optimizing pipeline. The default
path is the current package. A file selects just its module. The filter
matches a case-sensitive substring of the block name. Tests and benchmarks
in dependencies never run. With no matches the command succeeds with zero
results. Package diagnostics stop execution.

Each block runs in its own process with one temporary directory and one
`TestEnv`. The harness calls the block exactly `N` times unless it fails.
The default is 1,000. `N` is a positive decimal integer up to `i64::MAX`.
There are no extra warm-up calls. Local variables are initialized each
time. Files and manual clock changes persist across iterations of one block.
Check or otherwise use the result of the work. The optimizer can remove a
computation whose result has no observable effect. See the
[Sudoku example](../../packages/isudoku/README.md#measuring-one-search).

The measurement covers the loop, calls and everything inside the block.
It excludes compilation, process startup, environment setup and reporting.
The runtime uses the operating system's monotonic clock independently of
the manual clock. On macOS it also samples process-wide cycles and
instructions across all threads. Each counter includes the cost of the
sampling boundary and is omitted if unavailable or if no increase can be
measured. All per-iteration fields are totals divided by `N`.

With `--json` the harness writes one row per block in module path and
source order, then a summary. Program output is captured separately.

```json
{"type":"bench","name":"dot 4096","module":"t.simd","span":{"file":"simd.ingot","start":{"line":8,"col":1,"offset":124},"end":{"line":11,"col":2,"offset":201}},"status":"ok","iterations":200000,"ns_per_iter":212.4,"cycles_per_iter":934.0,"instructions_per_iter":3170.0}
{"type":"summary","command":"bench","ok":true,"protocol":1,"errors":0,"passed":1,"failed":0,"ms":980}
```

A failed block has the same `failed`, `trapped` or `crashed` status and
details as a test, without a replay seed or per-iteration measurements.
The remaining blocks still run. Any failed block makes the exit status 1.
A harness or compiler failure gives status 2.

## 4. Reports

The summaries of `api`, `audit`, `layout`, `targets` and `explain` have only the fields
of §1. These commands need only the front end. Optimized `cost` and `asm` also
run the native back end.
`api`, `audit` and `layout` first print the diagnostics `check` would print for the
same path, then the report for what did resolve; any diagnostic makes `ok` false and the
exit status 1, so an empty report is never mistaken for an empty package.

### `ingot api [PATH] [--pkg] [--target T]`

`PATH` is a package, a module (`std.mem`) or an item (`std.mem.Arena`). A `PATH` that
exists on disk is a package directory or a file of one (§1); anything else is a dotted
path resolved in the build of the current directory, that is its packages and `std`. A
package or a module prints all its items; an item prints itself and everything under
it: a type's fields, variants and methods and the `impl I for` lines whose type is it.
The default is the current package. One line per `pub` item, modules in path order
and items in source order within one; `--pkg` adds the `pub(pkg)` items, for work
inside the package, with `"pub(pkg)"` in `modifiers`:

```json
{"type":"api","path":"std.mem.Arena.alloc_slice","item":"fn",
 "signature":"pub fn alloc_slice[T: Copy](self: &Arena, n: i64, fill: T) -> []mut T ! AllocErr from self",
 "doc":"Allocates `n` copies of `fill`.","span":{...},
 "generics":[{"name":"T","bounds":["Copy"]}],
 "params":[{"name":"self","type":"&Arena"},{"name":"n","type":"i64"},{"name":"fill","type":"T"}],
 "result":{"type":"[]mut T","error":"AllocErr","from":["self"]},
 "modifiers":["pub"]}
{"type":"api","path":"std.mem.Arena","item":"struct","signature":"pub linear struct Arena",
 "doc":"...","span":{...},
 "properties":{"copy":false,"linear":true,"view":false,"send":true,"sync":false},
 "size":32,"align":8,"fields":[]}
```

| `item` | Extra fields |
|---|---|
| `fn` | `generics`, `params` (each with `into` when declared), `result` (`type`, `error`, `from`, `reduce`), `modifiers` |
| `struct` | `properties`, `size`, `align`, `fields` (public ones: `name`, `type`, `offset`) |
| `enum` | `properties`, `size`, `align`, `tag_type`, `variants` (`name`, `payload`, `from`, `value`) |
| `interface` | `generics`, `requires` (bounds), `associated_types`, `methods` (paths of their own `api` lines) |
| `impl` | `interface`, `for` |
| `const`, `static` | `value_type` |
| `type` | `aliases` |

* `signature` is the declaration's tokens exactly as written, without the body: the
  source text from its first modifier to the end of the header, with comments removed,
  each run of white space (newlines included) replaced by one space, and no space just
  inside `(`, `[` or before `)`, `]`, `,`. A signature is always one line.
* `doc` is the doc comment, its lines joined by `\n` with each line's `///` and one
  following space removed; absent when there is none.
* A method of an `impl T` or `impl I for T` has the path `T.name`, and of an interface
  `I.name`, with the module path in front. An `impl I for T` has its own line with
  path `T`'s path; an `impl T` has none, only its methods.
* A method or implementation is listed only when its target type is visible.
  For an implementation on `&T`, the visibility of `T` applies. A direct query
  for `T.name` also requires visibility of `T`. Use `--pkg` for a `pub(pkg)`
  target.
* `size`, `align` and offsets are for the target of `--target`, the host by default.
* `span` is the declared name, as in `query symbols` (§5).
* Every type in a line (`params[].type`, `result.type`, `result.error`, a field's
  `type`, `value_type`, `aliases`, a variant's `payload`) is the type as written in the
  declaration, spaced as `signature` is. A generic alias's parameters are in
  `generics`.
* A dotted `PATH` that names nothing in the build is a failure (§1), as a path on disk
  that does not exist is.
* `properties`, `size`, `align` and offsets are absent for a generic type, whose
  properties and layout depend on its arguments.
* An `unsafe fn` has its safety preconditions in `doc`, and `"unsafe"` in `modifiers`.

### Execution profiles

```sh
ingot build --profile examples/isort -o target/isort
printf 'kiwi\npear\nkiwi\n' | INGOT_PROFILE=target/fruit.igprof target/isort
ingot profile target/fruit.igprof
ingot profile target/fruit.igprof --json
```

An instrumented executable writes a binary profile on normal return,
including a nonzero return status. Set `INGOT_PROFILE` to a nonempty
file path to choose where it goes. The default appends `.igprof` to
the invocation name in `argv[0]`. Relative paths use the process working
directory. A bare command found via `PATH` can therefore write in the
current directory.

Use an existing writable directory and a dedicated file name. A
successful write replaces the destination. Use distinct paths for
concurrent runs. A trap, an interrupted run or a failed write can leave
an older file in place. The writer preserves the program's status and
streams even when it cannot save the profile. When scripting a run,
choose a fresh path and check that a new file appeared.

`ingot profile FILE` reads that file without rebuilding the program or
loading a package. Rows include sites that ran zero times, in descending
count order with ties broken by site ID. The ID is local to the build.
Use `symbol` to distinguish concrete generic instances at the same source
location. Coverage includes the application, dependencies and standard
library outside `std.sys` during application execution.

| `kind` | Meaning of `count` |
|---|---|
| `function` | Entries to a source body, including recursion, closures and calls later inlined by LLVM |
| `loop_entry` | Times execution reaches a loop, even if its body never runs |
| `loop_iteration` | Entries to the body, including iterations ending with `continue`, `break` or a return |
| `bounds_check`, `overflow_check`, `div_check`, `shift_check`, `scatter_check` | Executions of each check retained by Ingot's check removal pass |
| `alloc` | Executions of a potentially allocating operation as classified by `ingot cost` |
| `heap_request` | Valid nonzero requests to the system allocator through `Heap.alloc`, including failed attempts |
| `heap_bytes` | Sum of the requested sizes at the same sites, excluding alignment overhead |

Compare checks and `alloc` with `ingot cost --json` by file, source span
and kind. A single static site can have multiple concrete instances.
The profile can name a closure where the static report names its enclosing
function. A test or generic body with no emitted instance can appear only
in the static report. Compare `loop_entry` and `loop_iteration` with optimized
`loop` rows at the loop span. The profile counts source events before LLVM
optimization. LLVM can subsequently fold a check or unroll a loop.
Application profiles also include standard library internals that the
application's cost report omits.

For CPU kernels the unit is one active lane. A dispatch over 19 indices
contributes 19 function entries on each of `exec.seq`, `exec.simd` and
`exec.par`. A loop adds only the lanes entering its body on that pass.
Padding lanes and lanes that already exited contribute zero. Dispatches
of the same kernel through different executors accumulate at the same
source sites. Use separate runs to compare them.

An `alloc` site can reuse storage or issue multiple requests. For total
heap traffic, sum `heap_request` and `heap_bytes` separately. These exclude
in-place resizes, invalid requests and zero-sized blocks. They do not
measure live memory or peak RSS.

**Worker dispatch**

Use [static routes](#split-loop-cost-details) to find calls eligible for
worker execution. The following events describe decisions made during
a run. Sum each kind across all its rows, including runtime sites.

| `kind` | What one hit means |
|---|---|
| `spawn_cooperative` | An ordinary task spawn takes the scheduler route |
| `spawn_cpu` | The CPU job service accepts an eligible spawn |
| `spawn_fallback` | An eligible spawn falls back to the scheduler |
| `kernel_submission` | A call submits a nonempty batch to the kernel executor |
| `kernel_shared` | The executor publishes one batch to the caller and helpers |
| `kernel_caller` | One worker or one chunk suffices, so the caller runs the batch |
| `kernel_busy` | The caller runs the batch because another submission owns the pool |
| `sort_direct` | A pool-eligible sort selects the local sorting algorithm |
| `reduce_direct` | A specialized reduction on a non-main thread selects the local reduction |

Each submission has one outcome. Add `kernel_shared`, `kernel_caller`
and `kernel_busy` to check the submission total. A published batch does
not guarantee a helper claimed a chunk. One sort can submit multiple
batches, and a sorted input can finish without submitting any. Count
callback entries to see how much work actually ran. With cancellation
the number of callbacks admitted before failure can vary across runs.

Counts include work on all threads during application execution. Join
any foreign threads calling Ingot before returning from `main`. The
profile is published once on the normal shutdown path.

**Reading a report**

With `--json`, a report contains a row per site followed by a summary.
The file format version and CLI protocol version are independent. This
excerpt shows two of the 48 sites and the summary.

```json
{"type":"profile","kind":"function","id":18,"fn":"main.fib","symbol":"_I4:main4:main8:main.fib","span":{"file":"main.ingot","start":{"line":6,"col":4,"offset":90},"end":{"line":6,"col":7,"offset":93}},"count":177}
{"type":"profile","kind":"overflow_check","id":19,"fn":"main.fib","symbol":"_I4:main4:main8:main.fib","span":{"file":"main.ingot","start":{"line":8,"col":12,"offset":149},"end":{"line":8,"col":31,"offset":168}},"count":88}
{"type":"summary","command":"profile","ok":true,"protocol":1,"errors":0,"version":1,"target":"aarch64-macos-m4","pipeline":"opt","sites":48,"ms":1}
```

Malformed or unsupported files produce an error and exit status 2.
Counters are unsigned 64-bit values and wrap modulo 2⁶⁴. Use
[`ingot bench`](#ingot-bench-path---filter-text---iterations-n)
or a separate uninstrumented executable to measure elapsed time.
See the [application checks and measured overhead](pipeline.md#checking-execution-profiles).

### `ingot cost [PATH] [--fn NAME] [--fast]`

```json
{"type":"cost","kind":"bounds_check","fn":"t.parse.digit_at","span":{...}}
{"type":"cost","kind":"alloc","fn":"t.parse.read_all","span":{...},"allocator":"&Arena"}
{"type":"cost","kind":"loop","fn":"t.simd.dot","span":{...},"vectorized":true,"bits":128}
{"type":"cost","kind":"frame","fn":"t.simd.dot","span":{...},"bytes":48,"symbol":"dot"}
```

| `kind` | Extra fields |
|---|---|
| `bounds_check`, `overflow_check`, `div_check`, `shift_check`, `scatter_check` | none |
| `alloc` | `allocator` (its static type), absent for [temporary format storage](../std/rt.md#1-core) or when the callee has zero or multiple generic arguments bound by `Allocator` |
| `indirect_call` | `through`: `fn`, `dyn` or `extern` |
| `copy` | `bytes` |
| `not_inlined` | `callee`, `reason` |
| `loop` | `vectorized`, `bits` when vectorized, `reason` when not |
| `task_spawn` | [`route`, `reason`, `polls_cancellation` and `symbol` for generic caller instances](#spawn-cost-details) |
| `lock` | none |
| `park_point` | [`route` and `reason` on direct `Split` loops, traversals and sorts](#split-loop-cost-details) |
| `frame` | `bytes`, `symbol` (the native linkage name) |

Both modes report the same checks, allocations, indirect calls, copies and
concurrency costs (§31). `--fast` stops there and needs no LLVM installation.
The file argument and the fully qualified name in `--fn` filter both kinds of
results. Output is ordered by function and source position. The summary's
`checks` field counts all displayed cost rows.

A `park_point` marks a place where execution may park. It follows call
edges across packages. An indirect caller of a loop can have a single
`park_point` across multiple generic instances. That caller does not
inherit the loop's route.

#### Split loop cost details

Both modes report the native route and reason on the `park_point` for
[`par for` over a `Split`](pipeline.md#worker-eligibility-for-par-for)
and direct calls to [`std.par.for_each`](pipeline.md#worker-eligibility-for-for_each),
[`std.par.try_each`](pipeline.md#worker-eligibility-for-try_each),
[`std.par.sort` and `std.par.sort_by`](pipeline.md#worker-eligibility-for-sort).
Each call has its own decision,
including calls with the same iterator and callback types. For a direct
traversal or sort inside a generic function, use the caller's linkage
`symbol` to distinguish concrete instances at the same source location.

```sh
ingot cost --fast --json crates/driver/tests/ir/chunk_loops.ingot
ingot cost --fast --json --fn for_each.safe_same_instance crates/driver/tests/ir/for_each.ingot
ingot cost --fast --json --fn for_each_generic.paint crates/driver/tests/ir/for_each_generic.ingot
ingot cost --fast --json conformance/concurrency/zip.ingot
ingot cost --fast --json crates/driver/tests/ir/zip_workers.ingot
ingot cost --fast --json crates/driver/tests/ir/try_each.ingot
ingot cost --fast --json crates/driver/tests/ir/par_sort.ingot
```

* `route=pool-eligible reason=compute` allows a worker batch. Empty
  input, the configured worker count and concurrent use of the pool can
  all affect actual parallelism.
* `route=inline` keeps the loop on the current task. For example,
  `unsupported_split` covers a user-defined iterator anywhere in a
  composition, `unsupported_data` includes oversized nested items,
  `generic` excludes a generic loop, and `polling` or `yield_or_park`
  identifies code that needs the scheduler. Other restrictions include
  indirect calls, unsupported data or layout, and the worker stack budget.

#### Optimized costs

By default, a successful check also runs the M4 optimizing compiler through
object generation. It links nothing and publishes no build artifacts. Executables
use the same reachable functions as `build`. In a library without `main`, concrete
functions are roots, including functions that instantiate generics.

* `frame` measures each emitted source function's static stack bytes, including
  register saves and spills. This can be zero. The `symbol` distinguishes instances
  of the same generic. Fully inlined functions have no separate frame.
* `not_inlined` identifies a direct call where LLVM reported a missed inline
  of a small function. The current limit is 32 operations in the callee's
  control-flow graph before inlining. Each assignment, check, cancellation
  and block terminator counts once. Storage annotations cost nothing here.
* `loop` groups LLVM decisions by the innermost enclosing source loop. A
  vectorized instance takes precedence over misses at the same source span.
  `bits` is the width of the widest vector load or store matching LLVM's
  lane count, falling back to vector computation when needed. This includes
  the per-field width of a deinterleaving shuffle. For example, separating
  16 RGB triples into three vectors of 16 bytes each gives 128 bits.
  Measurement happens just after loop vectorization, before target
  legalization. Interleaving does not multiply the width. An unmeasurable
  vector width is a report error.
  A loop without a vectorizer decision gets an explicit reason. For example,
  an earlier pass may have unrolled or eliminated the loop.

#### Spawn cost details

Each `task_spawn` row uses the same
[eligibility checks](pipeline.md#worker-eligibility-for-spawn) as native
lowering. Both text and JSON report the decision for that call site.

For a `spawn` inside a generic function, `--fn` selects all instances
of the source function. Each checked caller instance gets one row per
site. The `symbol` field gives the caller's linkage name and orders rows
at the same site. Repeated uses of the same specialization share a row.
These rows are identical in both modes, even for a caller that gets
inlined or is unreachable from `main`. A generic body with no discovered
instance gets one cooperative row per site without a symbol. A nongeneric
caller also omits `symbol`, even when spawning a generic function.

To see two routes for the same source line, run this from the repository root.

```sh
ingot cost --fast --json --fn spawn_generics.run crates/driver/tests/ir/spawn_generics.ingot
```

The [example](../../crates/driver/tests/ir/spawn_generics.ingot) passes
`Batch[T, n]` with one field of type `[n + 1]T`. The struct and array
each count as one component. With `n = 29` the total is 32 and the call
is pool-eligible. With `n = 30` the total is 33 and the reason is `abi`.

* `route` is `pool-eligible` or `cooperative`. A pool-eligible call can
  still run locally because of configuration, seeded scheduling, a
  small stack, unavailable workers or a full queue.
* `reason` explains the decision. `compute` identifies eligible work
  without cancellation polls. `polling` identifies an eligible body that reads
  `std.task.canceled()`. `yield_or_park` indicates a scheduling operation.
  `generic` means the type or constant arguments are still unresolved.
  `indirect`, `recursion`, `unsafe_or_foreign` and `unavailable`
  identify calls the compiler cannot admit. `abi` covers unsupported
  signatures, including an oversized argument or result. `unsupported_data`
  covers a type in the body. `budget` means the combined stack estimate
  exceeds the limit, even if every type fits individually. `unsupported`
  covers other operations outside the subset.
* `polls_cancellation` is true when the analysis finds a cancellation
  poll directly or through the helpers it follows. An opaque call
  remains ineligible even if the analysis found no poll. A function
  can both poll and yield. In that case the yield takes precedence.

### `ingot audit [PATH]`

```json
{"type":"audit","kind":"unsafe_block","fn":"std.mem.Arena.alloc","span":{...},
 "reason":"the bump pointer was checked against the reserved range above"}
```

`kind` is one of `unsafe_block` (with `reason`), `unsafe_fn`, `extern` (with `abi` and
`symbol`), `export` (with `symbol`), `forget`, `debug`, `unsafe_impl` (with `interface`
and `for`), `static_interior` (with `value_type`).

* It covers every package of the build except `std`; `ingot audit std` audits `std`.
* One line per occurrence: each `unsafe` block, each `unsafe fn` declaration, each
  `extern` and `export fn` declaration, each call of `@forget` and `@debug`, each
  `unsafe impl`, and each `static` whose type has interior mutability (glossary). An
  occurrence inside a `when` branch the target does not take is not listed.
* `fn` is the full path of the function or test that contains it; absent for an item.
* An `extern` line's `abi` is the block's string and its `symbol` the function's name;
  an `export` line's `symbol` is the function's name.
* Lines are sorted by file path and then by the start of the span, as diagnostics are.

### `ingot layout TYPE [--target T]`

```json
{"type":"layout","name":"t.net.Header","size":24,"align":8,
 "fields":[{"name":"kind","type":"u8","offset":0,"size":1},{"name":"len","type":"i64","offset":8,"size":8}],
 "padding":[{"offset":1,"size":7}]}
```

An enum has `tag` (`type`, `offset`, `size`) and `variants`, each with its payload's
`offset` and `size`. A generic type must be given with its arguments.

* `TYPE` is written as in source, with every named type as a full path
  (`app.net.Header`, `std.mem.Arena`, `?&app.Node`, `[4]u32`), resolved in the build of
  the current directory. A type that does not resolve is a diagnostic as in `check`.
* The layout is for the target of `--target`, the host by default.
* `padding` lists every gap, the tail included, in offset order.

### `ingot targets`

One `{"type":"target","name":N,"host":B,"build":K,"object":O,"missing":[...]}`
per target. `build` indicates executable support and `missing` lists
the outstanding executable requirements. `object` indicates whether
`build --emit=obj` is available on this host. A Linux profile can have
`object` true while a sysroot or ELF linker is missing.
The `host` flag identifies the profile selected by default on a recognized
host, even when native builds are unavailable. On x86-64 Linux that profile
is `x86_64-linux-baseline`. If no host profile matches, all `host` flags are
false and checking defaults to `aarch64-macos-m4`.

### `ingot deps [update NAME [--rev R] | fetch]`

`deps update` and `deps fetch` are the only commands that use the network (05-tooling
§33.2); `ingot deps` itself reads the cache, as `check` does (E1712). It prints one
`{"type":"dep","name":N,"source":"path"|"git","path":P,"rev":R,"hash":H,"via":[...]}`
per package of the graph other than the root and `std`, in graph order (05 §33.2), once
even when several chains reach it. `via` is the first chain, as package names from the
root (first) to the package whose manifest names this one (last): `["app"]` for a
dependency of the root `app`, `["app","csv"]` for one of `csv`. A path dependency has
`path`, relative to the root with `/` separators, and no `rev` or `hash`; a git
dependency has `rev` and `hash` and no `path`. A package taken from the root's
`[override]` has `"override":true`. The summary holds `packages`, the number of lines.

`ingot deps update NAME [--rev R]` fetches `NAME` at `R` (default: the manifest's
`rev`), computes its hash, and rewrites `rev` (as the commit fetched) and `hash` in the
entry for `NAME` in the
root's `[override]` if it has one; otherwise in every git entry for `NAME` in the
manifests reached from the root through path dependencies alone (the root's included).
Only those two values change; the rest of each file is kept byte for byte. It prints the
`dep` line. A `NAME` with no such entry is an `error` line. `ingot deps fetch` fills the
cache for every git dependency of the graph and prints nothing but the summary; it never
edits a manifest, and a fetched tree whose hash differs from the manifest's is E1703. A
fetch failure is an `error` line.

### `ingot asm FILE --fn NAME`

Prints optimized M4 assembly for a function defined in `FILE`. It runs
LLVM with the CPU and optimization flags of a native build, stops before
linking and leaves no build artifacts. Output is assembly text only.
`--json` is unsupported.

* Use the full source path (`isudoku.solve`), an unambiguous suffix
  (`solve` or `Records.next`), or one exact linkage name such as the
  `symbol` in an optimized `cost` frame. Quote linkage names in the shell.
  An unknown or ambiguous selector is a command error (status 2).
* A source name selects all discovered instances, ordered by linkage name.
  Each heading identifies the source function and its linkage name.
  An uninstantiated generic or unreachable function has no native body.
* For an executable the normal build roots determine which instances
  survive optimization. A fully inlined or eliminated instance gets an
  explanatory comment. Inspect its caller to see the resulting code.
  In a library without `main`, the compiler discovers instances from
  concrete functions and requests standalone code for the selected
  instances. The command succeeds when a known function has no code.

## 5. Queries

These answer questions about a program that otherwise need a text search. They run the
front end only, and they answer for a package with errors as far as the errors allow.

A query takes a position (`FILE:LINE:COL`) or `--name PATH`. The package is the one
`FILE` belongs to (§1). In server mode the position is the argument `at`, as in
`{"command":"query","args":{"kind":"def","at":"src/io.ingot:41:3"}}`; `kind` is the
query's name. A query prints no diagnostics. Its summary is
`{"type":"summary","command":"query","kind":K,"ok":true,"protocol":1,"ms":N}`: `ok` is
true when the query ran, whatever it found, and a position that is not in the file, or
a file that does not exist, is a failure (§1).

The rules shared by the queries:

* **What a position names.** The token it selects (§1). An identifier names what it
  resolves to: a segment of a path in an expression, a type, a pattern or an `import`
  (each segment names its own module or item), a field or method name after `.`, a
  variant, a field name in a struct literal or pattern, a local or parameter, or the
  name in a declaration (which names the declaration itself). `Self` names the
  interface it is written in, or the target type of the impl. A name that resolved to
  nothing (poison) names nothing, and so does a built-in name (a scalar type, `Option`,
  a built-in interface): it has no declaration in a file.
* **Associated types.** In `T.Item`, the two identifiers select different
  declarations. `T` selects the generic parameter even if the clause
  `T.Item: Send` comes before its binder. `Item` selects the member of the
  declaring interface. The same member can be reached through an inherited
  bound, `Self.Item` or the name of an implementing alias. Multiple paths to
  the same declaration count once. An ambiguous member has no unique target.
  The built-in `Iter.Item` has source references, but no file-backed
  definition or editable declaration.
* **`item`** is one of `module`, `fn` (functions, methods, `extern` functions),
  `struct`, `enum`, `variant`, `field`, `interface`, `type` (aliases and associated
  types), `const`, `static`, `test`, `generic` (a generic parameter), `param` and
  `local` (any other binding).
* **`path`** is the item's full path (§1): `app.net.Parser` for an item, the item's path
  and the member's name for a field, a variant or a method of an interface
  (`app.net.Parser.pos`), the target type's path and the method's name for a method of
  an `impl` (`app.net.Parser.rest`), and the module path for a module. A test's path
  is its module's path and its name as written, without quotes. A generic parameter, a
  parameter and a local have their bare name.
* **`span`** is the declared name; **`extent`** is the whole declaration, from its first
  token (after its doc comment) to its last. A parameter or local has no `extent`. A
  module has no name in its file: its `span` is the empty span at the start of the
  file, and it has no `extent`.
* **`signature`** is the declaration as written, without its body: what comes before
  the `{` of a function's or test's block or of a struct's, enum's, interface's or
  impl's members, with the space before it removed. A `const`, `static`, alias, field
  or variant is written whole, without a final `;` or `,`. A generic parameter
  shows its own declaration, including bounds written on the binder.
  Function parameters, locals and modules have none.
* **`doc`** is the doc comment (specification §1): the run of lines that start,
  after spaces, with `///`, ending on the line just before the declaration's first
  token. Each line loses its `///` and one following space; the lines are joined with
  `\n`. Absent when there is none.

### `ingot query def`

Where the thing named at the position is declared.

```json
{"type":"definition","path":"t.parse.Parser.rest","item":"fn","span":{...},"extent":{...},
 "signature":"fn rest(self: &Parser) -> []u8 from self.*","doc":"..."}
```

No line, and `ok: true`, if the position names nothing. Several lines if the name is
ambiguous because of an error.

### `ingot query refs FILE:LINE:COL`

Lists resolved occurrences in file and byte order. In a workspace the query
loads all members together, including dependents of the selected package,
and uses workspace-relative member paths. Outside a workspace it searches
the package and its loaded dependencies. Local bindings stay within their
package. Selecting a captured variable follows it back to its outer binding.

```json
{"type":"reference","span":{...},"role":"call","in":"t.main.run"}
```

| `role` | The use |
|---|---|
| `definition` | the declaration itself |
| `import` | an import of it |
| `read`, `write` | of a variable or field |
| `move` | a use that moves it |
| `borrow`, `borrow_mut` | a borrow of it |
| `call` | a call of a function |
| `type` | a type use, including the name of an implementing associated type alias |
| `construct`, `match` | of a struct or variant |

Roles describe the source use. For example, passing an exclusive reference
to a function is a reborrow. A projection can read the base while moving
one field. For a partially checked body, the query reports what it can
resolve. These roles do not describe how long loans remain live.

### `ingot query type`

The type of the expression or binding at the position.

```json
{"type":"type_at","span":{...},"of":"[]mut []u8",
 "properties":{"copy":false,"linear":false,"view":true,"send":true,"sync":true}}
```

The answer is for the innermost expression whose span contains the selected token, or
for the binding when the token is the name a pattern, `let`, `var`, parameter or loop
binds. `span` is that expression or name. Only the bodies of the package that phase 7
checked are looked at; a position elsewhere (a signature, a comment, a body of another
package), or an expression whose type is unknown because of an error, gives no line.
`of` is written as diagnostics write types.

### `ingot query borrows FILE:LINE`

The loans that are live at the start of that line, in the function that contains it.
This is the question behind most E11xx and E12xx diagnostics.

```json
{"type":"loan","place":"buf","kind":"exclusive","borrow":{...span of the borrow expression...},
 "held_by":["tail"],"last_use":{...span...}}
{"type":"origins","name":"words","of":"[]mut []u8","holds":["loan of `text` at 12:19","loan of `arena` at 12:25"]}
```

* One `loan` line per live loan: the borrowed place, its kind, where it was made, which
  variables hold it, and the last use that keeps it live.
* One `origins` line per view-typed variable in scope: what it may borrow from. A
  parameter origin is written `parameter s` or `inside parameter s`.
* The function must pass type checking. If the ownership checker rejects it, the answer
  is still given, since that is when it is wanted.

### `ingot query symbols [PATH] [--match TEXT]`

One `{"type":"symbol","path":P,"item":K,"span":S,"extent":E,"pub":B,"vis":V}` per item,
public or not, in source order. `vis` is `"pub"`, `"pkg"` or `"private"`; `pub` is true
for `"pub"` only. `--match` keeps items whose path contains the text. The items
are the declarations of the package's files: functions, `extern` functions, structs and
their fields, enums and their variants, interfaces and their members, the members of
impls (an impl itself is not a symbol), constants, statics, aliases and tests. Modules,
generic parameters, parameters and locals are not symbols. In server mode `PATH` is the
argument `path`.

### `ingot query complete FILE:LINE:COL`

The names that could be written at the position, for an editor's completion list. The
position is the cursor: the byte offset it names, not a token. The **partial name** is
the identifier that ends at the cursor, or nothing when no identifier ends there.

```json
{"type":"completion","name":"twice","item":"fn","path":"app.lib.Ticket.twice",
 "signature":"pub fn twice(self: &Ticket) -> i64","doc":"Twice the seat."}
{"type":"completion","name":"seat","item":"field","path":"app.lib.Ticket.seat",
 "signature":"pub seat: i64"}
{"type":"completion","name":"count","item":"local","of":"i64"}
```

What is offered depends on what comes before the partial name:

* **`value.`**: the fields of the value's type, looking through borrows as a field
  access does; its methods (inherent, from the impls of interfaces, and for a type
  parameter those of its bounds); and the members the language gives the type (`len`
  of an array or slice, `ptr` of a slice).
* **`module.`**, where the name before the dot is a module: the items of that module
  that the current module may name.
* **`Type.`**: the variants of an enum, and the functions of the type's inherent impls;
  for an interface, its methods.
* **`@`**: the builtins of the language (spec §1: `@name`), and nothing else. `name` is
  written without the `@`. The answer does not depend on the program.
* **Anything else**: the locals and parameters in scope at the cursor (declared before
  it, in a block, arm, loop or closure that contains it), the generic parameters of the
  enclosing item, the module's items and imports, the built-in names (pipeline §4.3),
  and the keywords. Keywords are offered wherever this context applies; no attempt is
  made to offer only those the grammar allows at the cursor.

Only names that start with the partial name are offered, case included: since types and
values are spelled differently (spec §1), `Ti` offers types and `ti` values. Lines are in
order of `name`, then `path`. Each has `name` and `item` (§5's list, plus `builtin` for
a built-in name, `builtin_fn` for an `@` builtin and `keyword` for a keyword); a
declared item also has `path`, `signature` and `doc` as `query def` gives them; a local
or parameter has `of`, its type, when it is known. A name that appears twice in scope
(a shadowed local) is offered once, as the innermost. A keyword is offered even where a
declared name has the same spelling, which the language does not allow anyway.

The code at the cursor is usually incomplete: `t.` with nothing after the dot is the
common case, and the file then has a syntax error. The answer must be what the program
completed at the cursor would have: how the compiler gets there is not specified. A
context the compiler cannot work out (the type before the dot is unknown because of an
error) gives no lines and `ok: true`.

### `ingot rename FILE:LINE:COL NEW [--dry-run]`

Renames a local, parameter, generic parameter, field, variant or named item
within its package. Use `--dry-run` to preview edits. Without this flag the
CLI writes the checked changes to disk. Spans refer to the original text.

```json
{"type":"edit","span":{...},"text":"byte_count"}
{"type":"summary","command":"rename","ok":true,"protocol":1,"edits":14,"files":3}
```

The package must pass checking before and after the rename. The compiler
checks all proposed edits together and compares the resolved bindings,
including unedited uses. An invalid identifier class (E0104), duplicate
definition (E0308) or shadowed binding (E0309) yields a diagnostic and no
edits. When needed, the compiler expands a shorthand field pattern to
preserve the other binding. Renaming the original item preserves explicit
aliases. Renaming an associated type also changes implementing aliases and
uses of that same interface member. Renaming a generic parameter changes
the root of its projections. Select the declaration in its own package to
rename a public item.
Callers in other packages, module names, import aliases and receivers are
outside the edit set.

## 6. Server mode

`ingot serve` keeps one compiler process alive and answers requests on standard input
with the same lines as the one-shot commands. It exists for speed, and for editor
adapters that need unsaved text.

```json
→ {"id":1,"command":"check","args":{"path":"."}}
← {"id":1,"type":"diagnostic", ...}
← {"id":1,"type":"summary","command":"check","ok":false,"protocol":1,"errors":1,"ms":6}
→ {"id":2,"command":"query","args":{"kind":"refs","at":"src/io.ingot:41:3"}}
```

* One request per line. Every response line carries the request's `id`, as its first
  field, written back as the request gave it. A request is finished when its `summary`
  arrives. Every request has one, the extra requests below included.
* `args` are the command's flags with the leading dashes removed and `-` written `_`,
  and `path` for the positional argument. A path in a request is absolute or relative
  to the server's working directory, as on the command line.
* A `check` request can set `"timings":true` in `args` to include
  [compiler timings](#compiler-timings) in that response. Send it again
  after an overlay edit to measure the recheck. An exact cache hit reports
  zero for skipped phases. Omitting the flag or setting it to false leaves
  the field out, including on a hit from a previously timed request.
* **A server is a cache, not a second implementation.** For the same file contents it
  must print exactly what the one-shot command prints, except for the `id` field and,
  in each summary, an `exit` field: the status the one-shot command would have exited
  with. The conformance suite is run in both modes.
* A request the server cannot read (not a JSON object, no `command`, a command or
  argument it does not know) is answered with an `error` line and a summary with
  `"exit":2`. Its `id` is `null` when the request has none or cannot be read.
* The server reads files when a request needs them and compares them with what it has.
  It does not need to be told about saved changes.
* Editor operations only preview changes. They leave files and overlays intact.
  * `fmt` with `path` returns `{"type":"formatted","text":T}` for the current
    buffer, including unchanged text. On a lexical or syntax error it returns
    only a summary with exit status 1.
  * `rename` with `at` and `prepare: true` returns a `rename_range` with the
    selected `span`. With `at` and `new`, it returns the CLI's dry-run edits.
    The server rejects `dry_run: false`.
* Extra requests:

  | `command` | Effect |
  |---|---|
  | `overlay` with `file` and `text` | use `text` in place of the file's contents until cleared. `text: null` clears it |
  | `cancel` with `target` | stop request `target`. Its summary has `"canceled":true` |
  | `shutdown` | finish and exit with status 0 |

* An overlay applies to every read of that file, in any package, `std` included. An
  overlay for a file that does not exist on disk makes it exist for the server: a
  directory listing that would contain it does.
* Requests are answered in order. A `cancel` is acted on at once: a target that has not
  started is answered by its summary alone, with `"canceled":true`. A running target
  may be stopped, and is then answered the same way; one that is not stopped, or has
  already finished, is answered in full. The `cancel` itself always succeeds.
* The end of standard input is a `shutdown`.
* **Incremental work.** Within one session the server can reuse independent
  function checks, including after a free-function signature edit that
  leaves their inputs unchanged. An edit confined to function bodies can
  also reuse successful ownership checks for unchanged dependencies. The
  results must match a fresh invocation. See [incremental editor
  checks](pipeline.md#incremental-editor-checks) for the reuse conditions
  and the cases that require a fresh check.

## 7. Editor adapters

None of these is part of the language, and none needs a design of its own. They are
listed so that the protocol above is known to be enough.

### Language Server Protocol

An LSP server is a translation layer over `ingot serve`.

| LSP | From |
|---|---|
| `publishDiagnostics` | `check` on every change, with `related` as related information |
| code actions | the `fixes` of each diagnostic |
| go to definition, hover | `query def`, `query type` |
| find references, document highlight | `query refs` |
| document and workspace symbols | `query symbols` |
| prepare rename, rename | `rename` with `prepare` or `new` |
| formatting | `fmt` with the document path |
| `didOpen`, `didChange`, `didClose` | `overlay` |
| completion | `query complete` |
| semantic tokens | the lexer's token classes alone |
| inlay hints | `query type` for unannotated bindings, `query borrows` for origins |

* **Positions differ.** LSP lines and characters are 0-based, and characters count
  UTF-16 units unless the client agrees to `utf-8` in `positionEncodings`. The adapter
  asks for `utf-8`, and otherwise converts each line.
* Completion is `query complete` (§5). Agents do not need it; editors do.

### Syntax trees for other tools

Highlighters, code indexers and repository hosts want a Tree-sitter grammar. It is
written from [grammar.md](../grammar.md) once the parser exists, and three properties of
the language keep that mechanical. A change to the grammar that breaks one of them
should be refused.

* **No symbol table is needed to parse.** Types and values are different tokens by
  spelling alone.
* **The lexer needs one token of memory**, for digits after a `.` (a tuple field, not a
  float).
* **Highlighting needs no analysis.** Keywords, type names, value names, builtins
  (`@name`), literals and comments are all token classes.

### Formatter

`ingot fmt` needs its own document, because two implementations must produce the same
bytes: indentation, where long calls and signatures break, how comments attach. That
document is not written yet. It can wait for the parser.

## 8. The loop an agent runs

1. `ingot check --json`. If `ok`, go to 4.
2. `ingot fix`. Many diagnostics carry an exact edit.
3. For what remains: read the diagnostic's `related` spans. For a code that is not
   familiar, `ingot explain CODE`. For E11xx and E12xx, `ingot query borrows FILE:LINE`
   shows what is still borrowed and why. Edit, and go to 1.
4. `ingot test --json`. A failing test names its trap or error and a seed.
5. For code that must be fast: `ingot cost --fn NAME` lists the checks, allocations and
   indirect calls that are left.
6. Before handing off: `ingot fmt`, and `ingot audit` if the change touched `unsafe`.

To learn a library, `ingot api PATH` gives signatures and doc comments without reading
its source.
