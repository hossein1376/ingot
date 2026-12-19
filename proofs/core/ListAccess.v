(* A read observes the value without transferring its linear fields.
   An in-place update can change payload data but must keep every
   ownership and loan field attached to the same element. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListLoans ListReceiver ListIssue ListEnd ListBorrow.
Import ListNotations.
Open Scope nat_scope.

Definition read_ref {A} b h (l : vector A) i :=
  match locate b h i with
  | Some (_,j) => match nth_error (entries l) j with Some v => v | None => None end
  | None => None
  end.

Theorem read_ref_exact {A} (describe : A -> aggregate bundle) w f l xs b h i m j :
  list_rep describe w f l xs -> receiver_ok l b -> locate b h i = Some (m,j) ->
  j < length xs /\ read_ref b h l i = nth_error xs j /\
  match storage_ref l with
  | Some a => (0 < buffer_address a <= slot_address f a j /\
       slot_address f a j + stride f <= buffer_address a + byte_size f (room_for l) <= Bytes.limit /\
       slot_address f a j mod alignment f = 0)%Z
  | None => stride f = 0%Z
  end.
Proof.
  intros [G V [_ [S _] _]] T H.
  pose proof (locate_live _ _ _ _ _ _ T H) as J. rewrite (length_exact _ _ _ _ V) in J.
  split; [exact J|]. split.
  - unfold read_ref. rewrite H.
    destruct (nth_error xs j) as [x|] eqn:E.
    + now rewrite (live_entry _ _ _ _ _ _ V E).
    + apply nth_error_None in E. lia.
  - destruct V as [_ N _ _ R]. destruct (storage_ref l) as [a|].
    + exact (slot_in_block _ _ _ _ j G S R ltac:(lia)).
    + unfold buffer_live, byte_size in R. nia.
Qed.

Theorem read_ref_denied {A} b h (l : vector A) i :
  resolve b h = None \/
  (exists m q, resolve b h = Some (m,q) /\ (i < 0 \/ Z.of_nat (slot_count q) <= i)%Z) ->
  read_ref b h l i = None.
Proof.
  unfold read_ref, locate. intros [H|(m & q & H & Bad)]; rewrite H; [reflexivity|].
  destruct (index_inside _ _) eqn:E; [|reflexivity]. apply index_inside_spec in E. lia.
Qed.

(* The typed update is independent of the ghost logical sequence. *)
Fixpoint modify_at {A} n (change : A -> A) xs :=
  match n,xs with
  | _,[] => []
  | 0,x::tail => change x::tail
  | S i,x::tail => x::modify_at i change tail
  end.

Lemma modify_nth {A} (change : A -> A) xs i j :
  nth_error (modify_at i change xs) j =
    if i =? j then option_map change (nth_error xs j) else nth_error xs j.
Proof.
  revert xs j. induction i; intros [|x xs] [|j]; try reflexivity; cbn; auto.
  now destruct (i =? j).
Qed.

Lemma modify_length {A} (change : A -> A) xs i :
  length (modify_at i change xs) = length xs.
Proof. revert xs. induction i; intros [|x xs]; cbn; auto. Qed.

Lemma modify_image {A} (change : A -> A) xs i cap :
  i < length xs ->
  modify_at i (option_map change) (slot_image xs cap) = slot_image (modify_at i change xs) cap.
Proof.
  unfold slot_image. rewrite modify_length. generalize (repeat (@None A) (cap - length xs)).
  intros pad. revert xs. induction i; intros [|x xs] H; try reflexivity; try (cbn in H; lia).
  cbn [modify_at map app]. rewrite IHi by (cbn in H; lia). reflexivity.
Qed.

Record payload_update {A} (describe : A -> aggregate bundle) := PayloadUpdate {
  change : A -> A;
  same_fields : forall x, describe (change x) = describe x
}.
Arguments change {A describe}.
Arguments same_fields {A describe}.

Section Mutation.
Context {A : Type} {describe : A -> aggregate bundle}.
Implicit Types (l : vector A) (edit : payload_update describe).

Definition update_slot l j edit :=
  Vector (storage_ref l) (used l) (room_for l)
    (modify_at j (option_map (change edit)) (entries l)).

Definition write_ref b h l i edit :=
  match locate b h i with
  | Some (Exclusive,j) => Some (update_slot l j edit)
  | _ => None
  end.

Lemma update_fields edit xs i :
  map describe (modify_at i (change edit) xs) = map describe xs.
Proof.
  revert xs. induction i; intros [|x xs]; cbn; try reflexivity.
  - now rewrite same_fields.
  - now rewrite IHi.
Qed.

Theorem update_rep w f l xs j edit :
  list_rep describe w f l xs -> j < used l ->
  list_rep describe w f (update_slot l j edit) (modify_at j (change edit) xs) /\
  item_claims describe (modify_at j (change edit) xs) = item_claims describe xs.
Proof.
  intros [G [L N C E B] [F V D]] J.
  assert (K : item_claims describe (modify_at j (change edit) xs) = item_claims describe xs).
  { unfold item_claims. rewrite !flat_map_concat_map.
    now rewrite <- (map_map describe inventory_of _), update_fields, map_map. }
  split; [|exact K]. constructor; [exact G| |].
  - constructor; cbn [update_slot used storage_ref room_for entries];
      try rewrite modify_length; try assumption.
    rewrite E. apply modify_image. lia.
  - constructor; [|now rewrite K|now rewrite K].
    rewrite <- (Forall_map describe (fun a => whole a = true)), update_fields, Forall_map. exact F.
Qed.

Theorem write_ref_spec b h l i edit y :
  write_ref b h l i edit = Some y <->
  exists q, resolve b h = Some (Exclusive,q) /\
    (0 <= i < Z.of_nat (slot_count q))%Z /\ y = update_slot l (first_slot q + Z.to_nat i) edit.
Proof.
  unfold write_ref. split.
  - destruct (locate _ _ _) as [[[|] j]|] eqn:H; try discriminate.
    apply locate_spec in H as (q & R & B & ->). intro E. injection E as <-. exists q. auto.
  - intros (q & R & B & ->).
    rewrite (proj2 (locate_spec _ _ i Exclusive (first_slot q + Z.to_nat i))
       (ex_intro _ q (conj R (conj B eq_refl)))). reflexivity.
Qed.

Theorem write_ref_sound b h l i edit y w f xs :
  receiver_ok l b -> list_rep describe w f l xs -> write_ref b h l i edit = Some y ->
  exists j x,
    locate b h i = Some (Exclusive,j) /\ nth_error xs j = Some x /\
    read_ref b h y i = Some (change edit x) /\
    (forall k, k <> j -> nth_error (entries y) k = nth_error (entries l) k) /\
    receiver_ok y b /\ list_rep describe w f y (modify_at j (change edit) xs) /\
    item_claims describe (modify_at j (change edit) xs) = item_claims describe xs.
Proof.
  intros T R. unfold write_ref. destruct (locate _ _ _) as [[[|] j]|] eqn:J; try discriminate.
  intro H. injection H as <-. pose proof (locate_live _ _ _ _ _ _ T J) as L.
  assert (I : nth_error xs j <> None).
  { apply nth_error_Some. now rewrite <- (length_exact _ _ _ _ (array_rep _ _ _ _ _ R)). }
  destruct (nth_error xs j) as [x|] eqn:E; [|contradiction].
  exists j,x. split; [reflexivity|]. split; [exact E|]. split.
  - unfold read_ref. rewrite J. cbn [update_slot entries].
    rewrite modify_nth, Nat.eqb_refl, (live_entry _ _ _ _ _ _ (array_rep _ _ _ _ _ R) E).
    reflexivity.
  - split.
    + intros k K. cbn [update_slot entries].
      rewrite modify_nth, (proj2 (Nat.eqb_neq j k) ltac:(congruence)). reflexivity.
    + split; [destruct T; now constructor|exact (update_rep _ _ _ _ _ _ R L)].
Qed.
End Mutation.

Section Conflicts.
Context {A : Type} {describe : A -> aggregate bundle}.
Implicit Types (l : vector A) (edit : payload_update describe).

Lemma unresolved_access b h l i edit :
  resolve b h = None -> read_ref b h l i = None /\ write_ref b h l i edit = None.
Proof. intro E. unfold read_ref, write_ref, locate. now rewrite E. Qed.

Theorem shared_no_write b h l q r i edit :
  receiver_ok l b -> resolve b h = Some (Shared,q) -> write_ref b r l i edit = None.
Proof.
  intros V R. destruct (write_ref _ _ _ _ _) eqn:E; [|reflexivity].
  apply write_ref_spec in E as (p & S & _).
  pose proof (exclusive_unique _ _ _ _ _ _ _ V S R). subst r. congruence.
Qed.

Theorem exclusive_no_other b h l q r i edit :
  receiver_ok l b -> resolve b h = Some (Exclusive,q) -> r <> h ->
  read_ref b r l i = None /\ write_ref b r l i edit = None.
Proof.
  intros V R N. apply unresolved_access. destruct (resolve b r) as [[m p]|] eqn:S; [|reflexivity].
  exfalso. apply N. symmetry. exact (exclusive_unique _ _ _ _ _ _ _ V R S).
Qed.
End Conflicts.

Theorem foreign_denied {A} {describe : A -> aggregate bundle} b h l i (edit : payload_update describe) :
  self_id b <> list_id h ->
  resolve b h = None /\ end_ref b h = None /\
  read_ref b h l i = None /\ write_ref b h l i edit = None.
Proof.
  intro N. apply Nat.eqb_neq in N.
  assert (R : resolve b h = None) by (unfold resolve; now rewrite N).
  split; [exact R|]. split; [unfold end_ref; now rewrite N|now apply unresolved_access].
Qed.
