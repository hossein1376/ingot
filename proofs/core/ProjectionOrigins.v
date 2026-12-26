(* Type-parameter flow at a call, 02-memory sections 13.3-4. *)
From Stdlib Require Import List Bool.
Require Import Loans Mutation Machine CoreValues JoinFacts Projection.
Import ListNotations.
Open Scope nat_scope.

(* Only the current substitution and caller bounds are visible at this
   call site. An unresolved subject cannot justify dropping origins. *)
Definition closed_at s (owned : key -> bool) k :=
  match subst s k with
  | Some (Known t) => has t Owned
  | Some (Open j) => owned j
  | None => false
  end.

Definition borrow_free path k :=
  match path with
  | Concrete s => closed_at s (fun _ => false) k
  | Via s h _ => closed_at s (fun j => allows h j Owned) k
  end.

Theorem may_borrow path g k t :
  accepts g path = true -> resolve path k = Some t -> has t Owned = false ->
  borrow_free path k = false.
Proof.
  destruct path as [s|s h tail]; cbn [accepts resolve borrow_free]; unfold closed_at.
  - destruct (subst s k) as [[f|j]|]; congruence.
  - rewrite andb_true_iff. intros [_ A] R V.
    destruct (subst s k) as [[f|j]|]; try congruence.
    destruct (allows h j Owned) eqn:E; [|reflexivity].
    destruct (substitution_sound _ _ _ _ A E) as [_ [u [B T]]]. congruence.
Qed.

(* One type parameter at a time. A mention pairs the optional associated
   declaration with the argument's outside or inner+ contribution.
   A result-only occurrence contributes an empty list. *)
Definition mention := (option nat * list origin)%type.
Definition flow path root (ms : list mention) :=
  if borrow_free path (Key root None) &&
     forallb (fun m => borrow_free path (Key root (fst m))) ms
  then [] else flat_map snd ms.

Theorem retained path g root d t ms part :
  accepts g path = true -> resolve path (Key root d) = Some t -> has t Owned = false ->
  In (d,part) ms -> flow path root ms = flat_map snd ms.
Proof.
  intros A R V I. unfold flow.
  destruct (_ && _) eqn:E.
  - apply andb_true_iff in E as [_ F]. rewrite forallb_forall in F.
    specialize (F _ I). cbn [fst] in F. rewrite (may_borrow _ _ _ _ A R V) in F. discriminate.
  - reflexivity.
Qed.

(* At a by-value projected argument, every non-owner tag on the actual
   handle's loan chain reaches the union used by the result or store. *)
Theorem projected_handle path g root d t ms D G w r x j a u :
  accepts g path = true -> resolve path (Key root (Some d)) = Some t ->
  has t Owned = false -> In (Some d,origin_set G x) ms ->
  models D G w r -> all_init (G x) = true -> r x = Some (Handle j a u) ->
  exists i c l, slot D i = j /\ addr D i = a /\ slots w j = Some c /\
    get (ledger c) u = Some l /\
    forall id, In id (tag l :: ancestors l) -> id <> 0 ->
      In (i,id) (flow path root ms).
Proof.
  intros A R V I M B H.
  destruct (actual_origins _ _ _ _ _ _ _ _ M B H) as (i & c & l & J & L & C & U & O).
  exists i,c,l. repeat split; try assumption.
  intros id T N. rewrite (retained _ _ _ _ _ _ _ A R V I).
  apply in_flat_map. exists (Some d,origin_set G x). split; [exact I|exact (O _ T N)].
Qed.

(* WithoutBorrow.Value = &i64. The old owner-only test would erase
   the local loan (0,1) even though the item is a Copy view. *)
Example identity_escape :
  let path := Concrete (Controls.bind 1
    (Controls.source_type (Known (Other true true false true true)))) in
  let arg : list mention := [(Some 7, [(0,1)])] in
  accepts (Controls.local 1 [(Controls.item 1, Copy)]) path = true /\
  borrow_free path (Key 1 None) = true /\
  borrow_free path (Controls.item 1) = false /\
  flow path 1 arg = [(0,1)] /\
  flow Controls.concrete 1 arg = [].
Proof. repeat split. Qed.
