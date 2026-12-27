# The ownership checker

Sections 10 to 13 and 18 to 20 of the specification say which programs are accepted.
This file gives one way to decide it: four dataflow analyses over the CFG of
[pipeline.md](pipeline.md) section 5, run on one function at a time, using only the
signatures of the functions it calls.

An implementation may use a different algorithm. It must accept and reject the same
programs, and the conformance suite is the test of that. Where this file and the
specification disagree, the specification is right and this file has a bug.

The redesign includes Rocq proofs for [last uses on one owned word](../../proofs/core/borrowing.md),
[control-flow joins across multiple words](../../proofs/core/joins.md),
[loop invariants for nested loans](../../proofs/core/loops.md),
[backward liveness across iterations](../../proofs/core/automatic.md),
[linear ownership at success and failure exits](../../proofs/core/linear.md),
[obligations for newly allocated words](../../proofs/core/creation.md),
[composition of ownership contracts](../../proofs/core/calls.md),
[borrowing across calls](../../proofs/core/borrowed-calls.md),
[aggregate moves and partial destruction](../../proofs/core/aggregates.md),
[retained loans through list growth](../../proofs/core/list.md),
[ownership through list removal and destruction](../../proofs/core/list-removal.md),
[access through list references and slices](../../proofs/core/list-borrowing.md),
[collection reborrowing across control flow](../../proofs/core/list-reborrowing.md),
[inferred invariants for nested views](../../proofs/core/list-inference.md)
and [runtime bounds across list mutation](../../proofs/core/list-dynamic.md).
The full algorithms below and their Rust implementation remain unproved.

## 1. What the checker guarantees

The checker exists to keep these invariants. They are the definition of "sound" for it.

| | Invariant |
|---|---|
| I1 | At every point, the borrows a view value actually holds are a subset of its origin set |
| I2 | While an exclusive loan is live, the memory it covers is reachable only through values that hold it |
| I3 | A place with a live loan is not moved, not assigned as a whole, and its storage does not end |
| I4 | On every path, every linear value is moved exactly once before its storage ends |
| I5 | A value handed to another task is `Send`, a borrow shared between tasks points at a `Sync` type, and every loan given to a task is live until the wait of its scope is over |
| I6 | A function's `from` and `into` clauses, together with type-parameter flow, describe every way its body lets a borrow leave through its result or through its parameters |

I6 is what makes checking one function at a time sufficient: a caller reasons about a
callee from the signature alone.

## 2. Vocabulary

* A **path** is a local followed by projections: `.f` (field or tuple index), `[_]`
  (any element), `.*` (dereference of a borrow), `.v` (payload of variant `v`).
  `root(π)` is its local. `derefs(π)` is the number of `.*` in it. Indexing or slicing a
  slice counts as a dereference of the slice. A path may also start at a `static`; such
  a path takes no loans, and a borrow of it has the empty origin set (§12).
* Two paths **overlap** if one is a prefix of the other. Different fields of one struct
  do not overlap. `[_]` overlaps `[_]`.
* A **loan** is `(id, path, kind, point)` with `kind` shared or exclusive. A loan is
  **on local storage** if its path has no dereference. Such a loan dies with its root
  local.
* An **origin** is one of: a loan; `Param(p)` for a parameter `p`; `Inner(p)`, the
  borrows stored inside what `p` refers to; `Self(s)` for a scope parameter. `static`
  needs no representation: it is the empty set.
* Every local has one **origin set** `O(x)` at each point. It covers all borrows
  anywhere inside the local, and what can be reached through it. For a local of a
  self-contained type it starts empty and grows only by widening (4.4): an `Arena` that
  hands out `&mut T` into its own memory must carry the origins of what is stored there,
  or a borrow of a dead local could be stored into the arena and read back. This is the
  "one origin set per view value" of §13.4, extended to every local. A type that is or
  may be a view includes a type parameter without `Owned` and an associated type such as
  `I.Item`.
