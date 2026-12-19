(* The checked methods use signed indices. A trap is distinct from
   getting stuck on an invalid typed slot. Pop cannot trap. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import AggregatePlaces AggregateMemory ListSlots ListGrowth ListPush ListTakeSlots.
Import ListNotations.
Open Scope nat_scope.

Inductive take_result (A : Type) :=
| Taken (value : A) (remaining_list : vector A)
| EmptyPop (original : vector A)
| IndexTrap (index : Z) (size : nat).
Arguments Taken {A}.
Arguments EmptyPop {A}.
Arguments IndexTrap {A}.

Section Removal.
Context {A : Type}.
Implicit Types (l y : vector A) (xs pre post ys : list A) (x : A).

Definition take_at how l i :=
  let last := Nat.pred (used l) in
  match take_slot (close_gap how (last - i)) i (entries l) with
  | Some (x,out) => Some (Taken x (Vector (storage_ref l) last (room_for l) out))
  | None => None
  end.

Definition pop l :=
  match used l with
  | 0 => Some (EmptyPop l)
  | S n => take_at ShiftDown l n
  end.

Definition checked_take how l (i : Z) :=
  if ((0 <=? i) && (i <? Z.of_nat (used l)))%Z
  then take_at how l (Z.to_nat i)
  else Some (IndexTrap i (used l)).
Definition list_remove := checked_take ShiftDown.
Definition swap_remove := checked_take SwapLast.

Lemma take_represents how w f l pre x post :
  represents w f l (pre ++ x::post) ->
  exists y, take_at how l (length pre) = Some (Taken x y) /\
    storage_ref y = storage_ref l /\ room_for y = room_for l /\
    represents w f y (pre ++ survivors how post).
Proof.
  intros [L N C E B]. unfold take_at.
  assert (D : Nat.pred (used l) - length pre = length post).
  { rewrite L, length_app. cbn. lia. }
  rewrite D, E, (take_slot_exact how pre x post _ N).
  pose proof (Permutation_length (survivors_perm how post)).
  eexists. split; [reflexivity|]. split; [reflexivity|]. split; [reflexivity|].
  rewrite length_app in L,N. cbn [length] in L,N.
  constructor; cbn [used room_for entries storage_ref]; try assumption; try reflexivity;
    rewrite length_app; lia.
Qed.

Variable describe : A -> aggregate bundle.

Lemma permute_items w p xs ys :
  items_ready describe w p xs -> Permutation xs ys -> items_ready describe w p ys.
Proof.
  intros [Whole Live Sep] P.
  assert (Q : Permutation (item_claims describe xs) (item_claims describe ys))
    by (now apply Permutation_flat_map).
  constructor.
  - exact (Permutation_Forall P Whole).
  - exact (claims_permutation _ _ _ Live Q).
  - intros k I. apply Sep. exact (Permutation_in _ (Permutation_map origin_of (Permutation_sym Q)) I).
Qed.

(* The same world occurs on both sides. The returned item and survivors
   satisfy precisely the joint precondition for another push. *)
Record removal_post w f l xs x y ys : Prop := {
  same_reservation : storage_ref y = storage_ref l;
  same_capacity : room_for y = room_for l;
  removal_partition : Permutation xs (ys ++ [x]);
  remaining_valid : list_rep describe w f y ys;
  joint_return : push_input describe w f y ys x
}.

Theorem take_at_sound how w f l pre x post :
  list_rep describe w f l (pre ++ x::post) ->
  exists y, take_at how l (length pre) = Some (Taken x y) /\
    removal_post w f l (pre ++ x::post) x y (pre ++ survivors how post).
Proof.
  intros [G V I]. destruct (take_represents how _ _ _ _ _ _ V) as (y & Run & Ref & C & R).
  pose proof (take_partition how pre x post) as P.
  pose proof (permute_items _ _ _ _ I P) as Ready. rewrite <- Ref in Ready.
  exists y. split; [exact Run|]. constructor; try assumption.
  - constructor; [exact G|exact R|exact (proj1 (items_split _ _ _ _ _ Ready))].
  - exact (conj G (conj R Ready)).
Qed.

Theorem pop_empty w f l :
  list_rep describe w f l [] -> pop l = Some (EmptyPop l).
Proof. intros [_ [L _ _ _ _] _]. unfold pop. now rewrite L. Qed.

Theorem pop_sound w f l pre x :
  list_rep describe w f l (pre ++ [x]) ->
  exists y, pop l = Some (Taken x y) /\ removal_post w f l (pre ++ [x]) x y pre.
Proof.
  intro V. pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ V)) as L.
  rewrite length_app, Nat.add_1_r in L. unfold pop. rewrite L.
  destruct (take_at_sound ShiftDown w f l pre x [] V) as (y & Run & H).
  cbn [survivors] in H. rewrite app_nil_r in H. now exists y.
