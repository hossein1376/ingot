(* The list and the caller partition the original values. This also
   counts occurrences that carry no allocation or loan at all. *)
From Stdlib Require Import List ZArith Sorting.Permutation.
Require Import Storage Machine LinearExit Receipts Funding CallFrames
  LoanContracts LoanParents AggregatePlaces AggregateMemory AggregateExit
  ListLayout ListGrowth ListPush ListOwnership ListLoans ListRemoval.
Import ListNotations.
Open Scope nat_scope.

Definition exact_ids (before after : list alloc_id) :=
  forall k, count_occ Nat.eq_dec after k =
    if in_dec Nat.eq_dec k before then 1 else 0.

Lemma unique_partition before after :
  Permutation before after -> NoDup after -> exact_ids before after.
Proof.
  intros P N k. destruct (in_dec _ _ _) as [I|I].
  - apply (proj1 (NoDup_count_occ' _ _) N). exact (Permutation_in _ P I).
  - apply (proj1 (count_occ_not_In _ _ _)). intro J.
    exact (I (Permutation_in _ (Permutation_sym P) J)).
Qed.

Section Transfer.
Context {A : Type} (describe : A -> aggregate bundle).
Implicit Types (l y : vector A) (xs ys : list A) (x : A).

Theorem removal_multiplicity w f l xs x y ys
    (eq_dec : forall a b : A, {a = b} + {a <> b}) :
  removal_post describe w f l xs x y ys ->
  forall z, count_occ eq_dec xs z = count_occ eq_dec ys z + count_occ eq_dec [x] z.
Proof.
  intros [_ _ P _ _] z. rewrite <- count_occ_app.
  exact (proj1 (Permutation_count_occ eq_dec _ _) P z).
Qed.

Theorem removal_exactly_once w f l xs x y ys :
  removal_post describe w f l xs x y ys ->
  exact_ids (list_origins describe l xs)
    (list_origins describe y ys ++ origins_of (inventory_of (describe x))).
Proof.
  intros [Ref _ P _ [_ [_ Ready]]].
  pose proof (list_origins_unique _ _ _ _ Ready) as N.
  unfold list_origins in *. unfold origins_of in N. rewrite claims_snoc, map_app, app_assoc in N.
  apply unique_partition; [|exact N]. rewrite <- app_assoc, Ref. apply Permutation_app_head.
  unfold origins_of. rewrite <- map_app, <- claims_snoc. apply Permutation_map, Permutation_flat_map.
  exact P.
Qed.

Theorem removal_funded w f l xs x y ys :
  removal_post describe w f l xs x y ys ->
  funded w w [] (buffer_ids (storage_ref l) ++ word_ids (item_claims describe xs))
    (buffer_ids (storage_ref y) ++ word_ids (item_claims describe ys) ++
      word_ids (inventory_of (describe x))).
Proof.
  intros [Ref _ P _ _]. apply no_creation; [reflexivity|].
  constructor; [apply unchanged|intros t T j []|]. cbn [app]. rewrite Ref.
  apply Permutation_app_head. unfold word_ids. rewrite <- flat_map_app, <- claims_snoc.
  now apply Permutation_flat_map, Permutation_flat_map.
Qed.

Theorem removed_independent w f l xs x y ys :
  removal_post describe w f l xs x y ys ->
  valid_aggregate w (describe x) /\
  (forall k, In k (origins_of (inventory_of (describe x))) ->
    ~ In k (list_origins describe y ys)) /\
  exists t, cleanup_fields w (inventory_of (describe x)) = Some t /\
    cleaned w t (inventory_of (describe x)) /\ list_rep describe t f y ys /\
    forall k, In k (list_origins describe y ys) -> slots t k = slots w k.
Proof.
  intros [_ _ _ _ Joint]. destruct (separate_last _ _ _ _ _ (proj2 (proj2 Joint))) as [V D].
  split; [exact V|]. split; [exact D|]. exact (cleanup_separate _ _ _ _ _ _ Joint).
Qed.

(* The original loan survives in exactly one of the two outputs.
   In the retained case the actual slot contains its complete value. *)
Theorem removal_loan w f l xs x y ys holder v :
  removal_post describe w f l xs x y ys ->
  In (HoldView v) (item_claims describe xs) ->
  current_view w v /\
  (forall u a, perform w (source_id v) u (Free a) = None) /\
  ((In (HoldView v) (inventory_of (describe x)) /\
    ~ In (source_id v) (list_origins describe y ys) /\ fulfills w w v ReturnLoan) \/
   (~ In (source_id v) (origins_of (inventory_of (describe x))) /\
    fulfills w w v (Retain holder) /\
    exists j z, nth_error (entries y) j = Some (Some z) /\
      In (HoldView v) (inventory_of (describe z)))).
Proof.
  intros [_ _ P [_ V _] [_ [_ Ready]]] I.
  assert (Q : Permutation (item_claims describe xs) (item_claims describe (ys ++ [x])))
    by (now apply Permutation_flat_map).
  apply (Permutation_in _ Q) in I.
  destruct (items_live _ _ _ _ Ready) as [S [_ L]]. rewrite Forall_forall in L.
  pose proof (L _ I) as Live. pose proof (fulfill_same w w v ReturnLoan S eq_refl eq_refl) as F.
  split; [exact Live|]. split; [exact (proj2 (escape_access _ _ v _ Live F eq_refl))|].
  pose proof (proj2 (separate_last _ _ _ _ _ Ready)) as D. rewrite claims_snoc in I.
  apply in_app_iff in I as [Keep|Give].
  - right. split.
    + intro J. apply (D _ J), in_app_iff. right. exact (in_map origin_of _ _ Keep).
    + split; [exact (fulfill_same w w v (Retain holder) S eq_refl eq_refl)|].
      apply in_flat_map in Keep as (z & Z & H).
      apply In_nth_error in Z as (j & E). exists j,z. exact (conj (live_entry _ _ _ _ _ _ V E) H).
  - left. exact (conj Give (conj (D _ (in_map origin_of _ _ Give)) F)).
Qed.
End Transfer.