* `inner(S)` is what can be read out through the borrows in `S`:

  | Element of `S` | Contributes |
  |---|---|
  | a loan on path `λ` | the origin set of a read of `λ` (§4.3) at the current point: `O(y)` for `λ = y` with no dereference, and `inner` applied once per dereference otherwise, so a loan on `p.*` contributes `Inner(p)`, not `Param(p)` |
  | `Param(p)` or `Inner(p)` | `Inner(p)` |

  `inner*(S)` is `S` closed under `inner`.

## 3. Analysis A: moves and linear values

A forward dataflow. The state maps each path that is ever moved, and each local, to one
of **init**, **moved**, **maybe** (moved on some path). The join of *init* and *moved* is
*maybe*. For each path of enum type, the state also holds the set of variants the path
may hold. It starts as every variant, and the join is the union.

When merging two states, the [move checker](../../crates/cfg/src/check/moves.rs)
stores a path's state and direct move sites only where they differ from
the inherited fact. An unrecorded path inherits from its nearest recorded
prefix, or defaults to *init* with no sites. A path missing from both
inputs therefore has exactly the joined fact of its parent. Visiting
explicit paths in lexicographic order puts every parent before its
children, so the checker can compare each result with the fact already
inherited from the output. Loop witnesses and linear payload obligations
are tracked separately.

Transfer:

| Statement | Effect |
|---|---|
| storage start of `x` | `x` is *moved* (it holds nothing yet). A parameter and a `scope` local arrive holding their value: *init* |
| `π = ...` | `π` and everything under it become *init*. A constructor records its variant, a move transfers known variants, and an unknown value may hold every variant |
| the variant record `π is v` (pipeline.md §5) | `π` may hold only `v` |
| the variant record `π is not v` | `π` may no longer hold `v` |
| a use of `π` marked **move** | `π` becomes *moved*. Everything under it too |
| a use marked **copy**, or a shared borrow | no change |
| an exclusive borrow of `π` | forget known variants at and below `π` because the borrower can replace the value |

Variant facts apply to locals and their by-value fields and payloads.
All indices share the path `[_]`, and dereferences may alias. Treat
values read through either as unknown. For example, replacing `a[0]`
with `.none` tells the checker nothing about the old value of `a[1]`.

**The payload of a variant that a path cannot hold is no value.** The checks below
ignore `π.w` when `π` may not hold `w`, and an enum path stands for its payloads: an
enum value whose payloads are moved, absent or not linear holds nothing linear. The
exception is `T ! E`, which is linear in itself (§10 of the specification): each of its
two variants is an obligation, whatever `T` and `E` are, until its payload is moved.
That is why lowering moves the payload of the chosen variant of a `T ! E` (pipeline.md
§5). So
`match o { .some(t) => t.release(), .none => {} }` consumes a linear `o: ?Token` on both
arms, and so does `if let .some(t) = o { t.release(); }`, whose other path holds `none`.
`o` stays usable in the `.none` arm. `let o: ?Token = .none;` needs no consuming,
and a `?Token` returned by a call may hold either variant, so it must be consumed.

Keep track of which variants still carry a linear obligation separately
from which variants are possible. A field or payload that has never been
inspected may contain any linear variant of its type. An explicitly empty
set of obligations means that every possible payload is absent, consumed
or discardable. At a join, take the union of the obligations from each
incoming path, excluding paths where the enclosing variant is absent.
For a nested pattern such as `.unsent(.full(item))`, follow the recorded
inner obligations. Moving `item` discharges that payload. A path that can
still hold `.closed(item)` keeps its obligation. Moving an aggregate
transfers its nested obligations with it and leaves its siblings alone.

An intact tuple also uses the recorded variants of its fields. In
`(i64, ?Token)`, a known `.none` leaves no token to consume even if
neither field has moved. If one incoming path can hold `.some(token)`,
the obligation remains. A sibling field containing an unhandled result
also retains its own obligation.

