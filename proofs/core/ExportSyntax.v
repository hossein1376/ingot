(* Data only. The sole nominal type and ordinal are scoped to the interface. *)
From Stdlib Require Import ZArith List String.
Import ListNotations.

Inductive ty := Word | Flag | View | ErrorTy.
Inductive kind := Param | Temp.
Inductive arg := Copy (l : nat) | Int (z : Z) | BoolLit (b : bool).
Inductive rhs :=
| Use (x : arg) | Less (x y : arg) | AtLeast (x y : arg)
| Len (s : nat) | MakeOutside | Indexed (s : nat) (x : arg).
Inductive op :=
| Start (l : nat) | End (l : nat) | Assign (l : nat) (r : rhs)
| Bounds (s : nat) (x : arg)
| Jump (b : nat) | Cond (x : arg) (yes no : nat)
| Success (x : arg) (cleanup : nat) | Failure (x : arg) (cleanup : nat).

Definition site := (nat * nat)%type.
Definition rows := list (nat * op).
Record signature := Signature {
  owner : string; params : list (nat * ty); result : ty;
  error_name : string; outside_tag : nat (* payload-free outside, u8 *)
}.
Record graph := Graph {
  interface : signature; entry : nat;
  locals : list (kind * ty); blocks : list rows
}.

Inductive decision := Removed | Retained.
Record claim := Claim {
  check_site : site; check_op : op; load_site : site; action : decision
}.
(* Fingerprints and source coordinates are never consulted by execution. *)
Record mapping := Mapping {
  source : string; source_hash : string; declaration : site;
  local_spans : list (option string * site * site);
  site_spans : list (list (site * option site))
}.
Record metadata := Metadata {
  target : string; phase : string; requested : string; premises : list string;
  before_hash : string; after_hash : string; locations : mapping
}.
