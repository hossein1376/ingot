# Ingot v1 specification, part 5: tooling and the standard library

The tools are part of the language definition. An implementation that compiles Ingot but
does not provide `check --json`, `fix`, `cost` and `audit` is not complete, because the
intended author cannot work without them.

## 30. Diagnostics

* Every diagnostic is an **error**. There are no warnings, lints or notes that can be
  ignored. Something is either allowed or it is not.
* `ingot check --json` prints one JSON object per line, in a stable order:

  ```json
  {"type":"diagnostic","code":"E1104","name":"move_while_borrowed","message":"`buf` is moved while it is borrowed",
   "span":{"file":"io.ingot","start":{"line":41,"col":18},"end":{"line":41,"col":21}},
   "related":[{"role":"borrow","span":{"file":"io.ingot","start":{"line":38,"col":16},"end":{"line":38,"col":20}}},
              {"role":"later_use","span":{"file":"io.ingot","start":{"line":44,"col":9},"end":{"line":44,"col":14}}}],
   "fixes":[{"message":"move after the last use of the borrow","edits":[...]}]}
  ```

* A code is stable forever and has an entry in `ingot explain CODE` with a minimal
  failing example and its corrected form. A test fails the build of the compiler if it
  can emit a code the catalog lacks. The catalog is
  [impl/diagnostics.md](impl/diagnostics.md): every code, the exact condition, the
  primary span, the roles and the fix.
* The order is: by file path, then by the start of the primary span, then by code.
* A file with a lexical or syntax error is not analyzed further. Other files are.
* `related` carries the other places that explain the error, each with a fixed `role`:
  for ownership errors `borrow`, `move`, `later_use`, `declared`, `scope_end`,
  `signature`. An agent should not have to parse prose to find them.
* `fixes` are edits that make this diagnostic go away without changing behavior that
  already compiled. `ingot fix` applies the first fix of each diagnostic, re-checks and
  repeats until nothing changes.
* Lines and columns are 1-based, columns count bytes, spans are half-open. Each position
  also carries its byte offset in the file.
* The compiler reports every independent error in a file in one run. It does not report
  errors that are only consequences of an earlier one.

## 31. Cost reports and guaranteed check removal

`ingot cost FILE [--fn NAME] [--fast] --json` reports what a function costs beyond the arithmetic
that is visible in its source. One object per item:

| `kind` | Meaning |
|---|---|
| `bounds_check`, `overflow_check`, `div_check`, `shift_check` | a check that survived, with the expression's span. A division has one check with two outcomes (T04, T05) and one `div_check`. The range checks of `@gather` and `@scatter` and the coverage check of `dispatch` are `bounds_check`s that are never removed |
| `scatter_check` | the check that the indices of a `@scatter` are distinct (T15): cheap with AVX-512CD, a compare network on NEON |
| `alloc` | a call whose error type is `std.mem.AllocErr` or `std.mem.AllocFail[T]`, or a format call that may need [temporary storage](#35-standard-library-outline). `allocator` is the static type of the callee's one generic argument bound by `Allocator`, absent if there is none or more than one |
| `indirect_call` | a call whose callee is a `fn` value, a `&dyn` method or an `extern fn` pointer |
| `copy` | a copy or move of a value larger than 64 bytes, arguments and results included. A size that depends on a type parameter is not reported in the generic body |
| `not_inlined` | a call to a small function that was not inlined, and why |
| `loop` | one entry per loop: vectorized or not, the vector width, the reason if not |
| `task_spawn` | a `spawn` with [worker eligibility and reason](impl/tools.md#spawn-cost-details), reported separately for each concrete instance of a generic caller |
| `lock` | a call of a function that pipeline.md section 8 lists as a lock (`Mutex.lock`, `RwLock.read`, `RwLock.write` and their `try_` forms) |
| `park_point` | an operation or call that may park, including indirect calls. Direct `Split` loops, traversals and parallel sorts report the [execution route and reason](impl/tools.md#split-loop-cost-details). For calls in a generic caller, `symbol` identifies the caller instance |
| `frame` | stack frame size |

`@narrow`, `@assert` and `@panic` are not cost items: they are written in the source.

The check, `alloc`, `indirect_call`, `copy` and concurrency rows are the same for both
build pipelines, because they are properties of the checked semantics. `not_inlined`,
`loop` and `frame` describe the optimizing pipeline only. See
[optimized costs](impl/tools.md#optimized-costs) for the size threshold and
measurement rules. Use `--fast` to skip native compilation and omit these three
kinds. The removals below are
**required**: a conforming compiler performs them in every build, so an agent can rely
on them when writing a hot loop.

1. `for x in xs` and `for i, x in xs` over an array or slice: no bounds check on the
   element.
2. `a[i]` inside `for i in lo..hi` where `lo` is a non-negative constant and `hi` is
   `a.len` or a constant not larger than the array length, and `a` is not reassigned in
   the loop.
3. `a[i + k]`, `s[i..i + k]`, `@load(V, s, i)` and `@store(s, i, v)` when the access is
   dominated by a condition or `@assert` of the form `i + c <= s.len` (or `<`) with
   constant `c` large enough, `i` is known non-negative, and neither `i` nor `s` changes
   in between. A constant index counts as `i = 0`, so `@assert(s.len >= 2)` removes the
   checks on `s[0]` and `s[1]`.
4. No overflow check on a `for` loop counter, on `i += c` in a loop guarded by
   `i + c <= n`, or on an operation whose operands were widened with `as` so that the
   result always fits.
5. No overflow check where both operands are constants (it is evaluated at compile
   time and an overflow is a compile error).
6. A second identical check on the same values, dominated by the first with no
   assignment to them in between.
7. No division check on `a / c` or `a % c` where the divisor `c` is a constant other
   than 0 and, for a signed type, other than -1: neither T04 nor T05 can happen.

The compiler may remove more. `ingot cost` is the source of truth for what is left, and
the way to remove a remaining check is to restructure the code or add an `@assert` that
hoists it, not a build flag.

`ingot audit --json` lists every `unsafe` block with its reason string, every `extern`
declaration, every `@forget`, every `@debug`, every `unsafe impl`, and every `static`
with interior mutability.

`ingot layout TYPE --json` prints size, alignment, field offsets and padding.

`ingot asm FILE --fn NAME` prints optimized assembly for one source function.
Generic functions can have several native instances. The [tool protocol](impl/tools.md#ingot-asm-file---fn-name)
describes how to select an instance and how inlining affects the result.

`ingot check --timings` and `ingot build --timings` report elapsed time
per [compiler phase](impl/tools.md#compiler-timings). They leave generated
code unchanged.

`ingot build --profile` instruments a native executable. On normal return
it writes an [execution profile](impl/tools.md#execution-profiles).
`ingot profile FILE --json` reports execution counts for that run. A
generic function can have separate counts for the same source span.
Use the concrete symbol to distinguish its instances. Measure elapsed
time on an ordinary build because instrumentation adds work.

## 32. Tests

* `test "name" { ... }` blocks live next to the code. `ingot test` compiles and runs
  them and prints one JSON line per test: name, `ok` or the failure with its span.
* A test body may use `try`. The test fails on a trap or if an error reaches the end.
* `@test_env()` returns the block's `&testing.TestEnv`. It is available
  directly in `test` and `bench` blocks. A closure inside one must capture
  the result instead (E1706). The `env` field gives a `&Env` with a fresh
  temporary directory as its filesystem root and loopback-only networking.
  The `dir` field holds the directory's path. The `clock` field gives a
  `&ManualClock` that controls `env.clock`. It advances only when the
  program calls `clock.step(d)`.
* `ingot test --seed N` runs the [cooperative scheduler](std/sched.md#scheduling-and-replay)
  on one worker with deterministic choices at spawn, park, yield and
  `select`. Without `--seed` the driver generates and reports a seed.
  Replaying requires the same inputs and external readiness events.
  Multi-worker testing remains planned.
* `bench "name" { ... }` blocks run only under `ingot bench`. Each iteration
  executes the whole block, including local setup and deferred cleanup.
  Iterations share one environment per block. An escaping error or a trap
  stops that block. The [benchmark harness](impl/tools.md#ingot-bench-path---filter-text---iterations-n)
  reports elapsed time per iteration and, where available, CPU cycles and
  instructions per iteration.
* Tests and benchmarks in dependencies are never run.

## 33. Packages and builds

```toml
# ingot.toml
name = "linecount"
ingot = "0.4"                    # the oldest compiler that builds it
targets = ["aarch64-macos-m4", "x86_64-linux-baseline", "x86_64-linux-znver4", "x86_64-windows-znver4"]

[deps]
csv = { path = "../csv" }
zstd = { git = "https://example.com/zstd-ingot", rev = "4f1c...", hash = "sha256:9f2c..." }

[override]
zlib = { git = "https://example.com/zlib-ingot", rev = "77ab...", hash = "sha256:01de..." }

[runtime]
task_stack = "1MiB"

[link.aarch64-macos-m4]
frameworks = ["Metal"]

[link.x86_64-linux-baseline]
libs = ["vulkan"]

[link.x86_64-linux-znver4]
libs = ["vulkan"]

[link.x86_64-windows-znver4]
libs = ["vulkan-1"]
```

* A package is a directory tree of `.ingot` files with one `ingot.toml`. The entry point
  of an executable is `pub fn main` in `main.ingot`. `ingot check` and `ingot test` do
  not need one.
* A dependency is source. There is no registry, no version solving and no version
  number the compiler reads (a `version` key may exist for people). See section 33.2.
* `targets` lists the targets the package supports. A manifest without it, and a
  file with no manifest, support all targets recognized by the compiler.
* `[runtime] task_stack` sets the usable stack of each cooperative child.
  Optional [spawn workers](std/sched.md#spawn-workers) have native stacks
  and require a configured reservation of at least 256 KiB.
  The executable or test package supplies the setting for the whole program.
  The default is `"1MiB"`. Use decimal digits followed immediately by
  `B`, `KiB`, `MiB` or `GiB`. The manifest requires a positive
  multiple of 16 KiB below 2^62 bytes, valid on both macOS and Linux.
  Invalid settings give E1701.
  The runtime reserves one extra guard page. See [task stacks](std/sched.md#task-stacks).
* A build is deterministic: the same sources, compiler and target give the same bytes.
* `--target NAME` selects one of the listed targets and defaults to the host.
  On x86-64 Linux the default is `x86_64-linux-baseline`. Select Zen 4 explicitly.
  `ingot check --all-targets` type-checks every listed target without requiring
  libraries from the other systems. `ingot targets` reports object emission,
  executable support and missing prerequisites for each profile.
* There is one language and two pipelines. `ingot build` optimizes. `ingot build --fast`
  compiles quickly with little optimization, for the edit-and-test loop. `ingot test`
  uses the `--fast` pipeline unless given `--opt`. Both have identical semantics, traps
  included. There is no build mode that removes checks.
* Commands: `build`, `run`, `check`, `fix`, `test`, `bench`, `fmt`, `explain`, `api`,
  `cost`, `profile`, `audit`, `layout`, `asm`, `targets`, `deps` (section 33.2), `query` (definition, references, type,
  live borrows, symbols), `rename` and `serve` (one long-running process that answers
  the same commands). Every command that reports something accepts `--json`, and
  [impl/tools.md](impl/tools.md) defines what each prints.

`ingot api [PATH] --json` prints the public surface of a module, a package or `std`:
each item's signature exactly as written (including `from`, `into`, `! E`, bounds and
modifiers), its doc comment, and for types their properties (`Copy`, linear, view,
`Send`, `Sync`), size and alignment. This is how an agent learns a library without
reading its implementation.

### 33.1 Program entry

```ingot
import std.Env;

pub fn main(env: &Env) -> void ! AppErr { ... }
```

`main` takes `&Env` and returns `void` or `u8` (the exit status), optionally fallible.
If an error is returned, the runtime writes `error: `, the error value formatted
as `{}` (section 35) and a newline to standard error, then exits with status 1.
For example, the default rendering might be `error: ParseErr.bad_digit(120)`.
`Env` holds everything the process was given:

| Field | Type | Gives |
|---|---|---|
| `env.args` | `[][]u8` | command-line arguments |
| `env.vars` | `&Vars` | environment variables |
| `env.heap` | `Heap` | the general allocator |
| `env.vm` | `Vm` | address-space reservation, for arenas |
| `env.fs` | `&Fs` | the file system |
| `env.net` | `&Net` | sockets |
| `env.clock` | `&Clock` | wall and monotonic time, timers |
| `env.rand` | `&Rand` | OS entropy |
| `env.stdin`, `env.stdout`, `env.stderr` | `&Reader`, `&Writer` | standard streams |
| `env.gpu` | `?gpu.Device` | the GPU, if there is one |

Authority starts only here. The capability types in this table cannot be constructed
outside `std`
(section 4.2), so safe code performs an effect only with a value that traces back to
`main`'s `Env`. Code that was given a capability can park it in a `static` behind a
lock for other code to pick up, and `ingot audit` lists every such `static` so that
this is visible. `@debug("fmt", args...)` is the single built-in exception: it writes
to standard error from anywhere, and `ingot audit` lists it too.


### 33.2 Dependencies and workspaces

```toml
[deps]
csv = { path = "../csv" }
zstd = { git = "https://example.com/zstd-ingot", rev = "4f1c...", hash = "sha256:9f2c..." }
```

* **A git dependency** is pinned in the manifest that names it: `rev` says where to fetch
  and `hash` is what is checked (E1703), so a mirror or a moved tag cannot change a
  build. All three keys are required. `rev` is anything `git` can fetch: a commit, a
  tag or a branch. The hash is SHA-256 over the files a build can
  read: every `ingot.toml` and every `.ingot` file in the dependency's directory tree
  (nested packages included, a `.git` directory excluded), and every file a manifest
  names (`asm` sources, a profile). For each, in byte order of the relative path with `/`
  separators: the path's length, the path, the content's length, the content, each
  length as eight bytes little-endian. It is written `sha256:` followed by the 64 lowercase
  hex digits of the 32-byte digest.
* **The cache.** Git dependencies are fetched with the system's `git` into a cache,
  `$INGOT_CACHE` or else `~/.cache/ingot`, one directory per hash, named by its 64 hex
  digits and holding the files of the checked-out `rev`. `build`, `check` and
  `test` read the cache and check the hash on every load; a git dependency that is not
  there is E1712 (`ingot deps fetch` fetches it).
* **A path dependency** is not pinned: it is your own source, in the same repository or
  workspace. Its `path` is relative to the manifest that names it, and its directory
  must have an `ingot.toml` (E1701 at the entry otherwise). A path dependency of a git
  dependency must stay inside that dependency's tree, so that its hash covers it (E1701
  at the `path` otherwise).
* **There is no lock file.** A dependency's own manifest is inside its hash, so the root
  manifest determines the whole graph.
* **Updating** is a command that edits the manifest: `ingot deps update NAME [--rev R]`
  fetches, computes and writes `rev` and `hash`; the `rev` it writes is the commit it
  fetched, even when given a branch or tag, so the two always name the same content.
  `ingot deps` prints the graph and
  `ingot deps fetch` fills the cache. `build`, `check` and `test` never use the network.
  E1703 has no fix edit: accepting changed content is a deliberate command.
* **The graph** is walked breadth-first from the root, each manifest's `[deps]` in name
  order; `ingot deps` lists packages in this order, and "reached second" below means
  later in it. The dependencies must not form a cycle (E0303 at the `[deps]` entry that
  closes it).
* **One package per name.** A package is identified by its `name`, and a build holds one
  package per name. Two git sources are the same content when their hashes are equal,
  and two path sources when they name the same directory; anything else is different. If
  the graph reaches two different contents under one name, that is E1708 at the entry
  reached second, naming both chains. The root's `[override]`, whose entries have the
  form of `[deps]` entries, picks the one used everywhere; an override of a name the
  graph does not reach has no effect, and `[override]` in any manifest but the root's
  has none either. The key in `[deps]` must equal the package's `name` (E1701 at the
  key otherwise), and renaming is at the import only (`import zstd.frame as zf;`).
* **A dependency's errors are the build's errors.** Diagnostics are reported for every
  package of the graph, `std` excepted. A file of a dependency is shown as the
  package's name followed by its path in that package, `csv/reader.ingot`, as `std`'s
  files are shown as `std/...`.
* **No dev-dependencies.** An import used only by a `test` block is still an import of
  the module. A dependency that only tests use costs a fetch and nothing in the
  executable, since unreached code is not compiled.
* **Workspaces.** `[workspace] members = ["tools/*"]` in a root manifest gives one build
  directory and one `[override]` table to all members, and `check`, `test` and `fmt`
  at the root run over every member. A root may be a package too; a manifest with
  `[workspace]` needs no `name`, and without one it is not a package. A member is a
  directory relative to the root; `*` may only be a whole last segment, and stands for
  every subdirectory with an `ingot.toml`, in byte order. A member's own `[workspace]`
  and `[override]` have no effect. A command run inside a member uses the nearest
  workspace above it that lists the member (its `[override]`), and shows paths as for
  any package: the member's own files relative to it, other packages as `name/...`.
  When a command runs at the workspace root, the files of its members are shown
  relative to the workspace root, however they are reached, and a diagnostic two
  members share is reported once.
* **`[link]` is the union** over every package in the build, without duplicates,
  in package order. The build summary lists the result. Executable builds and tests
  link the selected target's `libs` and `frameworks`. Use system names such as
  `libs = ["z"]` and `frameworks = ["Accelerate"]`. Empty names, paths, flags
  and response files are E1701. The linker checks availability, so `check` and
  `cost` can succeed when a named library is missing. Only `std` can declare
  assembly sources in `[link.<target>] asm` (E1701 elsewhere). `ingot audit`
  lists the files.
* **`[runtime]` is the root's** and has no effect in a dependency.
* **Targets.** Building or checking for a target needs every package in the graph to
  list it (E1709 at the `[deps]` entry otherwise; for the root itself, at its `targets`
  key). `--all-targets` uses the root's list.
* **`std` is tied to the compiler.** It ships with it, is not in `[deps]`, cannot be
  overridden (a `[deps]` or `[override]` entry named `std` is E1701), and is not hashed
  per package. `ingot = "0.4"` states the oldest compiler
  a package works with, as `MAJOR.MINOR`, compared as two numbers (E1710 when the
  compiler is older, E1701 when the value has another form).
* **Output.** `ingot build` produces an executable by default. On a target with
  object support, `ingot build --emit=obj` stops before linking and produces
  a position-independent relocatable object. It requires a root `main` or
  an `export fn`. Only exported functions expose a C interface. The object
  retains an ordinary `main` under its mangled name with hidden visibility.
  Packaging a C-callable library is deferred (rationale section 12).
  In an executable only the `export fn`s and the entry are global.
  Two `export fn`s with one name in a build are
  E1711, at the second in declaration order (packages by name, then modules by path,
  then position; pipeline.md §2); a package should prefix its exported names,
  and `std` uses `ingot_rt_`.
* **Incremental builds.** [`ingot build --incremental`](impl/tools.md#incremental-builds)
  takes one build request per input line. The compiler reloads the project
  and may reuse successful checks, generated IR and native objects within
  that process. Each successful request links a fresh executable. Splitting
  the program into compilation units can change optimization and binary size.
* **Reproducible output.** No timestamps, a build identifier computed from content (ELF
  build-id, Mach-O UUID), no absolute paths (inputs are passed by relative path), and a
  fixed order of inputs.

## 34. Formatting

`ingot fmt` produces the one canonical layout. The output depends on the tokens, the
comments, the author's choice of zero or one blank line between statements and between
items, and the author's grouping of imports; it never depends on where the author broke
lines. Formatting a formatted file changes nothing. `ingot fmt --check` is how a
repository enforces it.

* **What may change.** White space, trailing commas (added or removed as below) and the
  order of imports within a group. No other token is added, removed or reordered, and
  the text of comments and literals is never changed. A file with a lexical or syntax
  error is left as it is.
* **Width.** A line has at most 80 columns, counted in characters (Unicode scalar
  values), indentation included. A comment at the end of a line does not count. A line
  that is still longer after every break this section allows (a long string or name) is
  left long; strings and comments are never wrapped.

### 34.1 Within a line

* Indentation is four spaces per level. A tab never appears outside a literal or a
  comment. Lines end in `\n`, with no trailing white space, and a file ends with exactly
  one newline.
* One space around every binary operator and around `=`, the compound assignments,
  `=>`, `->`, `as`, `in`, `orelse`, `catch`, `from`, `step`, `over`, `on`, `for` of an
  `impl`, the `!` of an error type, and the `+` between bounds. No space around `..`
  and `..=`.
* No space after a prefix operator (`-x`, `!ok`, `&x`, `&mut x`, `*u8`, `?T`); one space
  after a prefix keyword (`try f()`).
* No space before `,` `;` `:`, and one space after `,` and `:` when the line goes on. No
  space after `(` `[` or before `)` `]`. No space before the `(` of a call or parameter
  list, or the `[` of generics, indexing or a type argument list. None around `.`, `.*`
  and `.[`. A closure's capture list follows `fn` after one space, and its parameter
  list follows the capture list with none: `fn [scale, &mut total](x: i64)`.
* One space before a block's `{` and inside the braces of a one-line struct literal or
  pattern: `Point.{ x: 1, y: 2 }`, `Point.{ x, .. }`. An empty block, list or literal is
  `{}`, `()`, `.{}`.
* One space before a comment at the end of a line.

### 34.2 Lines and blocks

* One statement per line. A block, function body, `impl`, `interface`, `extern` block,
  `struct` or `enum` that has any content spans several lines: `{` ends the line that
  opens it, each statement, member, field or variant is on its own line one level
  deeper, and `}` is on its own line. Fields and variants each end in `,`. Only an empty
  one is written `{}`, and 34.2's one-line blocks are the only other exception.
* **One-line blocks.** The block of a `defer`, `errdefer` or `unsafe` statement, the
  handler block of `orelse` or `catch`, the block of a `match` or `select` arm and the
  body of a closure are written
  on one line, `{ stmt }`, when all of these hold: the block holds exactly one
  statement; that statement contains no block of its own; no comment is inside the
  braces; and the whole line fits. Otherwise the block spans several lines as any other.
  Function bodies and the bodies of `if`, `else`, loops, `scope` and `when` are never
  one-line: control flow and a named function always show their body on its own lines.

  ```ingot
  defer { buf.free(); }
  unsafe("p points at a live i64") { @atomic_store(p, y, s); }
  let n = parse(text) orelse { return .none; };
  .less => { return -1; }
  xs.each(fn [scale, &mut total](x: i64) { total.* += x * scale; });
  ```
* `}` and a following `else` share a line: `} else {`, `} else if x {`.
* Each `match` arm starts its own line. An expression arm ends in `,`, the last one
  included; a block arm does not.
* A struct literal, array literal, tuple or `if` expression whose branches are single
  expressions may stay on one line when it fits.
* Blank lines: a run of blank lines becomes one, and there is none after a `{` or
  before a `}`. Between statements (in any block, function bodies included), and
  between items, members, fields, variants, `match` arms or `select` arms, the author's
  zero or one is kept. A file
  starts with its first comment or token.
* Comments on their own line are indented as the code they precede. Doc comments stay
  directly above their item.

```ingot
// before
impl Point { pub fn norm2(self: &Point)->i64 { let x=self.x*self.x; return x+self.y*self.y; } }

// after
impl Point {
    pub fn norm2(self: &Point) -> i64 {
        let x = self.x * self.x;
        return x + self.y * self.y;
    }
}
```

### 34.3 Breaking long lines

A statement, header or arm that fits in 80 columns is written on one line, whatever its
layout in the input. One that does not is broken at its outermost breakable
construct, and each resulting line is then checked again the same way. There is no
break after `=` or `=>`. When a line holds several lists or one-line blocks (a
function's generic parameters and its parameters; a type's generic arguments and a
struct literal's fields; two calls joined by `orelse`), the last one breaks first, and
an earlier one only if the line still does not fit. A function's result is the
exception: its parameters break before any list in its return or error type, and the
result follows the closing parenthesis (the `alloc_slice` example below):

```ingot
var heap = MaxHeap[i64, 8].{
    items: [8]i64.{ 0, 0, 0, 0, 0, 0, 0, 0 },
    len: 0,
};
```

* **Lists** (arguments, parameters, generic parameters and arguments, captures, tuple
  elements, struct literal fields, array elements, struct pattern fields) break
  all-or-nothing: the opening bracket ends the line, every item goes on its own line one
  level deeper and ends in `,`, and the closing bracket starts the next line at the
  original level, followed by the rest of the construct. Items are never packed several
  to a line.

  ```ingot
  pub fn alloc_slice[T: Copy](
      self: &Arena,
      n: i64,
      fill: T,
  ) -> []mut T ! AllocErr from self {
  ```

* **Operator chains** break before each operator of the lowest precedence in the
  expression, every continuation one level deeper than the line it continues:

  ```ingot
  let total = header.len
      + payload.len
      + checksum_bytes(header.kind, payload.len);
  ```

* **Method chains** of two or more calls break before each `.` that follows the first
  segment, one level deeper:

  ```ingot
  let words = text
      .split(" ")
      .filter(nonempty)
      .count();
  ```

* A construct with a comment inside its brackets, on a line of its own or at the end of
  a line, is always written broken: a `//` comment runs to the end of its line, so
  nothing else can follow it, and moving it would change what it is attached to. A
  one-line list never ends in `,`; a broken one always does.
* A closure body that spans several lines breaks the list it is an item of, so the body
  is indented under its own line.
* **Headers.** A long `if`, `while` or `when` condition breaks as the expression it is
  (operator or method chain), never after the keyword or before `{`. A long `for`
  header breaks inside the iterated expression or range, never before `in` or `step`.
  A long `select` arm breaks the call's argument list; `=>` stays on the header line.

### 34.4 Imports

Imports come first, one per line. Blank lines divide them into groups, which are kept;
within a group they are sorted by the byte order of their text after `import`. Nothing
else about them changes: a duplicate import is E0302, not a formatting matter.

## 35. Standard library outline

Only the shape is specified here. Each module gets its own document as it is designed.

| Module | Contents |
|---|---|
| `std.mem` | `Allocator`, `Heap`, `Vm`, `Arena`, `FixedBuf`, `Box`, `Arc`, `Pool`/`Handle`, `copy`, `fill`, `eq` |
| `std.list`, `std.map`, `std.set`, `std.str`, `std.ring`, `std.heap` | `List[T, A]`, [`Map[K, V, A]`](std/map.md) (open addressing), `Set`, `Str[A]`, fixed ring buffer, binary heap |
| [`std.text`](std/text.md) | UTF-8 validation, encoding and decoding, number parsing and printing, splitting, searching (SIMD) |
| `std.fmt` | Compile-time checked format strings, custom `Format` implementations and structural output |
| `std.io`, `std.fs`, `std.net` | `Reader`, `Writer`, buffered wrappers, files, directories, memory mapping, TCP and UDP. Blocking calls park the task |
| `std.time` | `Clock`, `Instant`, `Duration`, `Timestamp` |
| `std.sync` | `Cell`, `Atomic`, `LoadOrder`, `StoreOrder`, `AtomicOrder`, `Mutex`, `RwLock`, `Once`, `Chan`, `WaitGroup`. Contents are `Owned` (section 13.6) |
| `std.task`, `std.thread` | `Scope`, `Task`, `Wait`, `run`, `set_qos`, `yield`, `canceled`, `first_of`; `thread.spawn(s, f)` for a dedicated OS thread in a scope |
| `std.testing` | `TestEnv`, `ManualClock`: what `@test_env()` gives a `test` or `bench` block (section 32) |
| `std.par` | `Split`, `chunks`, `chunks_mut`, [`for_each`](03-concurrency.md#192-visiting-each-item), `zip`, [`enumerate`](03-concurrency.md#194-numbering-remaining-items), `sum`, `map_reduce`, [`try_each`](03-concurrency.md#195-fallible-traversal), `sort`, `Arenas` |
| `std.simd` | native-width aliases (`simd.F32`, `simd.U8`, ...), chunked iteration helpers |
| `std.exec`, `std.gpu` | executors, `Device`, `Queue`, `Buffer`, `Grid` |
| `std.linalg` | dense vectors and matrices, `matmul` with target-specific implementations (such as SME and AVX-512) |
| `std.math`, `std.hash`, `std.rand`, `std.sort` | correctly rounded elementary functions with the same results on every target; hashing; PRNGs; sorting |
| `std.sys` | the `unsafe` OS layer everything above is built on, with a shared [POSIX implementation](../std/sys/posix.ingot) for macOS and Linux. Its items are `pub(pkg)`, so programs cannot import it and `ingot api std` does not print it |
| `arch.aarch64`, `arch.x86_64` | per-instruction intrinsics |

**Standard input.** `env.stdin` is a shared borrow of a `std.io.Reader`.
`reader.read(buf)` takes a `[]mut u8` and returns `i64 ! std.io.ReadErr`.
An empty buffer returns zero without consuming input. For a nonempty
buffer, zero means EOF. A positive count `n` means the read filled
`buf[..n]` with input bytes and left `buf[n..]` unchanged. A short read
makes progress and the caller can read again. A failed read reports
`ReadErr.failed`. Cancellation returns `ReadErr.canceled`. A submitted
read may have changed the buffer and consumed input before cancellation.
The reader retains no borrow of `buf` after return.

**Standard output.** `env.stdout` and `env.stderr` are distinct, unbuffered
`&std.io.Writer` capabilities. `writer.write_all(bytes)` takes a `[]u8` and
returns `void ! std.io.WriteErr`. The writer accepts the exact bytes,
including zeros, and retains no borrow of the input. For a process stream,
success means the whole slice was written. An empty write succeeds without
a system call. On `WriteErr.failed` or `WriteErr.canceled` a prefix may
already have been written. Both input and output use the
[task-aware transfer rules](std/sched.md#file-and-stream-io).

**Buffered output.** `std.io.BufferedWriter.init(out, scratch)` borrows
an `&Writer` and an exclusive `[]mut u8`. Its `writer()` lends an `&Writer`
for `write_all` and `@format`. Success on that writer can leave bytes pending.
`flush()` delivers pending bytes through all layers. The linear buffer
must be consumed by `finish()`, which flushes, or `discard()`, which drops
only its pending bytes. Buffering alone need not issue a transfer. A
failed write or flush makes later writes and flushes on that buffer
return the original error without replay. `finish()` consumes the buffer
even on failure. See [buffered output](std/plan.md#buffered-output).

**Format strings.** `@format(writer, literal, args...)` takes a
`&std.io.Writer` and returns `void ! std.io.WriteErr`. Evaluate the writer
and arguments once, left to right, before writing. Formatting borrows its
arguments for reading. The first write error stops further output and is
returned to the caller. `@debug(literal, args...)` writes to standard error
on a best-effort basis and returns `void`. Neither form adds a newline.

The format string is a string literal. A placeholder is `{}` or `{:spec}`,
and `{{` and `}}` are literal braces. `spec` is
`[<|>][0][width][.precision][x|X|b|o]`. Arguments are used in order and their count
must match the placeholders. A `[]u8` prints as text, and with `x` as hex bytes. A float
prints as the shortest text that reads back to the same value, unless a precision is
given. What each part of `spec` allows:

| Part | Allowed on |
|---|---|
| `<`, `>` and `width` | every type |
| `0` (pad with zeros) | integers and floats |
| `.precision` | floats |
| `x`, `X`, `b`, `o` | integers; `x` and `X` also on `[]u8` and `[]mut u8` |

The decimal `width` sets a minimum field size in output bytes. Both width
and precision range from 0 to `9223372036854775807` inclusive. Leading
zeros are allowed. A precision requires at least one digit after the
period. Longer values print in full. Count the minus sign as one byte
and each hex-encoded byte as two. Raw byte slices
use their byte length even when the bytes form multibyte characters.

`<` aligns left, adding spaces after the value. `>` aligns right, adding
spaces before it. Integers and floats default to right alignment. All
other values default to left alignment. Width applies once to the whole
field, including delimiters, escapes and any bytes written by a custom
printer. For example, `[{:8}]` prints `[true    ]` for `true` and
`[{:>8}]` prints `[  (1, 2)]` for `(1, 2)`.

For a right-aligned finite number, `0` inserts
zeros after any minus sign. Explicit `<` takes precedence over `0`.
For example, `{:06x}` prints `-31` as `-0001f`, while `{:<05}` prints
`-31` followed by two spaces.

For a finite float, `.p` requests fixed-point decimal notation with exactly
`p` digits after the decimal point. Round the exact binary value to the
nearest such decimal. On a tie, choose the one with an even last digit.
With `.0`, omit the decimal point. Preserve the sign of negative zero,
including a negative value rounded to zero. Apply padding after rounding.
Without precision, a field uses the same digits and exponent as `{}`.
Infinity and NaN print as `inf`, `-inf` and `NaN`. They ignore precision
and always use spaces for padding.

| Field | Input | Output |
|---|---|---|
| `{:.0}` | `2.5` | `2` |
| `{:.0}` | `3.5` | `4` |
| `{:.2}` | `9.999` | `10.00` |
| `{:08.2}` | `-0.001` | `-0000.00` |

A malformed placeholder, a spec the argument's type does not support, or a count
mismatch is E0422.

**Custom formatting.** When a value has a [`Format` implementation](01-core.md#44-interfaces-and-implementations),
the compiler calls it once per occurrence reached, with a shared borrow
of the value. This also applies to elements,
visible fields, active payloads and errors returned by `main` or a test.
The implementation chooses what to expose. For example, this prints
`#0007` for `Ticket.{ id: 7 }` and `.some(#0007)` for an optional holding it.

```ingot
import std.fmt.Formatter;

struct Ticket {
    id: i64,
}

impl Format for Ticket {
    fn format(self: &Ticket, out: &mut Formatter) {
        out.write("#");
        @format(out, "{:04}", self.id);
    }
}
```

`out.write(bytes)` writes a `[]u8` verbatim. With an `&mut Formatter`
destination, `@format(out, literal, args...)` uses the same checked grammar
and evaluation order as the writer form. Both calls return `void`.
The first write error stops output through the formatter, including
further automatic calls to nested printers. It does not interrupt the
current method or skip evaluation of later expressions in its body.
The outer `@format` on a writer returns the error. `@debug` discards it.

Right alignment of a structural or custom value can delay the first
write until the field ends or has enough bytes to fill the width.
This lets the printer run once even when the size depends on its output.
The M4 runtime holds up to 256 pending bytes inline. Requesting `>` with
a width of 258 or more can require temporary VM storage. The runtime
acquires it only as the pending output grows and releases it on success
or failure. A storage failure yields `WriteErr.failed`. [Section 31](#31-cost-reports-and-guaranteed-check-removal)
describes how to locate these calls. Numbers, byte slices and left-aligned
fields need no such storage for their own padding.

**The structural form** is what `{}` prints for a type with no applicable
`Format` implementation. The compiler generates it per printed instance
(phase 11). It does not satisfy a `Format` bound or appear in `ingot api`.
It writes the value as the language writes it: `ParseErr.bad_digit(120)`,
`Point.{ x: 1, y: 2 }`, `(1, 2)`, `[1, 2]`, `.none`. A type is named as declared, with
its generic arguments and without its module path (`Pair[i64, bool].{ a: 1, b: true }`).
A nested byte slice is a string literal with escapes (`"a\n"`). Other
slices and arrays print as `[a, b]`. A result prints its active payload as
`.ok(value)` or `.err(error)`. The value of `void` prints as `()`, as in
`.ok(())`. Vectors and masks print their type and lanes in increasing
index order, for example `i64x2.{ -1, 2 }` and `boolx2.{ true, false }`.

Raw pointers print as `<pointer>`, ordinary borrows as `<reference>`,
function pointers as `<function>` and closures as `<closure>`. Dynamic
borrows print as `<dynamic>` except for `&dyn Format`, which calls the
selected method. These markers reveal no address, referent or capture.

The structural form prints only fields visible to the caller and `..`
for the rest. The `main` error line (section 33.1) and a failed test
(section 32) use the visibility of the module declaring `main` or the test.

Library conventions that every module follows:

* A function that allocates takes an allocator or belongs to a container that has one,
  and returns `! AllocErr` or an error enum with a `from AllocErr` variant.
* A function that takes a value and may fail to store it requires the value to be
  `Discard`, and drops it on failure. Its second form, named `_or_return`
  (`push_or_return`), takes any `T` and gives the value back in its error,
  `! AllocFail[T]`.
* A function that performs I/O takes the capability it needs as a parameter.
* A linear type's consuming function is named `deinit` when it cannot fail, and has a
  specific name (`close`, `commit`, `join`, `unlock`) when it has meaning beyond
  release.
* A function that returns a borrow into a container is named for it (`items`, `get`,
  `get_mut`), and a function that copies out says so (`to_owned`, `clone_into`).
* Nothing in `std` panics on bad input. A trap in `std` is a bug in the caller's use of
  indices or in `std`.
* The public API is the same across supported targets. Paths, arguments and environment
  values are `[]u8`. On Windows `std` converts to and from UTF-16 at the system boundary
  using WTF-8, so every Windows file name survives a round trip. `std.fs` accepts `/` as
  a separator everywhere.
* `std` exposes no concept that only one system has (`fork`, signals, drive letters as a
  type). Where behavior cannot be made the same, the difference is documented on the
  function and not hidden.