For example, after moving the first field of `(Token, ?Token)`, the
second field might still own a token. [Handling it on only one branch](../../conformance/ownership/nested_payload_leaked.ingot)
can leak it. [Moving it on one branch and consuming any present token
on the other](../../conformance/ownership/nested_payload_consumed.ingot)
leaves no obligation in the pair. The Core [subtree move theorem](../../proofs/core/AggregatePlaces.v)
specifies the transfer for concrete shapes. Compiler tests cover the
approximation at joins.

Checks:

| At | Condition | Error |
|---|---|---|
| any read, borrow or move of `π` | `π`, a prefix of it, or (for a whole read) anything under it is *moved* or *maybe* | E1001. `move`: the moving statements that reach here. `loop` if one of them is later in the same loop |
| a move out of a path with a dereference, an element, or a `static` | always | E1002 |
| `π = ...` | `π` or something under it has linear type and is *init* or *maybe*, and no step of `π` is a raw-pointer dereference | E1004 |
| storage end of `x` | some path under `x` has linear type and is *init* or *maybe* | E1003, reported once per local at its declaration, with one `scope_end` per exit that reaches a failing storage end |

Notes:

* "Linear type" includes a type parameter without `Discard`. The fix for that case is
  the bound, not a `defer`.
* A store whose path has a raw-pointer dereference anywhere (`p.* = v`, `p.*.f = v`,
  `(p.*)[i] = v`) is not E1004, whatever the type: allocator memory is not a place and
  the checker cannot know what it holds, and overwriting a live linear value there only
  leaks it (02 §10). The same store through a `&mut` or a local is still E1004.
* Deferred blocks were copied to every exit by lowering, so a value consumed in a
  `defer` is *moved* at each storage end that follows the copy. If the value is also
  moved earlier on that path, the copy's use reports E1005 instead of E1001, with the
  `defer` role pointing at the deferred block.
* **Exclusive borrows passed on are reborrowed, not moved.** Lowering turns an argument,
  a receiver, a `spawn` or `dispatch` argument or a `for` iterand that is a place of type
  `&mut T` or `[]mut T` into a two-phase reborrow `&mut p.*` (§12). Any other by-value
  use of such a place (binding, returning, storing, capturing) is a move, and a move out
  of a dereference is E1002.
* `@replace(&mut p, v)` and `@swap(&mut a, &mut b)` leave their places *init*; they are
  how a value is moved out from behind a borrow. `p.take()` is `@replace(&mut p, .none)`.
* A linear temporary (§11) is a local whose storage ends at the end of its statement, so
  E1003 for it is reported at the expression that made it.
* A struct with a linear field that is partly moved is consumed field by field. Where
  one of the struct's fields is not visible (outside its module, unless every field is
  `pub`, or `pub(pkg)` inside its package), that is E1006. A fieldless struct counts as
  having a private field.

## 4. Analysis B: origin sets

A forward dataflow computing `O(x)` for every view-typed local. Sets only grow at joins
(union). Transfer functions are below. `S(e)` is the origin set of the value of `e`.

### 4.1 Entry

For each parameter `p` whose type is or may be a view type: `O(p) = { Param(p) }`. A
scope parameter gets `{ Self(p) }`.

### 4.2 Borrows

For `&π` or `&mut π` with root `x`:

| `derefs(π)` | New loan | Origin set of the result |
|---|---|---|
| 0 | yes, on `π` | `{ loan }` |
| 1 or more, every dereference through a shared borrow | no | `O(x)`, and `inner*(O(x))` if `derefs(π) >= 2` |
| 1 or more, some dereference through an exclusive borrow | yes, on `π`, of the kind being taken | `{ loan } ∪ O(x)`, and `inner*(O(x))` if `derefs(π) >= 2` |

