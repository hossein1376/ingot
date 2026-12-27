# Compiler pipeline and implementation constraints

This file fixes the order in which a compiler does things, what each phase may assume
about the phases before it, and the behavior that the specification requires but that is
not about the meaning of programs: ordering, determinism, error recovery, lowering and
code generation. "Must" marks a requirement. Everything else is advice.

## 1. Phases

```
 source files ─► 1 load ─► 2 lex ─► 3 parse ─► 4 when ─► 5 resolve ─► 6 signatures
                                                                          │
   10 remove checks ◄─ 9 ownership ◄─ 8 lower to CFG ◄─ 7 type-check bodies
          │
          ▼
   11 instantiate ─► 12 optimize ─► 13 emit ─► 14 link
```

| # | Phase | Input | Output | Error groups |
|---|---|---|---|---|
| 1 | Load | `ingot.toml`, the directory tree, dependencies | the set of packages and module files | E17xx, E0303 |
| 2 | Lex | bytes of one file | tokens with spans, comments kept | E01xx |
| 3 | Parse | tokens | AST | E02xx |
| 4 | `when` | AST, target | AST with untaken `when` branches removed | E0612, E1606 |
| 5 | Resolve | all ASTs of a package | every name bound to a declaration | E03xx |
| 6 | Signatures | item headers | types of all items, layouts, interface tables, type properties | E05xx, E08xx, E1206, E1303, E1410, E15xx (signatures), E16xx |
| 7 | Type-check | function bodies | typed tree | E04xx, E06xx, E07xx, E08xx, E13xx, E14xx (shape rules), E15xx |
| 8 | Lower | typed tree | one CFG per function, checks explicit | none |
| 9 | Ownership | CFG | the same CFG, verified | E10xx, E11xx, E12xx, E1401 to E1403, E1407 |
| 10 | Check removal | CFG | CFG without the checks §31 requires gone, and the cost items | E0806 (rule 5 of section 6) |
| 11 | Instantiate | generic CFGs, roots | 11a: the set of instances; 11b: one CFG per instance | E0806, E0809, E0810, E1514, and E0521, E0515, E1502, E1504 for a value from a constant generic argument, only (section 6a) |
| 12 | Optimize | CFGs | CFGs or back-end IR | none |
| 13 | Emit | | object code, kernel shaders | none |
| 14 | Link | | executable | linker failures, reported as the compiler's own exit status 2 |

`ingot check` runs phases 1 to 10 and phase 11a (section 6a), and nothing else of
phase 11. It needs no `main` and no linker.

