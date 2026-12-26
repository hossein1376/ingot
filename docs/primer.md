# Writing Ingot: a primer for agents

Read this before writing Ingot. It is the short form of the specification, ordered by
what trips up someone who already knows Rust, Zig, Go or Swift. Where this primer is
silent, check the [specification](README.md) or run `ingot explain CODE`.

The [compiler status](../README.md#status) and [standard library guide](std/plan.md)
identify which parts of the design you can use today.

## 1. One complete program

Count newline bytes in a file using a fixed buffer, native-width vectors
and a deterministic chunked reduction. Save the program as `count.ingot`.
The reader borrows the file. Both paths after opening it consume the file
exactly once, preserving a read error if closing also fails.

```ingot
import std.Env;
import std.fs.CloseErr;
import std.fs.OpenErr;
import std.io.ReadErr;
import std.io.Reader;
import std.io.WriteErr;
import std.par.map_reduce;
import std.simd;

enum AppErr {
    open: from OpenErr,
    read: from ReadErr,
    close: from CloseErr,
    write: from WriteErr,
    usage,
}

fn count_lines(data: []u8) -> i64 {
    let n = @lanes(simd.U8);
    let nl = @splat(simd.U8, '\n');
    var total: i64 = 0;
    var i: i64 = 0;
    while i + n <= data.len {
        total += @count(@load(simd.U8, data, i) == nl);
        i += n;
    }
    return total + @count(@load_tail(simd.U8, data, i) == nl);
}

fn add(a: i64, b: i64) -> i64 {
    return a + b;
}

fn count_file(input: &Reader) -> i64 ! ReadErr {
    var buf: [65536]u8 = @zero;
    var total: i64 = 0;
    loop {
        let n = try input.read(&mut buf[..]);
        if n == 0 {
            return total;
        }
        let data = &buf[..n];
        total += map_reduce(data.chunks(4096), 0, count_lines, add);
    }
}

pub fn main(env: &Env) -> void ! AppErr {
    if env.args.len != 2 {
        fail .usage;
    }
    let file = try env.fs.open(env.args[1]);
    let total = count_file(file.reader()) catch e => {
        file.close() catch _ => {};
        fail .read(e);
    };
    try file.close();
    try @format(env.stdout, "{}\n", total);
}
```

From the repository root, after [building the compiler](../README.md#trying-it),
compare the result with `wc -l`.

```sh
target/release/ingot build count.ingot -o target/count
target/count README.md
wc -l README.md
```

## 2. If you know Rust, these are the differences

| Rust | Ingot |
|---|---|
| `fn f<'a>(s: &'a [u8]) -> &'a [u8]` | `fn f(s: []u8) -> []u8 from s`. No lifetime names. Say which parameters the result borrows from |
| `Drop` runs at end of scope | Cleanup is explicit. A *linear* value must be consumed on every path. Write `defer { x.deinit(); }` |
| `x as i32` truncates | `as` only for conversions that lose nothing. Else `@wrap`, `@narrow` (traps), `@sat`, `@nearest` |
| overflow wraps in release | `+ - *` **trap** on overflow, always. `+%` wraps, `+\|` saturates |
| `Result<T, E>`, `?`, `Err(e)` | `T ! E`, `try x`, `fail e;`. `return` never carries an error |
| `Some(x)`, `None`, `Option<T>` | `.some(x)`, `.none`, `?T` |
| `let mut x` | `var x`. `let` is immutable. Names cannot shadow visible locals, parameters, constants or statics |
| `String`, `&str`, `char` | `Str[A]` owns bytes, `[]u8` borrows them. `'a'` is an integer byte literal |
| `usize` | `i64` for every length and index |
| `S { x: 1 }` | `S.{ x: 1 }` |
| `Vec<T>`, `f::<T>(x)` | `List[T, A]`, `f.[T](x)` |
| `trait`, `impl Trait for T` | `interface`, `impl I for T` |
| a block's last expression is its value | **Blocks have no value.** Use `return`. `if`/`match` are expressions only with one expression per branch |
| `\|x\| x + n` | `fn [n](x: i64) -> i64 { return x + n; }`. Captures are listed |
| `v.len()` | `xs.len`, a field |
| `*r` | `r.*` for the whole value. `r.field` and `r.method()` work through a borrow |
| `Vec::new()` uses the global heap | containers take an explicit allocator: `List[u8, Heap].init(env.heap)`. Allocating calls report failures in their error type |
| `thread::spawn`, `tokio::spawn`, `async` | `scope s { spawn f(x) in s; }`. No `async`. Any function may block |
| `Mutex<&T>` | locks and channels hold only borrow-free (`Owned`) data |
| `unsafe { }` | `unsafe("why this is sound") { }`. The reason is required |
| unused variable is a warning | **There are no warnings.** Unused bindings and imports, and a `var` never mutated, are errors |
| names in any case | types are `UpperCamel`, everything else `lower_snake`. The lexer enforces it |
| `println!` | `@format(writer, "..", args)` takes a writer from `Env` and returns `void ! WriteErr`. `@debug("..", args)` is for debugging |
| `static mut` | does not exist. A `static` must be `Sync` |

## 3. Syntax in one screen

```ingot
import std.mem;                    // a module: use as mem.Arena
import std.sync.Atomic;            // an item: use as Atomic

const limit: i64 = 64;
static hits: Atomic[i64] = Atomic[i64].init(0);

copy struct Point { pub x: f64, pub y: f64 }        // copied implicitly
struct Parser { src: []u8, pos: i64 }                // moved; holds a borrow
linear struct File { fd: i32 }                       // must be consumed

copy enum Color: u8 { red = 1, green, blue }
copy enum Shape { circle: f64, rect: Point, empty } // one payload per variant

interface Area { fn area(self: &Self) -> f64; }

impl Area for Shape {
    fn area(self: &Shape) -> f64 {
        return match self.* {
            .circle(r) => 3.14159 * r * r,
            .rect(p) => p.x * p.y,
            .empty => 0.0,
        };
    }
}

fn clamp[T: Ord + Copy](x: T, lo: T, hi: T) -> T {
    if x.cmp(&lo) == .less { return lo; }
    if x.cmp(&hi) == .greater { return hi; }
    return x;
}

test "clamp keeps the middle" {
    @assert(clamp(5, 0, 10) == 5);
}
```

Statements:

```ingot
let a = f();                       // immutable, type from the initializer
var b: [64]u8 = @zero;             // mutable
_ = g();                           // discard a result on purpose
if c { .. } else if d { .. } else { .. }
if let .some(v) = lookup(k) { .. }
while i < n { .. }
loop { .. }                        // forever
for i in 0..n { .. }               // 0 to n-1.  0..=n includes n.  `step 4` allowed
for x in xs { .. }                 // xs: []T with T: Copy gives T;  xs: []mut T gives &mut T
for i, x in xs { .. }
outer: for row in rows { for v in row { if v == 0 { break outer; } } }
match x { .a => { .. } .b(v) => { .. } else => { .. } }
defer { cleanup(); }               // runs at every exit of the enclosing block
```

* Bindings, assignments, calls and jump statements end with `;`. Control-flow
  statements and `defer` use braced blocks.
* `a & b == 0` is an error: put parentheses around bitwise and shift operations when
  they are mixed with anything else.
* Conditions must be `bool`. Write `n != 0`.
* A call whose result is not `void` cannot stand alone. Use it, bind it, or `_ =` it.

## 4. Numbers

```ingot
let a: i32 = 2147483647;
let b = a + 1;                 // traps at run time: integer overflow
let c = a +% 1;                // wraps to -2147483648
let d = a +| 1;                // stays at 2147483647
let e = a as i64;              // fine: lossless
let f = @narrow(i16, a);       // traps if it does not fit
let g = @wrap(u8, a);          // modulo 256
let h = @sat(u8, a);           // 255
let k = @nearest(f32, a);      // rounds
```

* Numeric types never convert implicitly. An untyped literal takes the type its
  context needs, else `i64` or `f64`.
* Indices are `i64`. Index with a `u8` by writing `table[b as i64]`.
* Integer `/ %` trap on a zero divisor or signed division overflow (`MIN / -1`).
  Shifts trap when the count is out of range. `@div_or` and `@rem_or` take a
  fallback value, and `@shl` and `@shr` reduce the count modulo the bit width.
* Floats are strict IEEE: nothing is reassociated or fused. `@fma(a, b, c)` is explicit.
* A trap ends the process. It is for bugs, not for conditions a caller should handle.

## 5. Errors

```ingot
import std.io.ReadErr;
import std.io.Reader;

enum ParseErr { empty, bad_digit: u8 }
enum LoadErr { read: from ReadErr, parse: from ParseErr }

fn digit(c: u8) -> u8 ! ParseErr {
    if c < '0' || c > '9' { fail .bad_digit(c); }
    return c - '0';
}

fn load(input: &Reader) -> u8 ! LoadErr {
    var first: [1]u8 = @zero;
    if try input.read(&mut first[..]) == 0 { fail .parse(.empty); }
    return try digit(first[0]);
}

let d = digit(c) catch _ => 0;                  // replace the error with a value
let e = digit(c) catch err => {                 // or run a block that must leave
    @debug("bad digit: {}", err);
    return;
};
let last = numbers.pop() orelse 0;              // the same for ?i64
```

* A result cannot be ignored, stored in a `let` and forgotten, or discarded with `_ =`.
* `try` works when the enclosing function's error type is the same, or has a variant
  declared `from` that type.
* `defer { .. }` runs on normal and error exits from its block in reverse declaration
  order. `errdefer { .. }` runs only when an error propagates out of its block. Handle
  fallible cleanup calls inside both with `catch`. A trap runs neither form.

## 6. Ownership

**Three kinds of value behavior.**

| Kind | Declared | Behavior |
|---|---|---|
| copy | scalars, vectors, `&T`, `[]T`, `copy struct`, `copy enum` | duplicated freely |
| move | plain `struct`, `enum`, `&mut T`, `[]mut T` | one owner. Using it after a move is an error. May be dropped silently |
| linear | `linear struct`, every `T ! E`, `Task[R]`, owning containers, composites containing linear values | **must be consumed exactly once on every path** |

```ingot
import std.fs.File;
import std.fs.Fs;
import std.fs.OpenErr;
import std.io.ReadErr;

enum IoErr { open: from OpenErr, read: from ReadErr, empty }

fn read_prefix(files: &Fs, path: []u8, out: []mut u8) -> i64 ! IoErr {
    let f = try files.open(path);
    defer { f.close() catch _ => {}; }     // a missing close would give E1003
    return try f.read(out);
}

fn open_after_first_byte(files: &Fs, path: []u8) -> File ! IoErr {
    let f = try files.open(path);
    errdefer { f.close() catch _ => {}; }  // only on failure
    var first: [1]u8 = @zero;
    if try f.read(&mut first[..]) == 0 { fail .empty; }
    return f;                              // on success the caller owns it
}
```

* Consuming means passing by value, returning, storing, or destructuring. A composite
  transfers its linear fields with it. Every such field still needs to be consumed.
* A linear value assigned over is an error. Take the old one out with `@replace`.
* You cannot move out of a borrow or an array element. Use `@replace`, `@swap`, or an
  `?T` field with `.take()`.
* `@forget(x)` consumes without cleanup. It is listed by `ingot audit`.
* In a generic, an unbounded `T` might be linear. Add `T: Discard` to let one go, or
  `T: Copy` to duplicate it. `T: Owned` means it contains no borrow. It can still be
  linear.

## 7. Borrows

`&x` shares, `&mut x` is exclusive. While something is borrowed exclusively nothing else
may touch it, and while it is shared nothing may change or move it. A borrow ends at its
last use, not at the end of the block.

A method may borrow its receiver for you: `list.push(x)`. Write new borrows of
other arguments explicitly: `fill(&mut buf[..], 0)`. An existing mutable borrow
passed as a call argument is automatically reborrowed for that use. Binding it to
a new variable by value moves it.

An automatic `&mut` method receiver is reserved while its arguments are evaluated.
Shared reads are allowed until the call begins. For a nonempty `List[i64, Heap]`,
`try list.push(list.get(0).*)` is valid because the read copies an `i64` and its loan
ends before `push` can grow the list. A loan still needed by a call argument or an
alias used after the call blocks it. An explicit `&mut` argument requires exclusive
access when it is created. See [receiver reservations](02-memory.md#12-borrows).

**Returning a borrow: say where it comes from.**

```ingot
fn first_word(s: []u8) -> []u8 from s { .. }
fn longest(a: []u8, b: []u8) -> []u8 from a, b { .. }
fn greeting() -> []u8 from static { return "hello"; }

impl Parser {
    // borrows the parser itself: the parser stays borrowed while the result lives
    fn pos_mut(self: &mut Parser) -> &mut i64 from self { return &mut self.pos; }

    // borrows only what the parser holds: the parser is free again at once
    fn rest(self: &Parser) -> []u8 from self.* { return self.src[self.pos..self.src.len]; }
}
```

**Storing a borrow: say where it goes.**

```ingot
fn set_input(l: &mut Lexer, text: []u8 into l) { l.src = text; l.pos = 0; }
```

A generic type parameter carries the origins of borrows inside it wherever that
parameter appears in a signature. An explicit borrow in a signature still needs
its own `from` or `into` clause when it escapes the call.

Common shapes:

| You want | Write |
|---|---|
| a slice of an array | `&a[0..n]` or `&mut a[0..n]` |
| a shared view of an exclusive borrow | `&r.*`, or `s.shared()` for a slice |
| two exclusive parts of one slice | `s.split_at_mut(k)`, `s.chunks_mut(n)`, or iterate `for x in s` |
| a struct that points into itself, or a graph | indices, or `Pool[T, A]` with `Handle[T]` |

## 8. Memory

No function allocates unless it was handed an allocator. Prefer an arena: allocate
freely, release everything at once.

```ingot
fn handle(req: &Request, vm: Vm, out: &mut Writer) -> void ! AppErr {
    let arena = try Arena.init(vm, 64 << 20);
    defer { arena.deinit(); }
    let words: []mut []u8 = try split_words(req.body, &arena);
    try render(words, out);
}

fn split_words(text: []u8, a: &Arena) -> []mut []u8 ! AllocErr from text, a { .. }
```

* Arena memory is an ordinary borrow of the arena, so using it after `deinit` or
  `reset` is a compile error.
* Owning containers are linear and carry their allocator in the type:

  ```ingot
  var names = List[[]u8, Heap].init(env.heap);
  defer { names.deinit(); }
  try names.push("ada");
  let all = names.items();               // []T, borrowed from the list
  ```

* Growing a list while a slice of it is alive is a compile error.
* For linear elements, use `push_or_return` and `insert_or_return`. Their allocation
  error contains the uninserted item, so the caller can release it or try again. Use
  `deinit_with` to consume the elements when releasing the list. See [`List`](std/list.md).
* [`Str[A]`](std/str.md) owns bytes without an encoding guarantee. Use
  [`std.text`](std/text.md) to validate or encode UTF-8 and convert decimal numbers.
  [`std.hash`](std/hash.md) offers allocation-free hashing of keys. Equal keys must
  contribute equal byte sequences, and a table must compare keys after a hash match.
* Everything from outside (`heap`, `vm`, `fs`, `net`, `clock`, `stdout`) arrives through
  `main`'s `env` and is passed down as parameters. There are no global functions for I/O.
* `try env.fs.open(path)` takes a byte slice and returns a [linear file](std/fs.md).
  Use `file.reader()` to borrow a reader for the same file position. A helper
  taking `&Reader` can handle both a file and `env.stdin`.
* [`LineReader[A]`](std/plan.md#buffered-line-reading) takes a reader and an
  allocator. `try lines.next()` returns `.some(bytes)` for a line without its
  LF and `.none` at EOF. Finish using the bytes before advancing. Register
  `defer { lines.deinit(); }` after constructing the line reader.
* `try env.stdin.read(&mut buf[..])` returns the number of bytes read. Process only
  that prefix and read again after a positive short read. With a nonempty buffer,
  zero means EOF. `env.stdout.write_all(bytes)` and `@format` return write errors.
  A failed write may already have written part of the output.
* [`BufferedWriter`](std/plan.md#buffered-output) borrows a writer and mutable
  scratch space. Pass `buffer.writer()` anywhere an `&Writer` is expected.
  Use `try buffer.flush()` to deliver pending bytes and keep writing.
  Consume the buffer with `try buffer.finish()` or `buffer.discard()`.

## 9. Concurrency

```ingot
fn fib(n: i64) -> i64 {
    if n < 20 { return fib_seq(n); }
    scope s {
        let left = spawn fib(n - 1) in s;      // a Task[i64], must be joined
        let right = fib(n - 2);
        return left.join() + right;
    }
}

fn scale(xs: []mut f32, k: f32) {
    par for x in xs { x.* = x.* * k; }         // each iteration owns its item
}
```

* A task cannot outlive its `scope`, so it may borrow from the function around it.
* What a task is given stays borrowed **until the scope ends**, even after `join`. Use a
  nested scope to get it back earlier.
* A task cannot borrow a variable declared inside its own `scope` block. Declare shared
  things before the scope.
* A function that spawns into a scope it received says so:
  `fn start(s: &Scope, jobs: &Queue into s) { spawn work(jobs) in s; }`.
* `par for` accepts ranges, slices and iterators implementing `std.par.Split`.
  `par for i, part in xs.chunks(1024)` gives each iteration a read-only, nonempty
  slice of up to 1024 elements. Only the final chunk can be short. The first chunk
  has index zero. On a mutable slice, use `xs.chunks_mut(1024)` for disjoint
  writes or `xs.shared().chunks(1024)` for shared reads.
* A `par for` item must be `Send`, and outer values read by the body must be `Sync`.
  `Send` allows a value to move to another task, and `Sync` allows a shared borrow
  to be used by several tasks. The body may not assign to, move or exclusively
  borrow outer variables. It may `continue` its own iteration, while `break`,
  `return`, `fail` and `try` are prohibited. Use `par.try_each` for fallible work.
* For shared counters or state use `Atomic` or `Mutex`. For owned results, import
  [`std.par.map_reduce`](03-concurrency.md#191-deterministic-reductions), as in the
  opening example. `map_reduce(xs.chunks(1024), empty, map, combine)` consumes the
  remaining items, splitting at the midpoint and combining the left and right
  results in a fixed tree. The identity `empty` is returned only for empty input.
  The iterator must satisfy `Split + Send + Discard`, the accumulator
  `Owned + Send + Discard`, and both callbacks must be shared (`Sync + Fn`). With deterministic callbacks and fixed chunk boundaries,
  the result is independent of worker count, including for floating-point sums.
* `Mutex[T]`, `RwLock[T]`, `Chan[T, A]` take only borrow-free `T`. Send indices,
  handles or owned buffers, not slices.
* A lock guard is linear: `var g = m.lock(); defer { g.unlock(); }`.
* Cancellation is cooperative. Cancellable blocking calls report it as an error.
  CPU-bound work can poll `task.canceled()`.

## 10. SIMD and kernels

```ingot
let v = @load(f32x4, xs, i);                       // one bounds check for 4 lanes
let m = v > @splat(f32x4, 0.0);                    // a mask: boolx4
let w = @select(m, v, @splat(f32x4, 0.0));
@store(out, i, w);
```

* Vector types are `f32x4`, `u8x16`, `i32x8` and so on, up to 512 bits. `simd.F32`,
  `simd.U8` are the widest native ones, and `@lanes(V)` is the lane count.
* Use `@load` for a full vector and `@load_tail` when fewer lanes may remain.
  Tail loads fill missing lanes with zero, so exclude them if zero would contribute
  to the result. Integer vector addition, subtraction and multiplication require
  explicit wrapping or saturating operators (`+%` or `+|`, for example).
* For integer lanes use `@div_or(x, y, fallback)` or `@rem_or(x, y, fallback)`
  with three vectors of the same type. Only lanes with a zero divisor or
  signed overflow take the fallback. See the [builtin reference](builtins.md)
  for shifts, conversions and the rules for constant expressions.
* A `kernel fn` is applied to every index of a range. For example,
  `dispatch saxpy(2.0, xs, ys) over 0..xs.len on exec.simd;` runs a
  [masked vector loop](impl/kernels.md). Use `exec.seq` for a scalar
  loop on the same task. In a kernel, write only
  `out[i]`, read `in[i]` or `in.at_clamped(j)`, and use only non-trapping arithmetic.
  It may call only kernel helpers: a `kernel fn` whose first parameter is not an index,
  which follows the same rules and takes and returns plain values.
* Dispatch checks that slices cover the domain before executing. A kernel declared
  with `reduce(op)` also returns a reduction; its association order is selected by
  the executor. For fixed floating-point grouping across worker counts, use
  `map_reduce` with a fixed partition of the input.

## 11. `unsafe` and C

```ingot
extern "c" { fn strlen(s: *u8) -> i64; }

fn hello_len() -> i64 {
    return unsafe("the argument is a NUL-terminated literal") { strlen(c"hello") };
}
```

Raw pointers (`*T`, `*mut T`) can be made anywhere and used only in `unsafe`. Safe code
has no undefined behavior, and an `unsafe` block that needs nothing unsafe is an error.

## 12. Working with the compiler

| Step | Command |
|---|---|
| check | `ingot check --json` |
| discover available target profiles | `ingot targets` |
| check portable code | `ingot check --all-targets --json` |
| apply the fixes it offers | `ingot fix` |
| understand a code | `ingot explain E1102` |
| see what is still borrowed at a line | `ingot query borrows src/io.ingot:41` |
| find a definition or all uses | `ingot query def FILE:L:C`, `ingot query refs FILE:L:C` |
| learn a library | `ingot api std.mem` |
| run tests | `ingot test --json`, `ingot test --opt --json` |
| format source | `ingot fmt`, `ingot fmt --check` |
| see remaining checks and allocations in a hot function | `ingot cost --fn NAME` |

Write portable code against the standard library on every supported target. When a
CPU or operating-system specialization is needed, use compile-time `@target` queries
such as `when @target.os == .macos` or `when @target.has(.avx512f)`. A binary assumes
the guarantees of its selected profile, including CPU features and native vector
width. Native-width aliases and `@lanes` adapt loops to the profile. Use
`ingot check --all-targets` to check every profile listed in the package (or all
recognized profiles when the package has no target list). See [targets](04-hardware.md#24-targets).

Every diagnostic has a stable code, a primary span, related spans with roles (`borrow`,
`move`, `later_use`, ...) and often an exact fix. Match on the code, not the message.

## 13. The errors you will meet first

| Code | What happened | What to do |
|---|---|---|
| E0104 | a name like `myVar` or `My_Type` | `my_var`, `MyType` |
| E0204 | `a & b == 0` | `(a & b) == 0` |
| E0309 | a local reuses a name in scope | pick another name |
| E0311, E0312 | unused binding; `var` never mutated | remove it or use `_`; change to `let` |
| E0401 | a value of the wrong type, including a different integer width | `x as T` if lossless, else a conversion builtin |
| E0402 | `as` would lose values | `@wrap`, `@narrow`, `@sat` or `@nearest` |
| E0413 | a call's result is dropped | bind it or write `_ =` when it is `Discard` |
| E0414 | a linear value is discarded | consume or transfer the value |
| E0701 | a result used as a plain value | `try`, or `catch` |
| E0703 | `try` on an error type this function cannot return | add a `from` variant to your error enum, or `catch` and convert |
| E1001 | used after it was moved | borrow instead of moving, or restructure |
| E1003 | a linear value is not consumed on some path | `defer { x.deinit(); }`, or `errdefer` if it is returned on success |
| E1101 to E1103 | assigned, borrowed or read while a conflicting borrow is live | end the earlier borrow first: move its last use up, or copy what you need out of it |
| E1105 | something borrowed goes out of scope too early | declare it in an outer block |
| E1201 | a function returns a borrow without `from` | add `from param` |
| E1204 | a borrow is stored through a parameter | add `into param` to the argument |
| E1403 | a task borrows a variable declared inside its scope | declare it before `scope` |
| E1406 | an iterator cannot be split for `par for` | use a slice, range or `std.par.Split` iterator |
| E1407 | a `par for` body changes an outer variable | use an `Atomic`, a `Mutex`, or a reduction |
| E0801 | often: a borrow inside a `Mutex` or `Chan` | store owned data or indices |

## 14. Habits that make Ingot code fast

* One arena per request or per phase. Avoid containers of containers on the heap.
* `for x in xs` and `xs[i]` in `for i in 0..xs.len` need no bounds checks when the
  slice is unchanged. Otherwise prove the index range with a loop condition or
  dominating `@assert`, including a nonnegative lower bound.
* Use `+%` where wrapping is what you mean. It also has no overflow check.
* Pass small `copy` values by value and large ones by `&`.
* Put data that different tasks write into `align(@target.cache_line)` slots.
* Reach for `par for` over chunks before `spawn` per item.
* Ask `ingot cost`. Do not guess what the compiler removed.
