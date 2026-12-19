# Borrowing a list and keeping its elements valid

Suppose `r = l.get(1)` and `s = l.items()` are both live. Removing slot
zero would move the value at slot one. Popping the last slot might leave
that value in place. **Both calls require exclusive access to the list.**
Ending `r` still leaves `s` live. Only after both loans end can either
call proceed. The same rule covers a push that fits in spare capacity.

This follows the [list contract](../../docs/std/list.md) and the
`from self` signatures in [the library](../../std/list.ingot). The key
distinction is between the **place borrowed for conflict checking** and
the **slots accessible through the result**.

| Method | Loan of the receiver | Accessible slots | Permitted writes |
|---|---|---|---|
| `get(i)` | Shared | Slot `i` | None |
| `get_mut(i)` | Exclusive | Slot `i` | Offset zero of this handle |
| `items()` | Shared | `[0, len)` | None |
| `items_mut()` | Exclusive | `[0, len)` | In bounds through this handle |

Even two distinct valid indices conflict if either loan is exclusive.
A future API that splits one exclusive loan would need a separate rule
for disjoint projections.

## Issuing and ending loans

[ListReceiver.v](ListReceiver.v) associates one logical place `[0,1)`
with the receiver for its lifetime. This is a unit of authority. It
occupies no bytes. It exists even for an empty slice or zero-sized
elements. The [list representation](list.md) still owns the underlying
allocation. Loans held **inside** elements live in the books of their
respective source allocations.

A handle consists of the receiver identity and a loan tag. The receiver
book supplies the mode. A table keyed by tag supplies the backing block,
first slot and count. `receiver_ok` requires a sound [loan book](loans.md),
direct children of its owner and projections within the current live
prefix on the current backing block. A handle cannot select a different
mode or enlarge its own window.

* [ListIssue.v](ListIssue.v) proves `delegate_iff` for the existing
  `delegate` operation. Every child covers the same receiver place.
  The overlap rule therefore permits a second loan exactly when both
  modes are shared. `exclusive_unique` derives uniqueness from
  `effective_coherent`. Two shared calls get distinct fresh tags.
* [ListBorrow.v](ListBorrow.v) checks receiver permission, then signed
  bounds. A conflicting request returns outer `None`. An allowed call
  with an invalid index produces `BorrowTrap index len` and publishes
  no handle or successor table. `borrow_sound` proves that a successful
  call supplies exactly the requested projection and preserves every
  previous live handle.
* [ListEnd.v](ListEnd.v) uses `revoke` to end a loan. `end_sound` proves
  expiry of that tag and preservation of every other lookup.
  `last_end_restores` characterizes when the receiver becomes available
  again. Copies of one handle share a tag and expire together.

## Reading, writing and invalidating

[ListAccess.v](ListAccess.v) checks signed offsets relative to the
projection. `read_ref_exact` proves that the typed slot contains the
corresponding logical element. For a backed list the address is aligned
and the entire slot is within the reservation. A successful read with
no backing block requires zero stride. Reading observes a value without
transferring its ownership or conferring independent use of its fields.

`shared_no_write` excludes writes through *any* handle while a shared
reader exists. `exclusive_no_other` excludes reads and writes through
every different handle while a writer exists. `write_ref_sound` proves
readback of the changed payload, equality at every other slot and
preservation of the representation and claims. An edit must preserve
`describe x`, the element's complete aggregate of linear fields.
Replacing such a field would require accounting for both the outgoing
and incoming obligations.

[ListGuard.v](ListGuard.v) puts the existing list operations behind
`with_owner`. The test is the loan machine's `unborrowed` predicate.
`owner_call_iff` proves that a result requires every handle lookup to
fail and that a free receiver gives exactly the underlying result.
`structural_conflicts` covers a direct write, `make_room(1)`,
`push_or_return`, `pop`, `remove`, `swap_remove` and `deinit_with`.
The guard precedes the call, including any allocator decision, bounds
trap or destructor callback. On admission, `guarded_push` and
`guarded_deinit` recover the existing [growth](list.md) and
[destruction](list-removal.md) postconditions.

## Across a sequence of calls

[ListHistory.v](ListHistory.v) proves three consequences by induction
over finite histories of one receiver. Borrowing, ending and writing
use their executable rules. An owner step can replace the vector with
*any* vector after passing the guard. This includes changes of address,
capacity, order and length. It must carry the receiver book forward.
Reads and refusals leave the state alone. Destruction ends the lifetime.

1. **`borrowed_contents`** starts at any of the four successful calls.
   At each later point the handle has expired or it resolves to the
   original mode and window. In the live case the backing identity and
   address, length and capacity are unchanged. All slots outside the
   window are unchanged, as are all slots for a shared loan. The same
   world still represents the list with exactly the original claims.
2. **`owner_requires_expiry`** proves that any admitted owner call
   requires every earlier loan of the receiver to have expired already.
   This includes a call that ultimately fails or does no work.
3. **`no_revival`** proves that after release, lookup, read, write and
   a second release all fail throughout every continuation. This holds
   even after relocating and borrowing the same index again.

## Replay and scope

Run `sh proofs/core/verify.sh` with Rocq 9.3.1.
[ListBorrowExamples.v](ListBorrowExamples.v) computes overlapping
readers, an exclusive update, bounds traps, spare capacity, empty and
zero-sized lists, and equal tags on distinct receivers. The relocation
example ends the outer loan, moves the list, borrows the same index
again and destroys the list. Both loans stored in elements survive the
move and expire when the callbacks consume their fields.

The enclosing semantics must supply fresh receiver identities, keep
each vector paired with its current book, enforce custody of handles
and route all accesses through the typed interface. It must issue an
end only after the last use of every alias. Loan endings here are
explicit. The [reborrowing proof](list-reborrowing.md) extends the
receiver book to nested views and derives endings from future uses
on a finite graph. Proving that the library's raw pointer operations
and compiled code implement these rules remains open.