Use [compiler timings](tools.md#compiler-timings) to measure these phases.
The `specialization` measurement includes discovery and instance checks
in phase 11a, plus native instance collection in builds. Work done on
standard-library bodies has its own measurements, including on-demand
type checking during discovery.

### Requirements on the order

* **Phases 2 and 3 are per file. A file with an E01xx or E02xx error contributes no
  declarations** to later phases, and names that would have resolved into it are
  poisoned (section 3), not reported as undefined.
* **Phase 4 runs before name resolution.** That is why a `when` condition may use only
  `@target`, literals, comparisons and `&& || !` (§7.3): such a condition is evaluated
  with no symbol table at all.
* **Phase 5 resolves a whole package at once**, since modules of one package may import
  each other in cycles (§2). Packages are processed in dependency order.
* **Phase 6 finishes for all items before phase 7 starts for any body.** A body is
  checked against signatures only, never against another body. This is what "all
  checking is local to one function" means in the implementation: phases 7 to 10 can run
  for every function independently and in any order. Kernels and kernel helpers are no
  exception: each body is checked alone against §27.1. The one check that spans bodies
  is a cycle among kernel helpers (E1511), found from their call edges once phase 7 has
  typed them all. Constant evaluation is the one exception: a body that a constant
  expression calls goes through phases 7 and 8 when the constant is evaluated (§4.6).
* **Generic bodies go through phases 7 to 10 once, uninstantiated**, with type
  parameters as opaque types that have exactly the properties their bounds grant.
  Phase 11 reports only what depends on the value of a constant generic argument, on
  the depth of instantiation, or on the executor of a `dispatch`: E0806 (a constant
  expression that depends on a generic argument traps), E0810 (an `@static_assert`
  whose condition depends on one is false), E0521, E0515, E1502 and E1504 (a length, an
  alignment or a lane index computed from one is out of range), E0809 (depth) and E1514
  (a kernel type the chosen executor lacks). If an implementation finds another error
  only after instantiation, the bound system in the specification has a hole: fix it
  there.
* **Phase 9 never changes the program.** It accepts or rejects.
* **Phase 10 is required in every build mode**, including `--fast`, because the
  specification promises those removals and `ingot cost` reports them.

### Sharing parsed syntax

Parsing is independent of the target. A multi-target check and an editor
session can share a file's original tree and parse diagnostics while its
source index, path and contents stay the same. These trees live only in
the process. Fresh invocations can reuse the [resolved standard library](#reusing-the-resolved-standard-library).

The parser input tells us whether a module can contain a `when`. Without
that keyword, resolution reads the original tree directly. For a module
that might contain a `when`, phase 4 gets a private tree before selecting
branches. This also covers trees supplied without their tokens. Each
target resolves the resulting declarations and imports separately, since
even an unconditional file may refer to a target-dependent name.

### Reusing the resolved standard library

The implicit standard library comes first in dependency order. It can
resolve its names without knowing which packages will import it. When
building the compiler, the [build script](../../crates/driver/build/stdlib.rs)
parses the library once and runs the ordinary resolver for each supported
target. The compiler embeds the definitions, module tables and resolved
syntax (HIR) for successful targets. Targets with byte-identical function
body data share one copy. The format is private to that build.

Each invocation loads the library normally, including editor overlays.
The [driver](../../crates/driver/src/pipeline/prefix.rs) compares the target,
ordered source paths and bytes (including the manifest), module names and
source indices before using the embedded data. Moving an identical library
to another directory preserves the match. An edit, a missing entry or a
load error takes the ordinary path. An explicit check of `std` always
processes it from source.

Cargo tracks the existing library inputs individually so that writing
outputs under `std/target` does not rebuild the compiler. Adding a new file
alone can leave the embedded copy out of date until the build script runs
again. The source comparison still detects the new file immediately.

The library's file indices are stable because its files come first.
The hidden builtin source comes after the entire graph, so the resolver
sets its file index for the current invocation. Applications and dependencies
then resolve against the restored definitions. Phase 6 still checks
declarations across the whole graph. The [verified source digest](#implicit-standard-library)
separately controls which library bodies a native build can lower on demand.

This reuse requires no writes to the [Git dependency cache](../05-tooling.md#332-dependencies-and-workspaces)
or to the source tree. Application packages can import other packages,
so identical source bytes alone would not establish that their names
resolve to the same definitions.

### Incremental editor checks

`ingot serve` and `ingot-lsp` share an in-memory [session](../../crates/driver/src/session.rs).
It caches recent root and target pairs, with room for one all-target check
and one additional package analysis.
Checks and queries reload the effective sources, manifests, dependency graph
and standard library, including overlays. Identical inputs reuse the result.
This also catches edits to unopened files even when their lengths and
timestamps stay the same.

After an edit, resolution and declarations run again.
The [body cache](../../crates/driver/src/pipeline/incremental.rs)
can skip phases 7 through 10 for independent, unchanged functions. It checks
definition identities and type indices, then adjusts local IDs, source spans,
diagnostics and fixes to the new revision. Changes to supported free-function
signatures also invalidate bodies that reference those functions. Instance
discovery runs on the current graph.

After a successful check, the session can also reuse the empty report of
the move, origin and loan analyses for **unchanged dependencies**. It takes
packages in dependency order and stops before the first package containing
an edit. For a diamond ordered `base, left, right, app`, editing `app`
keeps all three dependencies. Editing `left` keeps only `base`, and editing
`base` keeps none. This covers bodies that cannot reuse a typed function
or CFG, including tests and closures. It retains no loan or move state.

The source comparison covers every module byte, including inactive code.
Only ordinary function bodies may differ. Headers, definitions, type
indices for declarations, impls and the rest of the source must match
across the graph, even in later packages. A body reached by the interpreter
during declaration or body checking can affect other packages. Changing
such a body disables this reuse. The check must also reach phase 9 without
diagnostics, unsupported features or exhausted property analysis.

Task checks and check removal still run on newly lowered CFGs. Every edit
checks instances again, including new calls to unchanged generic functions.
An error prevents the next revision from reusing a clean dependency report.
The session can still relocate independent per-function diagnostics. After
16 revisions reusing the same type table, the server drops the old table
and function entries to bound retained history. The empty dependency
report carries no arena IDs, so it remains eligible at that boundary
under the same checks, including matching declaration type indices.
No state survives a compiler restart. Fresh CLI checks and builds never
read or write this session cache.

## 2. Determinism

A build must be a pure function of the source bytes, the compiler version, the target
and the manifest.

* No output may depend on hash-map iteration order, pointer values, thread scheduling,
  the current time, the host name, absolute paths or the environment.
* Declarations are processed in a canonical order: packages by name, modules by path,
  items by source position. Instances are ordered by their mangled name.
* Diagnostics are sorted as [diagnostics.md](diagnostics.md) section 1 says, after all
  phases that will run have run.
* Parallelism inside the compiler is allowed and expected (phases 7 to 10 per function).
  It must not be observable.
* Paths in debug information and trap messages are relative to the package root.
* The output files are reproducible too: no timestamps (`/Brepro` for PE), a build
  identifier computed from content (ELF build-id, Mach-O UUID), no absolute
  input or temporary paths, and a fixed order of inputs. The output file's
  own name may be part of it because `ld` signs an arm64 executable with that
  name. On M4 the debug map uses a fixed relative object name with timestamp
  zero. The [reproducibility tests](../../crates/driver/tests/reproducible.rs)
  compare the executable and LLVM input across build directories in both
  modes, including DWARF in the ELF executable or the complete dSYM bundle.

## 3. Error recovery and poisoning

The compiler reports every independent error and nothing that merely follows from one.

* **Parser recovery.** On E0201 the parser skips to the next `;` or to the token that
  closes the innermost open bracket, whichever comes first, and resumes. It reports at
  most one E02xx per statement and per item header.
* **Poison.** An expression that failed to type-check has the poison type. A name that
  failed to resolve is bound to a poison declaration. Any operation with a poison
  operand yields poison and reports nothing. A function whose signature contains poison
  is callable, and calls to it yield poison.
* **Phase gates.** A function body with any error from phase 7 does not enter phases 8
  to 10. Other functions do. So one type error never produces ownership errors in the
  same function, and never hides ownership errors in others.
* **One diagnostic per cause.** For a given loan and a given conflicting access, one
  E11xx is reported, at the first conflicting access in source order. For a given moved
  place, one E1001 per use is reported, but uses that are only reachable through an
  earlier reported use in the same statement are skipped.

## 4. Front-end requirements

### 4.1 Lexing

* Maximal munch, with these exceptions: after a `.` token a digit run is an integer
  (tuple field), and `..` and `..=` are single tokens, so `0..n` is `0` `..` `n`.
* Operators that must be single tokens: `+% -% *% +| -| *|`, their assignment forms,
  `.*`, `.{`, `.[`, `..`, `..=`, `=>`, `->`, `<<=`, `>>=`.
  `-|` followed by an operand is the saturating subtraction. A closure cannot make this
  ambiguous because closures begin with `fn`.
* `&mut` is two tokens, `&` and `mut`.
* The lexer classifies names into `IDENT`, `TYPE`, keyword, scalar type, vector type and
  contextual word by spelling alone.
* Comments are kept on the token stream's side channel with their spans, for `fmt` and
  for doc comments.

### 4.2 Parsing

* The AST keeps every token's span, including parentheses and trailing commas, so that
  fix edits and `ingot fmt` can be exact.
* The parenthesization rule and the ban on chained comparisons are checked while
  parsing binary expressions, not afterwards.
* A statement that begins with `if`, `match`, `spawn`, `dispatch` or `unsafe` is parsed
  as the statement form. The same keyword anywhere else begins the expression form.

### 4.3 Name resolution

* Scopes, innermost first: block locals, function parameters and generic parameters,
  module items and imports, builtin types. There is no prelude. The builtin names are
  the ones listed in section 8 of the specification; everything else is imported. The
  compiler also knows some `std` items by path (section 8 below), but a program reaches
  them only by importing them.
* Value identifiers and type identifiers are separate namespaces. Variants, fields and
  methods are resolved by type during phase 7, not here.

### 4.4 Types and literals

* Type equality is nominal for structs, enums and interfaces, and structural for
  everything else. Two instances of a generic type are equal if their arguments are.
* An untyped literal is typed by unifying with the expected type if there is one, then
  by defaulting (`i64`, `f64`). The expected type flows down from annotations,
  parameter types, return types, field types and the other operand of a binary
  operator. It never flows from a later use of the variable.
* For `v.name(...)`, strip borrows from the type of `v` to get `T`. Search
  `impl T`, the interfaces `T` implements and the bounds of a type parameter
  or associated type. Insert the receiver borrow the method's `self` type asks for.
* Exhaustiveness of `match` uses the usual matrix algorithm over constructors. Integer
  ranges are intervals. A guard makes its arm count for nothing.

### 4.5 Type properties

Computed once per type in phase 6, by structural recursion with a fixed point for
recursive types (through `Box`, pointers and generic arguments), starting from "has the
property" for `Copy`, `Send`, `Sync` and `Owned` and from "not linear":

| Property | A struct, tuple, array or enum has it when |
|---|---|
| `Copy` | it is declared `copy` (structs and enums) and every part is `Copy` |
| linear | it is declared `linear` or any part is linear |
| view | any part is a view |
| `Send`, `Sync` | every part is, unless an `unsafe impl` says so directly |

A parameter or associated type has a property only if a bound grants it.
The key for `S.Item` includes both the parameter and the associated
declaration. A call, reference to a generic function, type application
or implementation match substitutes its arguments, resolves the
associated aliases and checks each requirement on its own subject.
The [proof and comparison](../../proofs/core/projection-bounds.md)
cover the built-in property implications. The [origin analysis](checker.md#45-calls)
also accounts for references held by the resolved types.

The checker rejects a cyclic requirement on an implementation. It
currently allows up to 64 nested checks of implementations with associated
type bounds. Re-entering an associated alias during expansion requires
a strictly smaller base contained in the previous base.

### 4.6 Constant evaluation

Constant expressions (spec §9) are evaluated where they are needed. Phase 6 needs array
lengths, enum tags, `align(...)`, constant generic arguments, and `const` and `static`
initializers. Phase 7 needs the condition of an `@static_assert` in a body.

Checking an initializer can also trigger [validation of concrete types](../../crates/sema/src/checks.rs)
queued while reading signatures. Within one batch, the checker remembers
which fully instantiated types passed both the array-length and size
checks. It only reuses a result for the same root type. Nested walks can
reach the recursion limit at different depths. If the type table contains
a deferred layout query such as `@sizeof(T)`, the checker skips this reuse
because more layouts can become available during the batch. Function
pointer ABI checks and invalid uses still run at each source location.

* **Two paths.** Some expressions are made only of literals, arithmetic, comparisons,
  `&& || !`, `as` between integers, `@sizeof`, `@alignof`, `@offsetof`, `@lanes`,
  `@target` and other such constants. Phase 6 evaluates those directly. Every
  other constant expression is
  evaluated by interpreting a CFG: a call, a struct, tuple, array or enum value, a
  float, a `match`, and so on. The expression's own initializer is typed (phase 7) and
  lowered (phase 8) like a body, and so is every function the evaluation reaches. Both
  paths use one arithmetic module, which check folding (§6) uses too, so a constant and
  a run-time value of the same expression never differ.
* **Bodies are pulled forward.** A body that an evaluation reaches goes through phases 7
  and 8 at that moment, at most once, and the later phases reuse the result. The
  signatures it needs are computed on demand, as phase 6 always does. The impl tables
  are built before any interpretation starts. A constant that an impl header needs is
  evaluated only on the direct path.
* **E0812.** A constant depends on itself, and is E0812, when its evaluation needs:
  - the signature or body that asked for it, including an `@offsetof` query
    that needs the struct declaration being checked,
  - its own value, through any chain of constants, signatures and bodies, or
  - the impl tables, when it is a constant in an impl header that the direct path
    cannot evaluate.
* **Errors in a pulled-forward body.** They are reported once, as phase 7 would report
  them. The constant then has no value and nothing more is said about it.
* **The interpreter runs the program's semantics.** Every check of §5 runs, so a check
  that phase 10 would remove changes nothing. A failing check or a trap terminator is
  E0806, with the trap's code and text. Phases 9 and 10 have not run on a
  pulled-forward body. A read of storage that holds no value (moved, never initialized,
  or ended) means phase 9 will reject the body. The constant then gets no value and no
  diagnostic of its own: phase 9 reports the body.
* **E0807.** The following operations are not constant:
  - reading a local or parameter of the enclosing function, which only an
    `@static_assert` in a body can do;
  - reading a `static`'s value;
  - executing an `unsafe` block or expression;
  - calling an `extern` function;
  - executing `spawn`, `par for`, `select`, `dispatch`, `@debug` or `@format`.

  Taking the address of a static is constant: the value is that address.
* **Where E0806 and E0807 point.** The primary span is the operation. When that
  operation is inside a called function, a `call` label marks the call in the constant
  expression that led there.
* **E0808: the limits.** They are part of the language, so every compiler gives the
  same answer:
  - at most 2^24 steps, where a step is one CFG statement or terminator executed,
    counted over the whole constant expression;
  - calls nested at most 1024 deep. A constant evaluated while a pulled-forward body
    is typed (an `@static_assert` or an array length in it) is its own constant
    expression for the other two limits, but its calls count toward the depth of the
    evaluation that pulled the body, so a chain of such evaluations is bounded too;
  - at most 2^24 bytes of values live at once.
* **Generic functions** are interpreted uninstantiated, and the call's type and
  constant arguments are substituted while the CFG runs. `@sizeof(T)` and a call
  through a bound use the concrete argument.
* **Floats** are IEEE 754 binary32 and binary64, and each operation is rounded to its
  type with round-to-nearest-even.
* **Numeric builtins** use the [same overload](../builtins.md) at compile time
  and at run time. Evaluate the arguments once in source order, including an
  unused fallback. Apply the scalar operation independently to each lane.
* **The value of a constant** is a tree of the following:
  - scalars: integers, `bool` and floats;
  - vectors in lane order;
  - aggregates: a struct, tuple or array, or an enum variant with its payload;
  - string literals;
  - function values;
  - the addresses of statics and literals.

  A borrow of anything else cannot reach a constant's value, because phase 9 rules out
  returning a borrow of a local.

## 5. The CFG

Phase 8 lowers each function body to a control-flow graph that phases 9 and 10 share.
Its exact form is the implementer's choice. It must have these properties.

* **Locals.** One per parameter, per `let`/`var`, and per temporary. Each has a type and
  a storage range: for a named local, the points between its declaration and the exit of
  its block; for a temporary, until the end of the statement that contains it (§11). In
  the header of an `if`, `match`, `while` or `for` that is the end of the whole
  statement, and for a loop, of each iteration.
* **Places** are a local or a `static` followed by projections: field, tuple index,
  element (index not recorded), dereference of a borrow, enum payload. A place rooted at
  a `static` takes no loans (§12).
* **Statements** are one of: assign `place = rvalue`; storage start and storage end of a
  local; `cancel(σ)`, which sets a scope's cancel flag and is a use of the scope local `σ`; a check with
  its operands and its source span; and "no-op with a use", which marks a read for
  liveness. The check kinds, one per trap that phase 10 can reason about:

  | Kind | Trap | Guards |
  |---|---|---|
  | `bounds` | T01, T02, T14 | an index (T01) or a slice (T02), and with a width `k` the vector accesses `@load`, `@store` and the `_tail` forms (T14) |
  | `overflow` | T03 | `+ - *`, unary `-`, and their assignment forms |
  | `division` | T04, T05 | `/ %`: one check with two outcomes |
  | `shift` | T06 | `<< >>` |
  | `narrow` | T07 | `@narrow` |
  | `gather` | T14 | the index ranges of `@gather` and `@scatter`; never removed |
  | `scatter_distinct` | T15 | distinct indices of `@scatter`; never removed |
  | `dispatch_cover` | T16 | the domain and coverage of every input and output, including for empty ranges. This check always remains and covers [own-index kernel accesses](kernels.md#why-the-accesses-are-in-bounds) |

  `@assert`, `@panic` and `@unreachable` are a branch and a trap terminator, not checks.
* **Rvalues**: a use of a place (marked *copy* or *move* by type), a constant, a unary
  or binary operation, a borrow of a place (shared or exclusive, marked two-phase or
  not), an aggregate, a cast.
* **Terminators**: goto, branch on a value, switch on an enum tag, return, call (callee,
  arguments, destination place, the block to continue in), trap, and the concurrency
  terminators `spawn`, `scope_wait`, `park`, `select`, `par_for` (body function,
  captures record, iterand) and `dispatch` (kernel, executor, range, arguments). For the
  checker, `par_for` reads every captured local through a shared borrow for the
  terminator only, and moves or reborrows the iterand; `dispatch` borrows every slice
  argument for the terminator, shared for inputs and exclusive for outputs, so one slice
  given as both is E1102 with no special rule.

Lowering must do the following, because the checker's rules are stated on the result.

* **Evaluation order** is left to right as §5.1 says, made explicit with temporaries.
  In an assignment, the index operands of the target are evaluated first, then the
  value, then the target is located, its checks run, and the store is made: the check
  sits immediately before the store, not before the value. A compound assignment reads
  the place after the value by the same rule.
* **Error exits** are a `fail` and the error arm of a `try`: the exits that run
  `errdefer` code.
* **Deferred blocks are copied to every exit of their block**, in reverse order of
  registration. `errdefer` bodies are copied only to error exits. After this there is no
  `defer` in the CFG. A value consumed in a deferred block is therefore simply moved on
  each exit path, and the linear check needs no special case for it.
* **A `waitable fn` call** becomes a call of its body, the preparation, into a temporary
  operation, then a `select` terminator over that one operation. **`select`** becomes
  the preparation calls of every arm, in order (§21), then one `select` terminator over
  the prepared operations, whose successor per arm binds the arm's pattern (after
  `try`, if the arm has it) and runs its block. The operations of the arms not chosen
  are dropped at the terminator.
* **`try e`** becomes: evaluate `e` to a temporary; switch on its tag; on `err`, convert
  (identity or a `from` variant), run the block's deferred code for an error exit, and
  return the error; on `ok`, move the payload out.
* **`catch` and `orelse`** become a switch whose error or `none` arm is the handler.
  A handler block that reaches the join produces `void`. That edge assigns
  the unit value to the result temporary after the block's side effects.
* **Receiver borrows and argument borrows** written directly in a call are created as
  *two-phase* borrows: created where they appear in evaluation order, activated at the
  call terminator. Record whether the first argument is an automatic exclusive
  receiver. Only an ordinary call moving this receiver temporary qualifies for
  shared access at reservation (§12). An explicit first argument can have the
  same type and callee. A place of type `&mut T` or `[]mut T` written as an argument, a
  receiver, a `spawn` or `dispatch` argument or a `for` iterand becomes the two-phase
  reborrow `&mut p.*` in the same way (§12), whatever the place: a local, a field or a
  dereference.
* **`@replace(&mut p, v)`** evaluates and checks the place once, then saves its
  address in a fresh two-phase borrow before evaluating `v`. Passing an existing
  `&mut T` reborrows its referent. The builtin statement activates the borrow,
  reads the old value and stores the new one through the saved address. Keep the
  original place for move, origin and range analysis. If evaluating `v` exits
  early, the borrow ends without a write.
* **Vector memory (§26.3)** evaluates the slice before the index. If evaluating
  the index can change a shared descriptor, save a copy for the load or gather.
  For a load or gather from a mutable slice, keep the source shared across
  those effects. A store or scatter saves the destination in a fresh
  two-phase borrow. Evaluate the index and value once, in order, then check
  the saved operands. Scatter checks all indices for range before checking
  for duplicates. The builtin statement activates the destination loan and
  performs the write. Unchecked operations omit the range check and follow
  the same evaluation and borrowing rules.
* **`match`** becomes switches on tags and comparisons. Bindings are moves, copies or
  borrows of the payload place according to the scrutinee (`v`, `&v`, `&mut v`). An arm
  with a guard binds by shared borrow, tests the guard, and only then moves or copies
  the bindings, so an arm that is not chosen moves nothing. Where a tag test on a place
  `π` has chosen variant `v` (an arm of `match`, `if let` or `while let`, the arms of
  `try`, `catch` and `orelse`), the chosen block starts with the statement `π is v`,
  and the block for a failed test starts with `π is not v`. These record which
  variants `π` may hold. They are no-ops for every phase but 9, which uses them for
  linear enums (checker.md §3). In a by-value tag test of a `T ! E`, the chosen block
  moves the variant's payload even when it is `Copy` or matched by `_`, since that move
  is what consumes the result. For a nested pattern such as `.err(.read(e))`,
  the compiler moves the whole error into an arm-local temporary after the
  pattern and guard succeed. It then destructures that temporary. Any linear
  values inside the error still need consuming. A borrowed match leaves the
  original result available.
* **`for`** over a range, array or slice becomes a counted loop with no check on the
  element access. Over an `Iter` it becomes a loop of `next` calls, with
  the result typed as `?Item` for that iterator. A bound index advances
  on each `.some`, including iterations that execute `continue`. A `for` over
  `[]mut T` reborrows the iterand once for the whole loop; each item holds that loan and
  takes no loan of its own. A `for` over an array value moves the whole array at loop
  entry.
* **`par for`** over a `Split` records the [generic runtime call](../std/rt.md#4-par-for)
  on the terminator. Instance discovery follows that call to the iterator's
  `len`, `split_at` and `next` implementations. The item callback is
  identified by its enclosing definition, loop statement and concrete
  substitution. This works across packages such as [`std.par.for_each`](../../std/par.ingot)
  where a local CFG index belongs to a separate lowering pass.
  A `continue` targeting the
  parallel loop exits the item callback through its ordinary cleanup path.
* **`scope s { B }`** becomes: storage start of a local `σ: Scope`; `s = &σ`; `B`; the
  deferred code of the block; storage end of every local of `B`; a `scope_wait(σ)`
  terminator; storage end of `σ`. An error exit inserts the statement `cancel(σ)`
  before the wait.
* **Checks are explicit statements**, one per place the specification says a trap can
  occur, placed immediately before the operation they guard. Phase 10 deletes
  statements; it never changes operations.
* **Every statement and terminator keeps the span of the source construct** it came
  from. Compiler-generated moves for deferred code keep the span of the statement inside
  the deferred block, and carry the span of the exit that triggered them as well.

## 6. Check removal (phase 10)

The required removals of §31 are defined here as rules on the CFG. A compiler may
remove more, but must remove at least these, and only checks that cannot fail.

Facts the analysis tracks at each point, per local of integer type: a lower bound and an
upper bound, each a constant, a constant generic parameter plus a constant, or
`len(place) + constant`. A fact about a local dies when the local is assigned (except
as below), and when a place rooted at it is borrowed exclusively. The borrow is a write
the analysis does not follow. While its loan is active nothing else can read the local
(I2), so no new fact is made, and when the loan is dead nothing can write through it.
A two-phase borrow kills the facts again at activation (the call terminator or the
`@replace` or `@swap` statement), since the local may be read in between.
A fact about `len(place)` dies when the place is assigned or an overlapping
path is borrowed exclusively, with the same rules for activation.

A vector write through a saved slice can change scalar elements only.
Its temporary cannot escape. The original descriptor and its length remain
unchanged, so the guard on that descriptor also covers the saved slice.
An index read back from a written element can change. The analysis merges
indexed projections for overlap tests, so matching such paths cannot prove
equal index values or equal lengths of two selected slices. The
[vector cost cases](../../conformance/cost/store_has_no_check.ingot) cover
both restrictions.

A rule-6 check dies with the facts about its operands. A raw pointer made from a
borrow cannot change a local behind the analysis: its write access ends at the local's next
direct use (02-memory section 15), and every fact is made by such a use. Facts come
from:

* the type's range, and widening casts (`u8 as i64` is in `0..=255`);
* an assignment of a constant;
* `x += c` or `x = x + c` with a constant `c >= 0` keeps the lower bound of `x` (and with
  `c <= 0` its upper bound): the bound is kept, not moved, so the set of facts stays
  finite;
* every length is at most 2^62 (§3), so `i <= len(a)` and a constant `c <= 2^62` bound
  `i + c`;
* a loop counter of `for i in lo..hi`: `lo <= i < hi` in the body;
* a branch taken on a comparison between a local plus a constant and a constant or
  `len(place)`, and the same comparison inside an `@assert`, from that point on;
* `x.len >= 0` for every slice and array;
* a lower bound on `len(place)` from a comparison of it with a constant, in a branch
  or an `@assert`.

| §31 rule | Remove the check when |
|---|---|
| 1 | it guards the element access generated for `for x in xs`. Lowering (section 5) emits no such check, so this rule holds by construction |
| 2, 3 | it is a bounds check on index `e` against `len(p)` and the facts give `0 <= e` and `e < len(p)`. For a slice range or vector access of width `k`: `0 <= e` and `e + k <= len(p)` |
| 4 | it is an overflow check on `a op b` and the facts bound the exact result inside the type's range |
| 5 | both operands are constants: literals, `const` items, or operations on those (not locals, and not constant generic parameters, which are symbols here). For a bounds check the operands are the index and the length. The operation is folded; a trap is E0806, reported by this phase at the operation. A branch on a constant condition is folded first: a block that only such a branch, not taken, leads to is dead, its checks are removed and nothing in it is reported |
| 6 | an identical check on the same operands dominates it with no assignment to them in between |
| 7 | it is a division check whose divisor is a constant (as in rule 5) other than 0 and, for a signed type, other than -1 |

The first reachable edge initializes a block's input. Each later edge
intersects the bounds and available checks with that input in place.
This works because the input already contains only facts common to all
earlier arrivals. A transfer can reintroduce a type bound, but a back edge
cannot restore a fact dropped from the block's input. After initialization
each change drops a fact from the finite set above.

The [analysis](../../crates/cfg/src/removal.rs) shares a local's bounds
between blocks until a transfer changes them. An index records every local
whose lower or upper bounds mention a length. A write or exclusive borrow
visits those locals and removes only the affected bounds. A local stays
in the index while any length dependency remains. Intersections can only
shrink this index. See the [join and loop cases](../../conformance/cost/join_and_back_edge.ingot).

During propagation every reachable block executes its full transfer.
Once the worklist converges, the compiler replays each reachable block
through its last check to decide removals and emit diagnostics in block
order. Blocks without checks need no replay.

Generic bodies use symbolic constant parameters for `ingot cost`.
Phase 11a also checks concrete constant arguments for traps that only
become apparent after substitution. Those diagnostics identify the
instantiating calls and leave the generic cost report unchanged.

`ingot cost` reports each check statement that survives, with the span of the
expression. Because phase 10 is the same in both pipelines, so is that part of the
report. The optimizer may delete more checks afterwards. Those are not reflected in
`ingot cost`: the report states what is guaranteed, not what happened to be optimized.

The `copy` row is the source-level copy or move of a value larger than 64 bytes:
* a store whose value is a source place and whose destination is rooted at a user local
  or a parameter, with any projection (a dereference, a field or an index);
* a by-value argument of a call, `spawn` or `dispatch`;
* a returned value.
The construction of a literal in place is not a copy, and neither is a compiler
temporary. A size that depends on a type parameter is skipped in the generic body.

## 6a. Instance discovery (phase 11a)

* **Strategy.** Every instance reachable from the roots is compiled as its own copy.
  There is no drop glue, since the language has no destructors: an instance is only its
  body.
* **Roots.** A build starts from `main` and the root package's `export fn`
  declarations. A test run starts from its `test` blocks and a benchmark
  run from matching `bench` blocks. A file argument restricts either
  harness to that module. Checking starts from every non-generic function,
  test, benchmark, `const` and `static` in the checked packages. Both cost
  modes use these roots for [spawn decisions](tools.md#spawn-cost-details).
  Optimized `cost` and `asm` use build roots for executables. For a
  library they discover instances from concrete functions. During native
  optimization `cost` retains all such bodies and `asm` retains the
  [requested instances](tools.md#ingot-asm-file---fn-name).
* **An instance** is a body and its arguments after substitution: a function or method
  with type and constant arguments; a closure or `par for` body with its owner's
  arguments; a method table for each `(type, interface)` pair that is converted to
  `&dyn`; a `spawn` thunk. Resolve calls through interface bounds to their methods.
  For a callable bound, inspect the concrete type after substitution. A closure
  contributes a direct call edge with the capture record passed as its body
  expects. Function pointers and dynamic callables contribute an indirect call
  for each dispatch kind at the source site and one possible park point.
* **Calls through the standard library.** Follow reachable library bodies when
  resolving a call back into the application. For example, `List.deinit` can
  reach the application allocator's `free`, and `std.mem.eq` can reach a
  user-defined `Eq.eq`. Each edge contributes to the instantiation chain.
  Run the ordinary per-instance checks on those implementations before
  code generation. Linking the library does not make every method a root.
* **Structural methods.** For generated `Eq`, `Ord` and `Hash` bodies,
  follow the component types after substitution. A component with a user
  implementation contributes a call edge to that method. Converting to
  `&dyn Hash` can be the only use of a generated method, so its method
  table must also bring in the component implementations. The
  [byte-key client](../../crates/driver/tests/data/hash_client/main.ingot)
  exercises both paths across a package boundary.
* **Formatting.** For `@format`, `@debug` and errors leaving `main` or a
  test, follow the concrete types of the fields visible to the caller
  and the possible payloads and elements. At a type with a custom
  `Format` implementation, follow the [runtime call](../std/rt.md#1-core)
  to that method and stop descending into its fields. This makes
  per-instance checks and scheduler selection include implicit calls.
  Keep each source location for cost reporting. A call through
  `&dyn Format` counts as an indirect call and a possible park point,
  including when a generic bound hides the dispatch. After substitution,
  report possible [temporary field storage](../std/rt.md#1-core) once per
  call site. The estimate is conservative for composites and custom
  printers. Each native printer is specific to the concrete type and the
  calling module. Emitting a printer can discover further runtime helpers.
* **Order and depth.** A worklist from the roots, in canonical order (section 2). The
  depth of a root is 0, and of any other instance one more than the smallest depth of
  an instance that uses it, so depth does not depend on the order of discovery. A depth
  above 64 is E0809. The finished set is sorted by mangled name. A diagnostic carries
  the `instantiation` label of the shortest chain, the first in canonical order among
  equals.
* **Per-instance codes.** E0806 and E0810 by running the constant interpreter (§4.6)
  with the instance's arguments; E1514 at a `dispatch`; E0521, E0515, E1502 and E1504
  for a length, an alignment or a lane index computed from a constant generic argument.
  Any argument that must be a constant expression may be an expression over constant
  generic parameters, except a format string and the number of `@shuffle` indices,
  which stay syntactic. An author who wants the error at the call site writes
  `@static_assert` at the top of the body.

### Implicit standard library

For native builds, phase 7 type-checks every body in the implicit `std`.
The [driver](../../crates/driver/src/pipeline.rs) keeps those typed bodies
separate from the checked packages. When phase 11a follows a call into
`std`, it requests the owner's graphs from a
[per-analysis table](../../crates/cfg/src/library.rs). The first request
removes the owner from the pending set, lowers it with any closures and
`par for` bodies, and runs the ordinary phase 10 analysis. The table
indexes the resulting graphs by owner and body before substitution. All
concrete instances share them, including instances discovered by a second
walk for optimized `cost`.

Native instance collection uses the same table. It adds entry points,
task support, test and benchmark harnesses, and dependencies discovered
while emitting generated code such as printers. Only the reached bodies
need graphs. A lowering failure at this stage stops the build. See
[compiler timings](tools.md#compiler-timings) for counts by source owner.

Skipping phase 10 on an unused body could hide a constant trap. The driver
therefore enables this optimization only for a verified set of library
sources. It compares [`VERIFIED_STD`](../../crates/driver/src/loader.rs)
against the framed SHA-256 digest of the loaded `ingot.toml` and all loaded
`.ingot` files, using package-relative paths and the exact bytes after
overlays. This comparison precedes any use of the optimization and covers
all target branches. A mismatch or ambiguous input forces eager lowering
and check removal for every successfully typed implicit library body.

`ingot check` keeps its existing on-demand library lookup. Checking
`std` itself runs the full checked-package pipeline, including ownership
and check removal, regardless of the digest. After editing the library, run

```sh
cargo test --locked --release -p ingot-driver --test std_package -- std_resolves_for_every_target
```

The test checks all target profiles before reporting a stale digest. Copy
the verified digest from the assertion's left side to `VERIFIED_STD` and
rerun the test. No compiled graph is saved across builds.

## 7. Code generation requirements

These hold for any back end. With LLVM they translate as noted.

* **Integer arithmetic.** `+ - *` are a check statement followed by a wrapping
  operation. A back end must not mark the operation as "cannot overflow" unless the
  check is present or phase 10 removed it. (LLVM: the `*.with.overflow` intrinsics, or
  plain `add` with `nsw`/`nuw` only where proven.) `+% -% *%` never carry such a mark.
* **Shifts.** The operators check the original count. For `@shl` and
  `@shr`, mask each count by the destination lane width minus one.
  A scalar count applies to all lanes. Preserve its low bits when the
  source and destination have different widths.
* **Integer division and remainder.** The operators check for zero and
  signed `MIN / -1`. For `@div_or` and `@rem_or`, substitute a safe
  divisor before executing the instruction and then select the fallback
  for those lanes. This also applies to [inactive kernel lanes](kernels.md).
* **Byte slices.** Built-in `Eq` and `Ord` on `[]u8` and `[]mut u8`
  compare unsigned bytes in order. The native back end takes the following
  shortcuts only for this element type. Other element types can have
  different orders or observable comparison methods.
  * Equality rejects unequal lengths immediately. Two empty slices are
    equal. For equal positive lengths, compare exactly that many bytes.
  * Ordering takes the minimum length. If it is at least four, load the
    first four bytes of each slice with alignment one. Reverse the bytes
    on the little-endian target so unsigned `i32` comparison gives the
    first byte the most weight. Different words decide the order.
    Otherwise compare the full common range, breaking ties by length.
  * The range comparison skips empty ranges and uses only the sign of
    `memcmp`'s signed `i32` result. The pointers can alias. A program that
    imports or exports `memcmp` or `bcmp` retains element-wise lowering
    because LLVM can use either C symbol for equality. See the
    [Rocq model](../../proofs/core/slice-operations.md) and
    [page boundary tests](../../conformance/types/byte_slice_compare.ingot).
* **Floating point.** No reassociation, no contraction of multiply-add, no assumption
  that values are finite or not NaN, no approximate reciprocals. (LLVM: emit no
  fast-math flags; emit `llvm.fma` only for `@fma`.) Float-to-integer conversion goes
  through the semantics of `@narrow` or `@sat`, never through an operation that is
  undefined out of range.
* **Traps** call one cold, non-returning runtime function with a pointer to a static
  **trap site** and up to three run-time operands. The site holds the trap's code, the
  position and the fixed text of the message (the operator, the type name, the source
  text of an assertion). The operands are the values the catalog's text prints (`{i}`,
  `{len}`, `{lo}`, `{hi}`, `{n}`). Check failures branch to an out-of-line block, so
  the hot path is a compare and a not-taken branch.
* **No undefined behavior in the back end's terms.** The generated code for a safe
  function has no behavior that the back end's intermediate form leaves undefined. (LLVM:
  no `nsw`/`nuw` unless the check is present or phase 10 removed it, no `inbounds` on
  `@offset`, no fast-math flags.) Check removal, `inline fn` and kernel vectorization
  must not depend on the back end's optimizer, since both pipelines promise them.
* **Scalar temporaries.** The [code generator](../../crates/codegen/src/temps.rs)
  can keep an unnamed integer, float, boolean, reference or raw pointer in
  SSA form when one assignment defines the whole temporary and every
  use reads its value later in the same CFG block. Evaluate the right-hand
  side at the assignment, even if the value is read after a mutation or
  a guard. Keep slots for source bindings, address uses, projected bases,
  call arguments and results, and values crossing block boundaries.
  Generated helpers with implicit accesses keep their usual storage.
* **Cold paths need no profile.** Trap blocks are marked cold. The error arm of a `try`,
  and a `catch` or `orelse` handler that leaves the function, are laid out as unlikely
  by default. A handler that only supplies a value gets no hint.
* **Borrows.** An exclusive borrow parameter may be marked non-aliasing for the
  optimizer. A shared borrow of a type without interior mutability may be marked
  read-only. A shared borrow of a type with interior mutability must not be.
* **Atomics.** Each atomic builtin (§15) is one atomic instruction with the given
  ordering, never split, widened or removed. An order that is not a constant after
  `inline` expansion becomes a branch over its values, each arm one instruction, in
  both pipelines. (LLVM: `load atomic`, `store atomic`, `atomicrmw`, `cmpxchg`,
  `fence`.)
* **Uninitialized values do not exist** in the generated code for safe functions:
  padding bytes are unspecified but every field is written before any read.
* **Byte buffers.** A direct `@zero` initialization or assignment to
  `[N]u8` with `N > 16` lowers to a single `llvm.memset` of exactly `N`
  bytes. This avoids expanding a large buffer into individual stores. The
  [native test](../../crates/driver/tests/ir/byte_zero.ingot) covers both
  a local array and a reset through a mutable borrow.
* **Layout** follows §25 exactly. The compiler's own calling convention is free, except
  that `extern` and `export` use the platform C ABI of §24.2.
* **ABI scratch space.** Clear the full temporary byte array used to pack
  small arguments and results, including any bytes beyond the payload that
  a register read will cover. For 8 or 16 bytes, emit one `i64` or `i128`
  zero store with `align 1`. This writes the same bytes on either byte order
  and requires only byte alignment. The [regression program](../../crates/driver/tests/ir/temporaries.ingot)
  covers arguments, optional and fallible returns, and evaluation order.
* **Large results.** Internal Ingot calls return plain aggregates of 256 bytes
  or more into an aligned slot supplied by the caller. The callee writes
  the result before the caller assigns it to the final destination. This
  preserves the input in `x = f(&x)` and avoids expanding buffers such
  as the one in `LineReader` into thousands of scalar operations.
  Optionals and fallible calls keep their own tag and payload conventions.
* **Stack frames** larger than one page are probed, so that the guard page is always
  hit before memory beyond it (T11). On Windows this is `__chkstk` or its equivalent.
* **Inlining.** `inline fn` is expanded at every direct call. `noinline` never is.
  Everything else is the optimizer's choice.
* **Symbols.** Ingot functions are mangled as `_I` followed by the length-prefixed
  package, module path and item name, then the generic arguments in a canonical
  spelling. An interface implementation includes the qualified interface and
  its arguments in the item name (`Target as Interface[args].method`). This
  distinguishes the method from `Target.method` and from methods of other
  interfaces. `export fn` uses its name unchanged. Mangling is deterministic
  and can change between compiler versions.

### Native build sessions

[`build --incremental`](tools.md#incremental-builds) keeps one revision
in a [build session](../../crates/driver/src/build.rs). Each request
reloads the package graph, manifests, source bytes and implicit standard
library. An exact match with the last successful request can reuse its
whole-program IR and link inputs. The session invalidates this association
before replacing any objects, so a failed link cannot pair new code with
an earlier source snapshot.

After an edit, the compiler can reuse unchanged parses and the
[empty ownership report for unchanged dependencies](#incremental-editor-checks).
Native builds recheck types and lower bodies in the usual order. They
skip dependency ownership checks only when the current type and constant
expression tables already contain the previous post-ownership tables as
prefixes. This preserves the order of interned types used by code generation.
Task checks still run across the graph. The editor and build sessions share
no state.

Ordinary builds give Clang a single module to optimize. For new IR,
the [incremental backend](../../crates/codegen/src/llvm/incremental.rs) runs
Clang 22 on the IR with `-O0 -emit-llvm`. This expands mandatory inline
calls across module boundaries before splitting. For IR input this step
preserves `noinline` and leaves functions eligible for optimization.
LLVM 22's `llvm-extract` separates up to three units. Two select functions
by length-prefixed standard library module names, grouping `std.sys.*`
and other standard modules separately. Only modules with a non-inline
definition supply selectors. The complement keeps application and
dependency code together, plus global definitions and C exports.
LLVM promotes internal symbols shared across objects to hidden linkage.
A shared function or global still has one definition and one address.

Compile changed units with the selected target and `-O0` or `-O2`.
Independent jobs can run concurrently. Their object names and link
order are fixed. Optional cross-unit optimization is lost, so runtime,
size and debugger stepping can differ from an ordinary build. The
[reproducibility test](../../crates/driver/tests/reproducible.rs)
compares the executable, IR and debug information after edits with
those of a new session on the same inputs.

The LLVM cache retains at most one set of IR, bitcode and objects,
dropping it when the total payload exceeds 64 MiB. Object reuse
requires the same target, pipeline and tool identities (resolved path
and file metadata). Restart after changing the toolchain, including
shared libraries. Unit compilation disables implicit Clang config files.
Exact whole IR and matching selectors let the compiler skip splitting.
Otherwise the bitcode at the same unit index must match byte for byte,
including declarations, attributes, global references and debug data.
A shifted source line or a renamed internal symbol can invalidate an
object even when the source of its function has not changed.

Every build stages its objects privately. The compiler never reads
previously published products to recover an object. On macOS, the
session can also reuse one stack-switch object. The driver checks the
current bytes of `std/sys/switch.s` against a reviewed digest. That
source has no includes or preprocessing dependencies, so Clang can
assemble the verified copy directly. Reuse requires the same source,
path, target and Clang identity. Other assembly takes the ordinary path.
Every successful request links against current libraries and produces
matching debug output, even when all objects are reused.

### M4 source debugging

Both native pipelines emit DWARF 4 by default. The adjacent `.dSYM` carries
function names, source lines and columns, types and variable locations.
Function names use the qualified Ingot spelling for debugger breakpoints.
The first statement follows parameter unpacking so a function breakpoint
can inspect the incoming values.

* The back end describes concrete types using §25 sizes and field offsets.
  References and pointers retain the Ingot spelling and their pointee type.
  Slices expose `ptr` and `len`. Arrays, vectors and masks expose their stored
  elements. Tagged payloads use a discriminant and overlapping union members.
  Only the member selected by the tag is meaningful. Nullable optionals use
  the underlying pointer or slice layout.
* LLVM debug declarations refer to existing argument and local storage,
  including reconstructed arguments passed in multiple registers. A local's
  lexical range begins after initialization and ends at its CFG storage exit.
  Control-flow joins retain the common enclosing scopes of their incoming
  edges. These ranges describe lexical storage, not ownership or permission
  to dereference a moved value.
* Debug metadata adds no value copies, stack slots or optimizer lifetime
  markers. LLVM tracks fragments and register locations during optimization.
  An optimized-out value may have a name and type without a location, or
  disappear entirely. Compiler temporaries and zero-sized bindings have
  no variable entries. Closure capture storage is opaque, as are pointees
  where a generic recursive type would need unbounded expansion.

The [native debug fixture](../../crates/driver/tests/ir/debug_values.ingot)
covers a split slice argument, a padded generic record, a signed enum and a
branch-local binding. The [driver test](../../crates/driver/tests/reproducible.rs)
checks the linked dSYM in both pipelines.

### M4 C ABI

[Section 29](../04-hardware.md#29-foreign-functions) defines which types
can cross the boundary. The checker follows concrete fields and callback
signatures, including nullable callbacks, and stops at raw pointers. An
explicit alignment equal to the natural alignment is fine. Raising the
alignment of any field or record is E1601.

The [M4 classifier](../../crates/codegen/src/c_abi.rs) implements
[AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst)
with [Apple's arm64 rules](https://developer.apple.com/documentation/xcode/writing-arm64-code-for-apple-platforms).
The same signature drives declarations, exports, direct calls and calls
through `extern fn` pointers. Apply the first matching row to each record.

| Record | LLVM argument | LLVM result |
|---|---|---|
| Zero bytes | Omitted | `void` |
| One to four fields of the same floating type after flattening nested records and ignoring empty fields | One array of `float` or `double` | Same array |
| Up to 8 bytes | `i64` | Integer of the exact bit width |
| 9 to 16 bytes | One `[2 x i64]` | `[2 x i64]` |
| Larger | Pointer to a private caller copy | `void` with a leading typed `sret` pointer in `x8` |

Grouping a record as one LLVM argument lets the target spill the whole
record when too few registers remain. Temporary storage accommodates the
full register width, but copies to and from Ingot places touch exactly the
record's bytes. The indirect result slot is separate even for `x = f(x)`.
Narrow integer and boolean arguments and results carry `signext` or
`zeroext`. The fixed prefix of a variadic call uses the same rules. Only
the promoted scalar types from §29 can follow it.

Run `cargo test --release --locked -p ingot-driver --test codegen_ir -- c_abi`
to link [C](../../crates/driver/tests/ir/c_abi.c) and
[Ingot](../../crates/driver/tests/ir/c_abi.ingot) compiled separately
at both optimization levels.

### System V AMD64 C ABI

The Linux profiles share the [System V AMD64 calling convention](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/x86-64-ABI/low-level-sys-info.tex).
The [classifier](../../crates/codegen/src/c_abi/sysv.rs) handles the
naturally aligned scalars and records allowed by [§29](../04-hardware.md#29-foreign-functions).
It walks nested fields at their layout offsets, ignoring empty fields.
Each occupied eight-byte part of a small record needs an integer register
if it contains any integer, boolean or pointer. Otherwise one SSE register
holds a double, a float or a pair of floats.

| Record | Argument | Result |
|---|---|---|
| Empty | Omitted | `void` |
| Up to 16 bytes | One LLVM argument per occupied part if the whole record fits | One carrier or a pair returned together |
| Larger | Stack copy via typed `byval` | Leading typed `sret` pointer in `rdi` |

Count six integer and eight SSE argument registers. Reserve the hidden
result pointer first. If a record needs more registers than remain in
either class, pass the entire record on the stack. Subsequent arguments
can still use the remaining registers. The same signature drives exports,
imports, callbacks and the fixed prefix of variadic calls.

**ELF objects.** `build --emit=obj` stops at phase 13. LLVM emits PIC
with `-march=x86-64` or `-march=znver4`, a 4096-byte stack probe interval,
DWARF lines and unwind tables. Checks still call the
[trap entry](../std/rt.md#1-core) with the source site and three operands.
Objects that need it define a weak `ingot.rt.trap` that terminates with
`llvm.trap`. A strong definition can provide diagnostics and an exit
status. The [local Linux tests](../../COMPILER.md#local-linux-tests)
override it to verify a bounds failure and link independent
[C](../../crates/driver/tests/ir/sysv.c) and
[Ingot](../../crates/driver/tests/ir/sysv.ingot) callers in both modes.

**Linux executables.** The [linker](../../crates/codegen/src/llvm/linux.rs)
asks Clang to link a PIE with glibc startup, pthreads and libm. The
generated C `main` passes process arguments to the [runtime](../std/rt.md#1-core).
The executable uses the normal source-located traps, inline stack probes,
and [System V stack switch](../../std/sys/switch_linux.s). The runtime
targets glibc on x86-64 with 4096-byte pages. Windows remains check-only.

### Worker eligibility for `par for`

For a range, slice or standard chunk iterator, the native back end inspects the checked
item body and its direct callees. The LLVM comment `par_for: pool-eligible`
identifies a loop that can use synchronous workers. `par_for: inline`
identifies a loop that stays on the caller. Both paths use the usual
[parallel iteration rules](../03-concurrency.md#19-par-for), including
`Send` items, shared `Sync` captures and disjoint mutable elements.

The pool helpers have native stacks and no current task. A helper may
compute with numbers, read shared data, update its own item and call a
checked numeric function. Bounds and arithmetic checks still apply.
The compiler keeps a loop on the caller if it cannot rule out parking,
foreign code, access to task state or another submission to the same
pool. Indirect calls and recursion also stay inline.
The initial subset admits direct, nongeneric user functions with
numeric data, small aggregates, slices and borrows. Unknown operations
or types, unsafe blocks and calls into `std` stay on the caller.

The [classifier](../../crates/cfg/src/worker.rs) limits
aggregate expansion to 32 components and estimates stack cost across
the call tree. Its 128 KiB budget includes 16 KiB for the wrapper and
runtime. It charges for frames, local components and CFG operations,
counting a callee at each call site. This is a conservative selection
heuristic. LLVM chooses the actual frame sizes and spills.

For a direct `Split` loop, [`ingot cost`](tools.md#split-loop-cost-details)
and code generation use the same classifier. It recognizes the declarations
of `std.par.Chunks[T]` and `std.par.ChunksMut[T]` under nested
`std.par.Zip` and `std.par.Enumerate`. It checks the private fields,
concrete item type and callback signature. The entire item must fit
the 32-component limit. Each pair costs one tuple component in addition
to its children. Each enumeration adds a tuple and an `i64`. The check
charges these components before descending into the children.

The [indexed job](../std/rt.md#indexed-worker-batches) stores the
captures followed by each enumeration base and each remaining slice
and width in preorder. The worker constructs a single item at a time
using the concrete tuple layouts. The loop index stays local to the
batch even when an enumeration has advanced. Omitting either binding
leaves the index space unchanged. Generic loops, oversized items and
user-defined `Split` implementations use `par_for_split` on the caller.

The [test cases](../../crates/driver/tests/ir/par_for.ingot) include a
large local array in a callee and a call that reaches `task.yield`
through two helpers. Both must stay inline.

### Worker eligibility for `for_each`

The compiler classifies each direct call to `std.par.for_each` after
type and borrow checking. Two calls can share the same generic instance
even when one callback uses the scheduler. The [classifier](../../crates/cfg/src/worker.rs)
checks the resolved library function, the standard chunk representation
and the callback at the call site. Import aliases preserve this identity.

An eligible callback takes the entire item as one argument and returns
`void`. Its body
and callees must pass the [`par for` worker checks](#worker-eligibility-for-par-for)
under the concrete type arguments of that instance. The compiler resolves
each generic caller separately. A direct named function can be recovered
through whole compiler temporaries in the call's basic block. A function
pointer read from a parameter or user local stays indirect.

A concrete closure type identifies its body even when passed through
a generic parameter. The worker borrows the evaluated closure record
until the batch joins. Captures must be bounded, read-only data and
satisfy `Sync`. For example, the [image quantizer](../../packages/ipalette/main.ingot)
shares a slice of colors across all workers. Mutable views, unsupported
layouts and calls into the scheduler keep the callback on the caller.

At a `for_each: pool-eligible` site, the generated worker calls the
selected function directly for each remaining item. A `for_each: inline`
site calls the ordinary library function, whose generic loop stays on the
current task. The [native tests](../../crates/driver/tests/test_cmd/chunk_workers.rs)
check overlap, inline execution and trap reporting.

### Worker eligibility for `try_each`

Direct [`std.par.try_each`](../03-concurrency.md#195-fallible-traversal)
calls use the same iterator plans, concrete callback resolution and
shared capture checks as `for_each`. The callback must return `void ! E`
with the exact instantiated error type. The worker checker accepts
bounded, owned, sendable and discardable errors, including user structs
and small enums. It counts all variant payloads against the aggregate
budget. Unsupported layouts, indirect calls and scheduler effects use
the sequential implementation. The [route tests](../../crates/driver/tests/ir/try_each.ingot)
exercise both paths, including generic callers.

The generated wrapper reuses a private callback result slot for every
ordinal in a range. The caller lends a separate result slot until the
[batch joins](../std/rt.md#fallible-traversal). Both use the ordinary
result layout. The callback returns through its usual native ABI and
finishes deferred cleanup before the wrapper attempts to claim the error.

### Worker eligibility for `sort`

The [sort classifier](../../crates/cfg/src/worker/sort.rs) checks each
direct `std.par.sort` or `sort_by` call in its concrete caller. It applies
the [callback checks](#worker-eligibility-for-for_each) to a named function
or shared closure taking two `&T` arguments and returning `Ordering`.
For `sort` and for `cmp` calls inside a comparator it follows the resolved
`Ord` implementation. Structural comparisons, such as lexicographic
tuple order, require the same checks for every user method they invoke.
The only trusted library comparator is the byte order of `Str[Heap]`,
which reads the two strings without calling their allocators.

Elements must be sendable and fit the bounded data subset, with 1–256
bytes and alignment at most eight. The 128 KiB stack estimate reserves
16 KiB for runtime and wrappers and 80 KiB for the library sort. Recursing
only on the smaller side limits the chain to fewer than 63 frames even at
the maximum slice length. The remaining 32 KiB covers the comparator and
its checked callees. Recursive user code, indirect calls, task access,
unknown effects and over-budget comparators keep the sort inline.

At an eligible site the compiler checks the concrete signature of its
private `pool_sort` or `pool_sort_by` entry against the ordinary call
before using that entry with the original arguments. Other calls to the
same function instance can still take the sequential path. The
[native tests](../../crates/driver/tests/test_cmd/sort_workers.rs)
compare the [cost rows](tools.md#split-loop-cost-details) with the LLVM
comments and actual calls, exercise [concurrent ranges](../std/rt.md#sorting-batches)
and check trap arbitration.

### Worker eligibility for `map_reduce`

The compiler classifies each direct call to `std.par.map_reduce`
separately after type and borrow checking. A generic instantiation
can be shared by calls with very different effects. For example, a
mapper that calls `task.yield` can have the same function type as
one that reads a byte.

The initial subset takes the standard `Chunks[T]` over shared data
and a numeric or aggregate `Copy` accumulator of 1–32 bytes with
alignment at most eight. The compiler follows only whole compiler
temporaries in the call's basic block to identify both free functions.
It checks their bodies and direct callees under the same restrictions
as `par for`. The decision belongs to a block in a particular caller.
The [IR tests](../../crates/driver/tests/ir/map_reduce.ingot) check
the `map_reduce: pool-eligible` and `map_reduce: inline` comments
for calls with the same types, closures, recursion, large results
and a user-defined `Split`.

### Worker eligibility for `spawn`

After the ordinary scope, `Send`, `Sync` and borrow checks, the
[shared classifier](../../crates/cfg/src/worker.rs) considers
direct calls from safe bodies. The target must be a safe user-defined
free function with up to 16 parameters and no error result.
It can take and return numbers, booleans and nested aggregates of these
values (tuples, fixed arrays and user structs). Parameters
can also be shared or mutable slices of these types. The result can
also be `void`. Borrowed results, borrows inside aggregates and explicit
type or field alignments keep the spawn cooperative.

For each [caller instance](#6a-instance-discovery-phase-11a), resolve
the target and its direct helpers with the same type and constant
arguments used for native calls. Check the concrete signature, struct
fields, locals and operations at each step. The same source location can
use different routes for different instances. Unresolved calls and
recursion stay cooperative, including recursion that changes the type
arguments. Track worker trap handling separately for each instance.

Each parameter and result may have up to 32 components, counting each
container and its contents recursively. For example, in the
[aggregate tests](../../crates/driver/tests/ir/spawn_aggregates.ingot)
`[31]i64` fits and `[32]i64` exceeds the limit. A slice counts its
descriptor and one element for this check. Only the descriptor is copied.

Each concrete helper must pass the nonparking and data checks used for
[numeric loops](#worker-eligibility-for-par-for). The 256 KiB stack
budget reserves 16 KiB for the runtime, thunk and scalar or slice
transfers. For aggregate arguments and results the estimate also
charges for copies between the task record and thunk locals, then
for passing the values at each call site, including the thunk's call.
The task record itself lives off the worker stack. The budget is
half the default Darwin helper stack. Smaller task reservations
keep execution cooperative.

The only additional call allowed for `spawn` is `std.task.canceled()`,
including as the direct spawn target. This reads a [worker cancellation
flag](../std/sched.md#spawn-workers). Helpers cannot park, yield, walk
the scheduler's task records, call foreign functions from user code or
submit nested jobs. Checked arithmetic and indexing use the worker trap
path. The exception does not extend to `par for` or `map_reduce`.

The LLVM comments `spawn: pool-eligible` and `spawn: cooperative`
identify the two lowering choices. The first uses `task_spawn_pool`
with the same thunk and result layout as `task_spawn`. The runtime
[selects the route](../std/sched.md#spawn-workers) before posting.
A helper receives a complete argument record. It never evaluates
arguments or calls the parent.

[`ingot cost`](tools.md#spawn-cost-details) reports the static decision,
including a reason for keeping a spawn cooperative. The analysis
distinguishes a direct or transitive call to `std.task.canceled` from
operations that can yield or park. A user function with that name has
no special meaning. A poll cannot override another reason for rejection.

## 8. The runtime boundary

The runtime is ordinary Ingot code in `std`, built with the program. The compiler
depends on a small set of entry points in `std.sys.rt`. Their exact signatures belong
to the runtime's design document (`docs/std/rt.md`). The compiler needs:

| Need | Used by |
|---|---|
| process entry: the compiler generates `entry: fn(&Env) -> i32` for the root package (a wrapper around `rt.test_start` or `rt.bench_start` for the [two harnesses](tools.md#ingot-bench-path---filter-text---iterations-n)) and emits the target's process entry symbol, which calls `rt.start`, or `rt.start_tasks` when any scheduler entry is reachable, with it. `start` builds `Env`, calls `entry` and exits with its status | every executable |
| `trap(site: &TrapSite, a: i64, b: i64, c: i64) -> never`, with the code, position and fixed text in the static `TrapSite` (§7) | every check |
| [Formatting helpers](../std/rt.md#1-core), including `format_integer_field`, `format_float_field`, `format_slice_field` and `format_field` for width and precision | `@format`, `@debug` |
| `hash_word` and `hash_bytes` for [key encoding](../std/hash.md#built-in-encodings) | generated `Hash.hash` methods |
| scope enter, spawn (function pointer plus an argument record), handle join, scope wait, scope cancel | `scope`, `spawn` |
| split-and-run over a range with a body function and a captures record | `par for`, `exec.par` |
| park and wake | `std.sync`, `std.io` |
| select over the arms' operations: for each arm the operation, a generated poll function for its type and the place for its result, plus whether there is an `else` arm; gives the chosen arm's index | `select` |
| stack probe target and guard-page handler | function entry |

A program that uses none of the concurrency entry points must not link the scheduler.

The entries that **may park** the current task, for the `park_point` cost item (05 §31):
[file and stream transfers](../std/sched.md#file-and-stream-io)
(`Reader.read`, `LineReader.next`, `File.read`, `ReadAtFile.read_at`, `io.copy`,
`Writer.write_all`, `BufferedWriter.flush` and `finish`), `Formatter.write`, `@format`,
[TCP connect, accept, read and write](../std/net.md#task-aware-operations),
scope wait, handle join, `Chan.send`, select (including a direct call
of a `waitable fn` such as `Chan.recv`), park, and
split-and-run (`par for` and a `dispatch` on `exec.par`, whose task waits for chunks
another worker took). A contended `Mutex.lock` can park. The channel
and mutex `try_` operations, scope enter, spawn, cancel, trap and wake
never park.

For `spawn` of a generic call or one that takes a closure, the compiler makes one thunk
per instance. The argument record lives in scope memory and is laid out by the compiler
with the struct rules of §25.

**Language items.** Besides the builtin names of §8, the compiler knows these `std` items
by path and assumes what the table says about them. A program reaches them only by
importing them.

| Item | What the compiler assumes |
|---|---|
| `std.Env` | the parameter type of `main` (§33.1) |
| `std.testing.TestEnv` | what `@test_env()` gives a `test` or `bench` block, by `&` (§32): `env: &Env`, the manual clock and the temporary directory |
| `std.task.Scope` | the type behind `scope s`: `s` is a `&Scope`, and a scope parameter carries `Self(s)` origins (checker §2) |
| `std.task.Task` | the result `Task[R]` of an expression-form `spawn`; linear, a view of its scope; `join` consumes it |
| `std.task.Wait`, `std.task.WaitCx` | the operation a `waitable fn` prepares, and what its `poll` is given (§21). `select` and a direct call of a `waitable fn` poll through `Wait` |
| `std.par.Split` | what a `par for` may iterate besides ranges and slices (§19); its item is `Self.Item` |
| `std.exec.seq`, `.simd`, `.par` | the CPU executors of §27.2, which support `i64 u64 f64` |
| `std.gpu.Queue`, `std.gpu.Buffer` | the GPU executor and its storage (§28) |
| `std.hash.Hasher`, `std.fmt.Formatter` | the parameter types of `Hash.hash` and `Format.format` (§4.4) |
| `std.sync.Cell` | the cell of §13.6: a type that contains one by value has interior mutability |
| `std.sync.LoadOrder`, `std.sync.StoreOrder`, `std.sync.AtomicOrder` | the types of the `order` arguments of the atomic builtins (§15) |
| `std.sync.Atomic` | maps its operations to single instructions; contains a `Cell` |
| `std.sync.Mutex.lock`, `try_lock`, `std.sync.RwLock.read`, `write`, `try_read`, `try_write` | the `lock` cost item (§31) |
| `std.mem.AllocErr`, `std.mem.AllocFail` | the `alloc` cost item: a call whose error type is `AllocErr` or `AllocFail[T]` (§31) |
| `std.mem.Allocator` | the `allocator` of an `alloc` cost item: the static type of the callee's one generic argument bound by `Allocator` |
| `std.io.format_inline` | the capacity for a right-aligned prefix before an `alloc` cost is possible |

## 9. Tools

All tools are front ends to the same pipeline and must agree with it by construction.
The compiler is a library with a query interface ("the diagnostics of this package",
"the type at this position", "the loans live at this line"), and the command line and
`ingot serve` are both thin callers of it. [tools.md](tools.md) defines what they print.

* `ingot fix` uses the fix edits of phase 1 to 9 diagnostics and nothing else.
* `ingot fmt` works on tokens and comments from phase 2 and the AST from phase 3. It
  must be idempotent, and must refuse a file with E01xx or E02xx errors.
* `ingot api` prints from phase 6 results: signatures exactly as written, doc comments,
  type properties, sizes and alignments.
* `ingot cost` combines phase 10 costs and phase 11a call-graph information.
  Unless `--fast` is set, it also measures [optimized costs](tools.md#optimized-costs)
  during native compilation. `ingot layout` prints from phase 6.
* `ingot explain CODE` prints the catalog entry, a minimal failing example and its
  corrected form. The examples are conformance tests, read from the same files.
* `ingot audit` prints from the typed tree: `unsafe` blocks with reasons, `extern`
  declarations, `@forget`, `@debug`, `unsafe impl`, and statics with interior
  mutability.

## 10. Execution profiles

[`ingot build --profile`](tools.md#execution-profiles) instruments a native
executable. Site IDs index the metadata and counters of one build. Emit
sites in deterministic order with package-relative source locations and
concrete symbols. Count source body entries before LLVM inlining. Keep
the runtime writer and generated entry wrapper outside the measured code.

A normal return from the application, after scoped work has joined, runs
the writer once. It publishes the build metadata and one little-endian
`u64` per site in ID order. Counts wrap modulo 2⁶⁴. The report needs
neither debug information nor access to the original build. Use a separate
plain build for timing because instrumentation can affect optimization.

The v1 file starts with `IGPROF`, a `u16` version, a target string,
a pipeline byte (0 optimized, 1 fast) and a `u32` site count. The site
table precedes the counters. Each entry has a one-byte event tag,
then the function name, symbol, file and two source positions.
Each position stores line, byte column and offset as three
`u32` values. Strings are UTF-8 with a `u32` byte length. All integers
are little-endian. Both producer and reader limit the file to 64 MiB.

| Tag | Event |
|---|---|
| 1 | Function entry |
| 2, 3 | Loop entry, body iteration |
| 4–8 | Bounds, overflow, division, shift and scatter checks, respectively |
| 9 | Potential allocation |
| 10, 11 | System heap request and requested bytes through `Heap.alloc` |
| 12–14 | Cooperative spawn, CPU service admission, spawn fallback |
| 15–17 | Shared kernel batch, caller-only batch, busy-pool fallback |
| 18–20 | Kernel submission, direct sort, direct reduction |

Reuse the checked control-flow graph's decisions for surviving checks
and the static cost classification for potential allocations. Count
actual requests at the system allocation calls in `Heap.alloc`, after
validation and the zero-size case. Each tag has its own site and counter.

Kernel entry, loop points and surviving checks use one site per point
in the checked kernel body. Scalar code adds one. Masked code adds the
population count of the block's active mask, including in nested helper
calls, divergent loops and tail batches. Reuse those IDs across dispatch
sites, executor choices and vector widths. Distinct checks in the same
expression retain distinct IDs even if they share a span.

### Concurrent counters

Each native thread reserves a counter row on its first active event.
Rows start on 128-byte boundaries. The table reserves at most 64 MiB
for up to 256 private rows plus one shared row. A bounded compare-and-exchange
hands out rows 1 through K once per process. Thread-local index zero means
unassigned. After the last reservation, new threads cache K+1 and use
shared row zero. Each hit performs a relaxed atomic add, including on
the shared row. A thread that exits leaves its counts in place.

The profiled entry enables counters after environment construction and
disables them when the application returns. The normal startup path
joins scheduler and service threads and shuts down the kernel pool
before the final snapshot. Foreign code must join threads that call
back into Ingot before returning control for process shutdown.

The writer sums each site's counters from row zero through the last
reservation modulo 2⁶⁴, skipping unused rows and padding. The
[Rocq model](../../proofs/core/profile-counts.md) checks row assignment,
layout and aggregation for completed events. It assumes that all counted
updates are visible at the snapshot. Probe placement, thread lifetimes
and synchronization are implementation obligations.

### Checking execution profiles

Run the [application checks](../../scripts/profile_examples.py) from the
repository root. They compare program output, diagnostics and status,
match selected loop and check spans against `ingot cost`, and verify
counts against the inputs or outputs. At a limit of 256, for example,
each `mandel` pixel contributes `256 - gray` kernel iterations.

```sh
cargo build --locked --release --bin ingot
python3 scripts/profile_examples.py --rounds 6
```

The following medians are from an Apple M4 Pro with macOS 27.3.1 and
LLVM 22.1.8. Each workload has one warm-up and six alternating runs per
build. Times include startup, I/O and profile publication. Compilation,
decoding and validation are outside the timed interval.

| Workload | Plain ms | Profiled ms | Observed work |
|---|---:|---:|---|
| `isort`, 1 worker | 4.36 | 9.87 | 255,754 comparisons, one direct sort |
| `isort`, 4 workers | 3.39 | 6.70 | 255,754 comparisons, six shared batches |
| `jsonlcheck`, 4 files | 2.96 | 3.44 | 512 parses, four scheduler spawns |
| `linefreq`, 257 keys | 2.81 | 3.55 | 4,096 increments, 4,096 hashes and lookups, eight index rebuilds, one downstream write |
| `ipalette`, 4 workers | 3.64 | 5.62 | 128 chunks, 32,768 pixels |
| `ipalette`, invalid first pixel, 1 worker | 2.73 | 4.22 | One chunk admitted |
| `ipalette`, invalid first pixel, 4 workers | 2.92 | 4.19 | One or two chunks admitted |
| `mandel`, SIMD | 3.56 | 4.28 | 19,879 pixels, 953,472 iterations |
| `mandel`, parallel | 2.63 | 2.82 | 19,879 pixels, 953,472 iterations |

Use counts to choose what to investigate. Confirm any speedup on a
plain build. Instrumentation and file writes affect short runs, and
the number of chunks admitted before cancellation depends on scheduling.

**Future optimizer input.** If profiles guide optimization, name the input
explicitly in `ingot.toml` and hash it for reproducibility (§2). Ignore
stale data per function and report that decision in the build summary.
Limit the effects to inlining, block layout and branch weights. Preserve
program semantics, the check removals of §6 and the shared `ingot cost`
rows. Defer post-link layout work until measurements justify it.

## 11. Known gaps in this document

* [Sequential and masked SIMD dispatch](kernels.md) use the checked kernel
  CFG. The structured representation for Metal Shading Language and SPIR-V
  remains open. See the [cross-executor requirements](../../COMPILER.md#simd-and-kernels).
* The compiler recognizes the `Mutex` operations in §8 and reports their lock costs.
  The `RwLock` operations remain open.