Qed.

Theorem bad_index how w f l xs i :
  list_rep describe w f l xs -> (i < 0 \/ Z.of_nat (length xs) <= i)%Z ->
  checked_take how l i = Some (IndexTrap i (length xs)).
Proof.
  intros [_ [L _ _ _ _] _] Bad. unfold checked_take. rewrite L.
  destruct (_ && _) eqn:C; [|reflexivity].
  rewrite andb_true_iff, Z.leb_le, Z.ltb_lt in C. lia.
Qed.

Theorem indexed_removal_sound how w f l xs i :
  list_rep describe w f l xs -> (0 <= i < Z.of_nat (length xs))%Z ->
  exists pre x post y, xs = pre ++ x::post /\ length pre = Z.to_nat i /\
    checked_take how l i = Some (Taken x y) /\
    removal_post w f l xs x y (pre ++ survivors how post).
Proof.
  intros V I. pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ V)) as L.
  assert (B : nth_error xs (Z.to_nat i) <> None) by (apply nth_error_Some; lia).
  destruct (nth_error _ _) as [x|] eqn:E; [|contradiction].
  destruct (nth_error_split _ _ E) as (pre & post & -> & J).
  destruct (take_at_sound how _ _ _ _ _ _ V) as (y & Run & R).
  exists pre,x,post,y. split; [reflexivity|]. split; [exact J|]. split; [|exact R].
  unfold checked_take. destruct (_ && _) eqn:C.
  - now rewrite <- J.
  - rewrite andb_false_iff, Z.leb_gt, Z.ltb_ge in C. lia.
Qed.

Lemma checked_take_at how w f l pre x post :
  list_rep describe w f l (pre ++ x::post) ->
  exists y, checked_take how l (Z.of_nat (length pre)) = Some (Taken x y) /\
    removal_post w f l (pre ++ x::post) x y (pre ++ survivors how post).
Proof.
  intro V. destruct (take_at_sound how _ _ _ _ _ _ V) as (y & E & R).
  exists y. split; [|exact R].
  unfold checked_take. rewrite Nat2Z.id.
  destruct (_ && _) eqn:C; [exact E|]. rewrite andb_false_iff, Z.leb_gt, Z.ltb_ge in C.
  destruct V as [_ [L _ _ _ _] _]. rewrite length_app in L. cbn in L. lia.
Qed.

Theorem remove_sound w f l pre x post :
  list_rep describe w f l (pre ++ x::post) ->
  exists y, list_remove l (Z.of_nat (length pre)) = Some (Taken x y) /\
    removal_post w f l (pre ++ x::post) x y (pre ++ post).
Proof. exact (checked_take_at ShiftDown _ _ _ _ _ _). Qed.

Theorem swap_remove_sound w f l pre x post :
  list_rep describe w f l (pre ++ x::post) ->
  exists y, swap_remove l (Z.of_nat (length pre)) = Some (Taken x y) /\
    removal_post w f l (pre ++ x::post) x y (pre ++ survivors SwapLast post).
Proof. exact (checked_take_at SwapLast _ _ _ _ _ _). Qed.
End Removal.