The middle row is why a reborrow of shared data never restricts the borrow it came
from: shared borrows are `Copy`, and what protects the data is the original loan, which
the new value carries in `O(x)`.

The last row is the rule of §13.1 that a reborrow through `p` has origin `p`: for a
parameter `p`, `O(p)` is `{ Param(p) }`, never `Inner(p)`.

### 4.3 Reads

A copy or move of path `π` with root `x`, where the value has a view type:

| `derefs(π)` | Origin set of the value |
|---|---|
| 0 | `O(x)` |
| 1 or more | `inner(O(x))`, closed once more per further dereference |

So a view copied out of what a parameter refers to has origin `Inner(p)`, which is the
`p.*` of a `from` clause.

### 4.4 Stores

`π = v` where `v` has a view type, `S = S(v)`, `x = root(π)`:

* `derefs(π) = 0` and `π` is the whole local: `O(x) := S`. (A strong update. Analysis C
  has already rejected the assignment if a loan on `x` is live.)
* `derefs(π) = 0` otherwise: `O(x) := O(x) ∪ S`.
* `derefs(π) >= 1`: the value lands in memory that `x` only points at. **Widen** every
  place it may land in: for each origin `o` in `O(x)`:

  | `o` | Action |
  |---|---|
  | a loan with path `λ` | perform the store `λ' = v` recursively, where `λ'` is `λ` with the remaining projections. In the common case `λ` has no dereference and this is `O(root(λ)) ∪= S` |
  | `Param(p)`, `Inner(p)` | every element of `S` must be allowed into `p` (section 6.2), else E1204 or E1205 |
  | `Self(p)` | the same, for a scope parameter |

**The kill rule.** When a place `ρ` of borrow type with no dereference in its path (a
local `r`, or a field such as `it.cur`) is assigned as a whole, every loan whose path
starts with `ρ.*` is removed from every origin set first. After the assignment
`r` no longer leads to the old referent, and values that reborrowed through the old
`r` are protected by the origins of the old `r`, which they also hold. This is what
accepts a cursor loop:

```ingot
var cur: &mut Node = head;
while let .some(next) = &mut cur.next {     // loan on cur.*.next, held by `next`
    cur = next.get_mut();                   // kills that loan, then O(cur) := O(next)
}
```

### 4.5 Calls

For `dest = f(a_1, ..., a_n)`, after the arguments are evaluated. `A_i = S(a_i)`.

1. **`into`.** For each parameter `x` declared `into p`: store `A_x` through `a_p`, by
   the widening rule of 4.4, treating `a_p` as a path with one dereference. If `p` is a
   scope, the store is `O(σ) ∪= A_x` for each scope `σ` in `S(a_p)`, or a check
   against `Self` if `a_p` is itself a scope parameter.
