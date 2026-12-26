# Property bounds on associated types

[Projection.v](Projection.v) checks the property part of [§8](../../docs/01-core.md)
for a parameter or one associated type. For example, a caller forwarding
`T` to a function requiring `S.Item: Send` must establish `Send` on
`T.Item`. Even a final integer argument cannot repair a missing bound in
that caller.

* `source` identifies the exact parameter and optional associated declaration
  behind every grant. Properties of the parameter, another parameter's item
  or another declaration cannot supply an item's grant.
* `implication` checks the generic grant table against concrete property
  classes. `Copy` implies `Discard`. All numeric bounds imply `Send` and
  `Sync`. Integers qualify for `AtomicValue`, whereas `Num` permits floats.
  `AtomicValue` alone grants neither `Send` nor `Sync`, as a raw pointer to
  owned data illustrates.
* `accepts` checks binder membership and every obligation at each call.
  Parameter forwarding retains the associated declaration. An implementation
  can normalize the item to concrete facts or to a caller's parameter or
  projection. Unresolved final obligations fail. `substitution_sound` proves
  that for any accepted finite chain, following substitutions from any
  granted subject reaches concrete facts satisfying the granted property.
  `Controls` runs positive and negative examples in the kernel.

The model trusts translation of every requirement and call argument,
definition identities, the list of unambiguous declarations accessible
through each parameter's interfaces, expansion of interface and callable
property consequences, implementation selection, alias normalization and
concrete property classification. These are inputs corresponding to
[lowering](../../crates/sema/src/lowering.rs),
[bounds](../../crates/sema/src/traits.rs) and
[properties](../../crates/sema/src/props.rs). The proof covers property
preservation only. It excludes method resolution, type inference, the
validity of `unsafe impl Send` and `unsafe impl Sync`, generated code
and a refinement proof for the Rust checker.

## Projected origins

[ProjectionOrigins.v](ProjectionOrigins.v) checks the decision to omit a
type parameter's origin union under [§§13.3–4](../../docs/02-memory.md).
In `identity_escape`, an empty struct implements `Source` with
`Value = &i64`. Looking only at the struct would drop the local loan on a
call to `ident[S: Source, S.Value: Copy](x: S.Value) -> S.Value`. The
projected argument keeps the loan. An integer item permits omission.

`may_borrow` uses `substitution_sound` to show that the current call
cannot classify a subject as borrow-free when it ultimately resolves to
a view. `retained` shows that even one such occurrence keeps the entire
union for that parameter. `projected_handle` applies
[`actual_origins`](JoinFacts.v) to a by-value projected argument. Every
non-owner tag in the concrete handle's ancestry, including its own tag,
is present in that union.

The proof assumes the [caller](../../crates/cfg/src/check/origins.rs)
supplies all occurrences, including projected fields in nominal types,
and the correct outside and `inner⁺` contributions. It treats each
occurrence as a parameter or associated declaration after normalization.
Unknowns retain the union. Walking the signature, routing the union to
results and mutable stores, and checking escapes are outside this lemma.

## Compare the compiler

From the repository root, run the comparison with a freshly built compiler.

```sh
python3 proofs/core/check_projection.py target/release/ingot
```

For each of the eleven properties on a parameter and on its associated
type, the script checks calls that require each property in turn. It
records the compiler's decisions as 242 equalities and asks Rocq to
reduce `grants` for each one. An unexpected diagnostic or a failed
equality stops the comparison. This tests forwarding on a single
interface. The [conformance cases](../../conformance/generics/) also
exercise implementation selection and concrete arguments.
