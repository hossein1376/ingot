(* make_room(1) and the allocator's spatial checks. Capacity is in
   elements, allocation size is in bytes. Use Z for the large bounds. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames.
Import ListNotations.
Open Scope nat_scope.

Record element_layout := Layout { stride : Z; alignment : Z }.
Definition max_bytes : Z := 2^62.
Definition good_layout f :=
  (0 <= stride f /\ 0 < alignment f /\ stride f mod alignment f = 0 /\
    alignment f <= max_bytes /\ exists k : nat, alignment f = 2 ^ Z.of_nat k)%Z.
Definition max_elems f := (max_bytes / Z.max 1 (stride f))%Z.
Definition byte_size f cap := (stride f * Z.of_nat cap)%Z.
Definition extent f cap := Z.to_nat (byte_size f cap).
Definition within_limit f cap := (Z.of_nat cap <= max_elems f)%Z.
Definition target_capacity cap := Nat.max 4 (Nat.max (2*cap) (S cap)).

(* The proposed capacity dominates both need and twice the old capacity.
   The mathematical check subsumes all three guarded source checks. *)
Definition next_capacity f n cap :=
  if n <? cap then Some cap else
  let target := target_capacity cap in
  if (Z.of_nat target <=? max_elems f)%Z then Some target else None.

Lemma capacity_bytes f cap :
  good_layout f -> within_limit f cap ->
  (0 <= byte_size f cap <= max_bytes /\ Z.of_nat cap <= max_bytes)%Z.
Proof.
  intros [S _] L. unfold within_limit, max_elems in L. unfold byte_size.
  pose proof (Z.mul_div_le max_bytes (Z.max 1 (stride f)) ltac:(lia)). nia.
Qed.

Lemma target_bounds cap :
  4 <= target_capacity cap /\ 2*cap <= target_capacity cap /\ cap < target_capacity cap.
Proof. unfold target_capacity. lia. Qed.

Theorem growth_guard f cap :
  next_capacity f cap cap = None <->
  (max_elems f - Z.of_nat cap < 1 \/ max_elems f / 2 < Z.of_nat cap \/
   max_elems f < Z.of_nat (target_capacity cap))%Z.
Proof.
  unfold next_capacity. rewrite Nat.ltb_irrefl.
  destruct (target_bounds cap) as [_ [D S]].
  destruct (Z.of_nat _ <=? _)%Z eqn:C.
  - apply Z.leb_le in C. split; [discriminate|]. intros [H|[H|H]]; exfalso; try lia.
    assert (Z.of_nat cap <= max_elems f / 2)%Z by (apply Z.div_le_lower_bound; lia). lia.
  - apply Z.leb_gt in C. intuition.
Qed.

Theorem capacity_success f n cap next :
  n <= cap -> within_limit f cap -> next_capacity f n cap = Some next ->
  n < next /\ cap <= next /\ within_limit f next /\
  ((n < cap /\ next = cap) \/ (n = cap /\ next = target_capacity cap)).
Proof.
  intros N L. unfold next_capacity. destruct (n <? cap) eqn:C.
  - apply Nat.ltb_lt in C. intros E. injection E as <-. repeat split; try lia; auto.
  - apply Nat.ltb_ge in C. destruct (Z.of_nat _ <=? _)%Z eqn:T; [|discriminate].
    apply Z.leb_le in T. intro E. injection E as <-. unfold within_limit.
    destruct (target_bounds cap) as [_ [_ B]]. repeat split; lia.
Qed.

Record backing := Backing { buffer_id : alloc_id; buffer_address : Z }.
Definition buffer_ids (p : option backing) :=
  match p with Some b => [buffer_id b] | None => [] end.
Definition buffer_live w f cap p :=
  match p with
  | None => byte_size f cap = 0%Z
  | Some b => (0 < byte_size f cap)%Z /\
      (buffer_address b mod alignment f = 0)%Z /\
      slots w (buffer_id b) = Some (blank (buffer_address b) (extent f cap))
  end.

Definition clear_range w (a : Z) n k :=
  match slots w k with
  | None => true
  | Some c => ((a + Z.of_nat n <=? start (expose c)) || (finish (expose c) <=? a))%Z
  end.
Definition fits_buffer w f a cap :=
  let n := extent f cap in
  (0 <? a)%Z && (0 <? n) && (a + Z.of_nat n <=? limit)%Z &&
  (a mod alignment f =? 0)%Z && forallb (clear_range w a n) (seq 0 (fresh w)).

Lemma fits_buffer_spec w f a cap :
  safe w ->
  (fits_buffer w f a cap = true <-> space w a (extent f cap) /\ (a mod alignment f = 0)%Z).
Proof.
  intros [V _]. unfold fits_buffer, space.
  rewrite !andb_true_iff, Z.ltb_lt, Nat.ltb_lt, Z.leb_le, Z.eqb_eq, forallb_forall.
  assert (H : finish (expose (blank a (extent f cap))) = (a + Z.of_nat (extent f cap))%Z).
  { unfold finish. cbn [blank expose start storage cells]. now rewrite repeat_length. }
  split.
  - intros [[[[P N] B] A] C]. split; [|exact A]. repeat split; try assumption.
    intros k c E. specialize (C k ltac:(apply in_seq; pose proof (proj1 (V _ _ E)); lia)).
    unfold clear_range in C. rewrite E, orb_true_iff, !Z.leb_le in C.
    unfold disjoint. rewrite H. exact C.
  - intros [[P [N [B C]]] A]. split; [tauto|]. intros k I.
    unfold clear_range. destruct (slots w k) as [c|] eqn:K; [|reflexivity].
    specialize (C _ _ K). unfold disjoint in C. rewrite H in C.
    rewrite orb_true_iff, !Z.leb_le. exact C.
Qed.

Definition slot_address f b i := (buffer_address b + byte_size f i)%Z.

Theorem slot_in_block w f cap b i :
  good_layout f -> safe w -> buffer_live w f cap (Some b) -> i < cap ->
  (0 < buffer_address b <= slot_address f b i /\
   slot_address f b i + stride f <= buffer_address b + byte_size f cap <= limit /\
   slot_address f b i mod alignment f = 0)%Z.
Proof.
  intros [S [A [M _]]] [V _] [P [B K]] I.
  destruct (V _ _ K) as [_ [L [H _]]].
  unfold top, finish in H. cbn [blank base expose start storage cells] in L,H.
  rewrite repeat_length in H. unfold extent in H. rewrite Z2Nat.id in H by lia.
  unfold slot_address, byte_size in *. split; [split; nia|]. split; [split; nia|].
  rewrite Z.add_mod, B, Z.mul_mod, M by lia. now rewrite Z.mul_0_l, Z.add_0_l, !Z.mod_0_l by lia.
Qed.