2. **Type-parameter flow.** For each type parameter `T` of `f`, let `U_T` be the union,
   over every parameter `q` whose type mentions `T`, of (a type parameter bounded by
   `Fn(..) -> R`, `FnMut` or `FnOnce` mentions the type parameters of that signature,
   outside any borrow; 02-memory §13.3):
   `A_q` if `T` occurs in the type of `q` outside any borrow, and `inner⁺(A_q)` if it
   occurs inside one. `inner⁺(S)` is `inner*(inner(S))`: what is hidden inside the
   borrow, without the borrow's own origins (its loan, `Param(q)`), which are not a `T`. Then for every parameter `p` passed by `&mut` or `[]mut` whose type mentions
   `T`, store `U_T` through `a_p` as in step 1. If `T` occurs both inside
   and outside a borrow, include both contributions. `U_T` may be skipped
   only when the argument for `T` and its projected occurrences in the
   signature are known to carry no borrows. Inspect fields, variant
   payloads and callable bounds too. Each projection activates only its
   own parameters. An unrelated allocator in `List[u8, A]` cannot make
   a byte carry origins. An unknown property keeps the union
   ([02-memory §13.3](../02-memory.md#133-type-parameters-carry-their-own-flow)).
   When following a chain of loans for this store or a builtin store in step 6,
   skip a terminal local of integer, boolean or floating-point type. For example,
   swapping two elements of `[]mut &mut i64` can move loans between the slots.
   The integers they point to cannot themselves hold those loans. This exception
   leaves the loans on those integers intact and does not apply to explicit
   `into` contracts.
3. **Result.** For each `from p` add `A_p ∪ inner*(A_p)` to `S(dest)`.
   For `from p.*` add `inner(A_p)`. For each type parameter `T` mentioned
   by the success or error type, add `U_T`. A `from static` clause
   contributes no origins.
4. A call through a `fn` value, a closure or `&dyn Fn` has no clauses (§13.5): the
   result's set is the union of all `A_i ∪ inner*(A_i)` and the set of the callable.
5. `@slice_from_raw`, `@borrow_from_raw`, `@offset` and a raw pointer cast give the empty
   set: a raw pointer has no origins (02-memory §15).
6. Builtins that move views: the result of `@replace(&mut p, v)` has the origin set of a
   read of `p` before the store, and the store of `v` is a widening store through the
   borrow (4.4). `@swap(&mut a, &mut b)` is two such stores. `@forget(x)` is a move of
   `x`. `@zero(T)` and `@bits(T, x)` give the empty set.
   Both choices of `@select(c, a, b)` are evaluated. A view result carries
   the union of the origin sets of `a` and `b`, so both sources remain
   borrowed through the last use of the result.
7. **Associated types.** In type-parameter flow (step 2 and §13.4), a type that mentions
   `T.Item` mentions `T`. A function whose result mentions `Self`, an associated type or
   a type parameter may carry a `from` clause (§13.1): `it.next()` under `I: Iter`
   gives `inner(A_it)` by `from self.*`.

### 4.6 Closures

Creating a closure is an aggregate whose fields are the captures. A `&x` or `&mut x`
capture is a borrow as in 4.2. `O(closure)` is the union of the captures' sets. If any
capture is an exclusive borrow of a view-typed place, the union of all captures' sets is
also stored through it, since the body may move one capture's view into another.

The closure body is checked as a separate function over the capture record `C`: its
parameters are the declared ones plus `self`, of type `&C` for an `Fn` closure, `&mut C`
for an `FnMut` one and `C` for an `FnOnce` one (§5.6), and each capture name is a field
of `C`. Moving a `&mut` capture out of an `FnMut` closure is then E1002 by the ordinary
rule, and an `Fn` closure, whose captures are all shared borrows or `Copy`, needs no body
check beyond typing. The body has no clauses, so a store that reaches a parameter or a
capture from a *different* parameter or capture is E1204 with no fix.

## 5. Analysis C: loans

### 5.1 Liveness

Run a backward liveness analysis on locals, where a *use* is any read, move, borrow or
storage-dependent terminator (`scope_wait(σ)` uses `σ`). A local is **use-live** at a
point if some path from there reads it before it is assigned as a whole.

The [loan checker](../../crates/cfg/src/check/loans.rs) maps each use-live
local to a witness span. When successors supply different witnesses, the
earliest span in source order wins. During iteration, only the map at each
block entry is needed. After convergence, the checker repeats the same
backward transfer to recover the state before each statement and terminator.

A loan `L` is **live** at a point if it is in the least set satisfying:

* `L ∈ O(v)` at that point, and `v` is use-live or some live loan has root `v`.

The second half matters: a borrow of a container keeps the container's own borrows
alive, even though the container variable is never named again.

A two-phase exclusive borrow counts as a **shared** loan from its creation until
activation, and as exclusive from then on. A call activates at its terminator.
`@replace` and `@swap` evaluate each destination address once, in argument
order. A fresh temporary holds each address until the builtin statement,
which activates all its destination loans together. The two `@swap` loans
must be disjoint. Two indexed elements of the same slice still overlap
under the checker's index rule. Distinct fields can be exchanged.

Ownership and origin transfers use the original places (§4.5).
`@replace` returns the old value's origins. `@swap` reads both values'
origins and move states before storing either, so a retained borrow or
linear obligation follows its value. Invalidate range facts about both
places at the write, including facts learned while evaluating the second
argument.

An ordinary automatic exclusive method receiver requests shared access at
reservation. It also conflicts with any overlapping loan of exclusive kind,
including another pending reservation (E1102). The new loan retains its
exclusive kind. At the activating call, check the exclusive request against
all other overlapping live loans after evaluating the arguments. This includes
loans held by the arguments themselves. Keep the ordinary exclusive creation
check for other two-phase borrows. A shared loan that ends during argument
evaluation can therefore block neither access. A surviving reader is reported
at activation, with the use that still keeps it live.

On a loop back edge, a previous call can reach the next execution of its
own reservation site. Both iterations share a static loan ID. Track the
live holders of that ID, including those reached through other loans.
Before activation, treat the reservation as pending if its only live
holder is the receiver temporary moved by the matching automatic call.
The move consumes that temporary. A result or alias surviving the call
keeps exclusive access, even when the next iteration reuses the site.
The [loop cases](../../crates/driver/tests/ownership_loans.rs) cover both
the fresh reservation and a result carried across the back edge.

### 5.2 Access checks

At every statement and terminator, each access to a path `π` is checked against every
loan `L` that is live at that point, was not created by this execution of the same
statement, and whose path overlaps `π`. A loan that the same statement created on an
earlier iteration of a loop, and that is still live, does conflict: two tasks spawned in
one loop with `&mut total` are E1102. The conflicts are:

| Access to `π` | Conflicts when | Error |
|---|---|---|
| copy, or shared borrow | `L` is exclusive | E1103 |
| exclusive borrow | always | E1102 |
| assignment | always, except loans removed by the kill rule | E1101 |
| move, `@forget` | always | E1104 |
| storage end of `root(π)` | `L` is on local storage of that local | E1105, or E1403 if a holder of `L` that keeps it live is a scope |

Every one of these reports `borrow` (the point of `L`) and `later_use` (a use of a
holder that keeps `L` live; for a scope, the `scope_wait`).

A compound assignment `π op= e` reads and writes `π` as one access. It is checked as
an assignment, so a live loan on `π` gives E1101 and not also E1103.

An access *through* the borrow that holds an exclusive loan is an access to a path
rooted at a different local (`r.*...`), so it does not overlap and needs no exception.

## 6. The function boundary

### 6.1 Returns

For `return v`, and for `fail e`, where the value has a view type, each origin in `S(v)`:

| Origin | Requirement | Error |
|---|---|---|
| a loan on local storage | never allowed | E1203 |
| any other loan | none. It is a reborrow through a borrow, and the other origins in the set cover it | |
| `Param(p)` | `from p`, or the result type mentions a type parameter that occurs in the type of `p` outside any borrow | E1202, fix adds `p` |
| `Inner(p)` | `from p` or `from p.*`, or the result type mentions a type parameter that the type of `p` mentions | E1202, fix adds `p.*` |
| `Self(s)` | `from s` | E1202 |

**Waitable bodies with owned outputs.** When success and failure
both carry no borrow, a preparation may still lend the caller an
operation that borrows its inputs. The temporary keeps their origins
through later arm preparation and polling. A loan on storage local to
the preparation remains E1203. On a selected edge only a result that
can carry a borrow needs origins. For example, `handle.wait()` keeps
the handle borrowed through selection and lets the chosen arm join
it. An output that can carry a borrow still needs its declared origins.

**In a closure body** a returned view may hold any parameter or capture origin, because
§13.5 assumes exactly that at the call. Only a loan on the body's own storage is an error
(E1203).

E1201 (no `from` clause at all) is found in phase 6 from the signature. Its fix needs
the body: run this analysis with an empty clause and emit the clause that would make
every return pass.

### 6.2 Stores that reach a parameter

When widening reaches `Param(p)`, `Inner(p)` or `Self(p)` with a set `S` to store, each
element of `S` must be one of:

* `Inner(p)` itself (moving things around inside `p`);
* `Param(x)` or `Inner(x)` where `x` is declared `into p`;
* `Param(x)` where a type parameter that the type of `p` mentions occurs in the type
  of `x` outside any borrow, or `Inner(x)` where the types of `x` and `p` mention a
  common type parameter. This is exactly what the caller adds by type-parameter flow
  (§4.5 step 2): `A_x` when `T` is outside a borrow in `x`'s type, only `inner*(A_x)`
  when it is inside one. So `fn set[T](h: &mut Holder[T], x: &T) { h.r = x; }` stores
  the borrow `x` itself, which the caller does not add, and needs `into h`;
* a loan that is not on local storage.

`Param(x)` or `Inner(x)` otherwise is E1204, with the fix ` into p` on `x` when `p` is
`&mut`, `[]mut` or `&Scope` (E1206 rejects `into` on anything else, so there is then no fix). A
loan on local storage is E1205.

### 6.3 Interface implementations

Checked in phase 6, not here: an implementation's `from` and `into` clauses must be a
subset of the interface method's (E0509). The body is then checked against the
implementation's own clauses.

## 7. Scopes and tasks

Lowering gives `scope s { B }` this shape (pipeline.md section 5):

```
storage_start(σ) ; s = &σ ; B ; deferred code of B ; storage_end(locals of B) ; scope_wait(σ) ; storage_end(σ)
```

* Lowering declares a local `σ: Scope` and binds `s = &σ`: a shared loan `L_σ`, and
  `O(s) = { L_σ }`. `O(σ)` starts empty. `s` is an ordinary local holding a borrow, so a
  copy of it, a field that holds it and a capture of it are followed like any other
  borrow, and an escape of it is an ordinary E1203 or E1105.
* `spawn f(a_1..a_n) in e`, with `A = A_1 ∪ ... ∪ A_n` the union of the argument sets:
  1. every argument type and the result type must be `Send`, else E1401;
  2. the effects of the call on its arguments (4.5 steps 1 and 2) are applied now;
  3. `A` is stored through `e`, as a store through a path with one dereference (4.4).
     For a loan on a scope `σ'` in `S(e)` that is `O(σ') ∪= A`. For `Self(p)`,
     `Param(p)` or `Inner(p)` in `S(e)` (a scope parameter) it is the check of 6.2;
  4. the handle, if any, gets `S(e) ∪ (the result set of step 3 of 4.5)`. The loan on
     the scope in `S(e)` is what keeps a handle, and anything returned `from` it, from
     leaving the block.
* `scope_wait(σ)` is a use of `σ`. Since it comes after the storage ends of the block's
  locals, any loan in `O(σ)` on a local of `B` is live at that storage end: E1403.
* A scope reached through a field of a parameter (`c.s`, with `c: &Ctx`) cannot be
  named by `into`, so a spawn into it is E1204.
* `h.join()` does not shrink `O(σ)`. Loans given to a task end with the scope.
* Two tasks given overlapping exclusive borrows conflict by 5.2, because the first
  loan is live (held by `σ`) when the second is taken.

`par for` is checked as a closure with one parameter (the item) and one shared-borrow
capture per outer local it names:

| Check | Error |
|---|---|
| the item type is `Send` | E1401 |
| each captured local's type is `Sync` | E1402 |
| the body does not assign, move or exclusively borrow a captured local | E1407 |

In the enclosing function the whole loop is one terminator that shared-borrows every
captured local and consumes or reborrows the iterated value, so the ordinary access
checks apply to it.

## 8. Worked examples

**Ending a borrow by last use.**

```ingot
var x: i64 = 1;
let r = &x;          // loan L1 on x, O(r) = {L1}
show(r.*);           // last use of r
x = 2;               // r is not use-live, so L1 is not live: accepted
```

Swap the last two lines and `x = 2` is an assignment overlapping live `L1`: E1101.

**A borrow of a container protects what the container borrows.**

```ingot
let words = split(text, &arena);     // O(words) = {L_text.., L_arena}
let w = &words;                      // L_w on words, O(w) = {L_w}
arena.reset();                       // needs &mut arena
show(w.*[0]);
```

`w` is use-live, so `L_w` is live. `L_w` has root `words`, so the loans in `O(words)`
are live by the second half of 5.1, including the one on `arena`: E1102.

**`from self.*` releases the receiver.**

```ingot
fn rest(self: &Parser) -> []u8 from self.* { return self.src[self.pos..self.src.len]; }
```

In the body, `self.src` is a copy of a view out of path `self.*.src`, one dereference,
so its set is `inner({Param(self)}) = {Inner(self)}`. Slicing a shared slice
dereferences a shared borrow and adds no loan. The return check finds `Inner(self)`,
which `from self.*` allows. At a call `parser.rest()`, the result's set is
`inner({L_parser}) = O(parser)`, which does not contain `L_parser`, so the parser is
free again as soon as the call returns.

**A reborrow is not an inner borrow.**

```ingot
fn take(self: &mut W) -> []mut u8 from self.* { return self.buf[0..1]; }
```

`self.buf[0..1]` reborrows through `self.*.buf` and then through the slice, two
dereferences with an exclusive one: a new loan, and the set `{loan, Param(self),
Inner(self)}`. `Param(self)` is not covered by `from self.*`: E1202.

**A task keeps its arguments until the scope ends.**

```ingot
var total: i64 = 0;
scope s {
    let h = spawn bump(&mut total) in s;   // L on total, O(σ) = {L}
    h.join();
    total += 1;                            // σ is use-live until scope_wait: E1101
}
total += 1;                                // accepted
```

## 9. What this algorithm is not precise about

These are accepted consequences of the design, not bugs. Each rejects some programs
that are in fact safe.

* One origin set per local, for all the borrows inside it.
* All elements of an array or slice are one path.
* A handle's `join` does not release the task's borrows.
* A closure is assumed to move any capture's view into any exclusively captured place.
* A call through a function value is assumed to return anything it was given.

## 10. Open points

* The algorithm has not been run. The worked examples were traced by hand.
* No proof of I1 to I6 exists. The places most worth attacking are the kill rule
  (4.4), the transitive liveness rule (5.1), and widening through chains of borrows.
* Kernel and kernel-helper bodies need no ownership analysis: they cannot borrow. Their
  rules (§27.1) are checked in phase 7, each body on its own.
* **Widening through shared origins is too strict.** One set per value mixes where a
  slice lives with what its elements borrow, so storing into `words[i]` of a slice that
  also holds `Inner(req)`, for a `req: &Request`, is reported although nothing can be
  stored through `req`. "No `Cell` by value" is not enough to skip it: a type can reach
  an arena through a borrow field (`struct W { a: &Arena }`), and a store through what
  the arena hands out would be lost. The fix that is sound uses a stronger property. A
  type is **frozen** when no `Cell`, no raw pointer, no `dyn` and no type parameter occurs
  in it at any depth: in its fields, payloads and elements, through borrows, and in
  generic arguments. Widening may skip `Param(p)` and `Inner(p)` when the type of `p` is
  a shared borrow or a shared slice of a frozen type, and skip a shared loan on a local
  of a frozen type. This covers a `req: &Request` of slices and scalars, and not one
  that holds a `List`; the precise fix is two origin sets per value (where a view
  points, and what its target holds), which is not planned. Until the frozen rule is
  built, the rule stays as written.
