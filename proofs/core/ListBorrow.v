(* Public methods return only a receiver ID and a tag. The receiver's
   table fixes the extent and permissions associated with that tag. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListLoans ListReceiver ListIssue ListEnd.
Import ListNotations.
Open Scope nat_scope.

Inductive list_method :=
| Get (i : Z) | GetMut (i : Z) | Items | ItemsMut.
Definition method_mode op :=
  match op with Get _ | Items => Shared | GetMut _ | ItemsMut => Exclusive end.
Definition subscript op :=
  match op with Get i | GetMut i => Some i | Items | ItemsMut => None end.

Definition index_inside (i : Z) n := ((0 <=? i) && (i <? Z.of_nat n))%Z.
Lemma index_inside_spec i n :
  index_inside i n = true <-> (0 <= i < Z.of_nat n)%Z.
Proof. unfold index_inside. now rewrite andb_true_iff, Z.leb_le, Z.ltb_lt. Qed.

Inductive borrow_answer :=
| BorrowedRef (next : receiver_state) (h : list_ref)
| BorrowTrap (index : Z) (size : nat).

Section Methods.
Context {A : Type}.
Implicit Types (l : vector A).

Definition method_window l op :=
  match subscript op with
  | Some i => Window (storage_ref l) (Z.to_nat i) 1
  | None => Window (storage_ref l) 0 (used l)
  end.
Definition method_valid l op :=
  match subscript op with
  | Some i => (0 <= i < Z.of_nat (used l))%Z
  | None => True
  end.

(* Check receiver eligibility first. A bounds trap publishes neither
   the candidate loan nor a successor table. *)
Definition borrow_list b l op :=
  match issue_ref b (method_mode op) (method_window l op) with
  | None => None
  | Some c =>
      match subscript op with
      | Some i => if index_inside i (used l) then Some (BorrowedRef c (next_ref b))
                  else Some (BorrowTrap i (used l))
      | None => Some (BorrowedRef c (next_ref b))
      end
  end.

Theorem method_allowed b l op :
  receiver_ok l b ->
  ((exists a, borrow_list b l op = Some a) <-> compatible_request b (method_mode op)).
Proof.
  intro V. rewrite <- (issue_iff _ _ _ (method_window l op) V).
  unfold borrow_list. destruct (issue_ref _ _ _).
  - split; [intros; eauto|]. intros. destruct (subscript op) as [i|];
      try destruct (index_inside _ _); eauto.
  - split; intros [? H]; discriminate.
Qed.

Theorem shared_only b l op h m q :
  receiver_ok l b -> resolve b h = Some (m,q) ->
  (exists a, borrow_list b l op = Some a) <-> m = Shared /\ method_mode op = Shared.
Proof.
  intros V R. rewrite (method_allowed _ _ _ V). split; [intro H; exact (H _ _ _ R)|].
  intros [-> M] r [|] p G; [auto|].
  pose proof (exclusive_unique _ _ _ _ _ _ _ V G R). subst r. congruence.
Qed.

Theorem method_issues b l op :
  receiver_ok l b -> compatible_request b (method_mode op) -> method_valid l op ->
  exists c, borrow_list b l op = Some (BorrowedRef c (next_ref b)).
Proof.
  intros V Allowed Valid.
  destruct (proj2 (issue_iff l b _ (method_window l op) V) Allowed) as [c E].
  exists c. unfold borrow_list. rewrite E. unfold method_valid in Valid.
  destruct (subscript op); [now rewrite (proj2 (index_inside_spec _ _) Valid)|reflexivity].
Qed.

Theorem method_traps b l op i :
  receiver_ok l b -> compatible_request b (method_mode op) -> subscript op = Some i ->
  (i < 0 \/ Z.of_nat (used l) <= i)%Z -> borrow_list b l op = Some (BorrowTrap i (used l)).
Proof.
  intros V Allowed J Bad.
  destruct (proj2 (issue_iff l b _ (method_window l op) V) Allowed) as [c E].
  unfold borrow_list. rewrite E,J. destruct (index_inside _ _) eqn:B; [|reflexivity].
  apply index_inside_spec in B. lia.
Qed.

Lemma borrow_inv b l op c h :
  borrow_list b l op = Some (BorrowedRef c h) ->
  h = next_ref b /\ issue_ref b (method_mode op) (method_window l op) = Some c /\
  in_list l (method_window l op) /\ method_valid l op.
Proof.
  unfold borrow_list. destruct (issue_ref _ _ _) as [d|] eqn:E; [|discriminate].
  destruct (subscript op) as [i|] eqn:I.
  - destruct (index_inside _ _) eqn:J; [|discriminate]. apply index_inside_spec in J.
    intro H. injection H as <- <-. split; [reflexivity|]. split; [reflexivity|].
    unfold method_window, method_valid, in_list. rewrite I. cbn [origin_block first_slot slot_count].
    repeat split; try reflexivity; lia.
  - intro H. injection H as <- <-. split; [reflexivity|]. split; [reflexivity|].
    unfold method_window, method_valid, in_list. rewrite I. auto.
Qed.

Theorem borrow_sound b l op c h :
  receiver_ok l b -> borrow_list b l op = Some (BorrowedRef c h) ->
  receiver_ok l c /\ resolve c h = Some (method_mode op,method_window l op) /\
  (forall r k p, resolve b r = Some (k,p) -> resolve c r = Some (k,p)) /\
  resolve b h = None.
Proof.
  intros V E. destruct (borrow_inv _ _ _ _ _ E) as (-> & D & Q & _).
  exact (issue_sound _ _ _ _ _ V Q D).
Qed.
End Methods.

(* Offsets are relative to the returned projection. An element handle
   permits only offset zero. The whole-list slice stops at len. *)
Definition locate b h (i : Z) :=
  match resolve b h with
  | Some (m,q) =>
      if index_inside i (slot_count q) then Some (m,first_slot q + Z.to_nat i) else None
  | None => None
  end.

Lemma locate_spec b h i m j :
  locate b h i = Some (m,j) <->
  exists q, resolve b h = Some (m,q) /\ (0 <= i < Z.of_nat (slot_count q))%Z /\
            j = first_slot q + Z.to_nat i.
Proof.
  unfold locate. destruct (resolve b h) as [[k q]|] eqn:R.
  - destruct (index_inside _ _) eqn:I.
    + apply index_inside_spec in I. split.
      * intro E. injection E as <- <-. exists q. auto.
      * intros (p & E & _ & ->). now injection E as <- <-.
    + split; [discriminate|]. intros (p & E & B & _). injection E as <- <-.
      rewrite (proj2 (index_inside_spec _ _) B) in I. discriminate.
  - split; [discriminate|intros (? & E & _); discriminate].
Qed.

Lemma locate_live {A} (l : vector A) b h i m j :
  receiver_ok l b -> locate b h i = Some (m,j) -> j < used l.
Proof.
  intros V H. apply locate_spec in H as (q & R & I & ->).
  destruct (resolved_window _ _ _ _ _ V R) as [[_ B] _]. lia.
Qed.
