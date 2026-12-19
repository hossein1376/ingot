(* Composition with the existing aggregate invariant and allocation
   ledger. A loan source is never charged as a freed resource. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames
  LoanContracts LoanBodies LoanParents AggregatePlaces AggregateMemory AggregateExit
  ListSlots ListLayout ListBuffer ListGrowth ListPush.
Import ListNotations.
Open Scope nat_scope.

Section Ownership.
Context {A : Type} (describe : A -> aggregate bundle).
Implicit Types (l : vector A) (xs : list A) (x : A) (r : push_result A).

Definition list_origins l xs :=
  buffer_ids (storage_ref l) ++ origins_of (item_claims describe xs).

Lemma claims_snoc xs x :
  item_claims describe (xs ++ [x]) = item_claims describe xs ++ inventory_of (describe x).
Proof.
  unfold item_claims. rewrite flat_map_app. cbn [flat_map]. now rewrite app_nil_r.
Qed.

Theorem prepare_push w f l xs x :
  list_rep describe w f l xs -> whole (describe x) = true ->
  valid_aggregate w (describe x) ->
  (forall k, In k (origins_of (inventory_of (describe x))) -> ~ In k (list_origins l xs)) ->
  push_input describe w f l xs x.
Proof.
  intros [G V [F [S [N L]] D]] H [_ [M K]] Apart.
  split; [exact G|]. split; [exact V|]. constructor.
  - apply Forall_app. split; [exact F|]. now constructor.
  - rewrite claims_snoc. split; [exact S|]. split.
    + unfold origins_of. rewrite map_app. apply NoDup_app; [exact N|exact M|].
      intros j I J. apply (Apart j J), in_app_iff. now right.
    + now apply Forall_app.
  - unfold separate_buffer, origins_of. rewrite claims_snoc, map_app. intros k I J.
    apply in_app_iff in I as [I|I]; [exact (D k I J)|].
    apply (Apart k I), in_app_iff. now left.
Qed.

Lemma list_origins_unique w l xs :
  items_ready describe w (storage_ref l) xs -> NoDup (list_origins l xs).
Proof.
  intros [_ [_ [N _]] D]. apply NoDup_app; [|exact N|].
  - destruct (storage_ref l); cbn [buffer_ids]; repeat constructor; auto.
  - intros k I J. exact (D k J I).
Qed.

Theorem push_funded offer w f l xs x r :
  push_post describe offer w f l xs x r ->
  funded w (push_world r) (retired_buffers r)
    (buffer_ids (storage_ref l) ++ word_ids (item_claims describe (xs ++ [x])))
    (buffer_ids (storage_ref (push_list r)) ++ word_ids (item_claims describe (all_items xs x r))).
Proof.
  intros [_ _ -> _ [B _ _] _]. now apply funded_frame.
Qed.

(* Count the old and new reservations alongside the element owners
   and borrowed origins. This also rules out extra obligations. *)
Theorem push_exactly_once offer w f l xs x r :
  push_input describe w f l xs x -> push_post describe offer w f l xs x r ->
  let before := list_origins l (xs ++ [x]) ++ created w (push_world r) in
  let after := retired_buffers r ++ list_origins (push_list r) (all_items xs x r) in
  forall k, count_occ Nat.eq_dec after k = if in_dec Nat.eq_dec k before then 1 else 0.
Proof.
  intros [_ [V Ready]] [_ _ Eq _ [Bill _ _] _] before after k.
  pose proof Ready as [_ [Safe [_ L]] _].
  assert (P : Permutation before after).
  { unfold before, after, list_origins. rewrite Eq.
    exact (balance _ _ _ _ _ (funded_frame _ _ _ _ _ _ Bill)). }
  assert (N : NoDup before).
  { apply NoDup_app; [exact (list_origins_unique _ _ _ Ready)|apply seq_NoDup|].
    intros j I C. unfold created in C. apply in_seq in C.
    apply in_app_iff in I as [I|I].
    - pose proof (existing_buffer _ _ _ _ Safe (reservation _ _ _ _ V) _ I). lia.
    - unfold origins_of in I. apply in_map_iff in I as (c & <- & J).
      rewrite Forall_forall in L. pose proof (claim_older _ _ (L _ J)). lia. }
  destruct (in_dec _ _ _) as [I|I].
  - apply (proj1 (NoDup_count_occ' _ _) (Permutation_NoDup P N)).
    exact (Permutation_in _ P I).
  - apply (proj1 (count_occ_not_In _ _ _)). intros J.
    exact (I (Permutation_in _ (Permutation_sym P) J)).
Qed.

(* A returned value can be separated from the surviving sequence
   after either a failed push or a successful removal. *)
Lemma separate_last w l xs x :
  items_ready describe w (storage_ref l) (xs ++ [x]) ->
  valid_aggregate w (describe x) /\
  forall k, In k (origins_of (inventory_of (describe x))) -> ~ In k (list_origins l xs).
Proof.
  intro Ready.
  pose proof (list_origins_unique _ _ _ Ready) as N.
  unfold list_origins, origins_of in N. rewrite claims_snoc, map_app, app_assoc in N.
  split; [|exact (apart _ _ N)].
  pose proof (items_live _ _ _ _ Ready) as H. rewrite claims_snoc in H.
  exact (proj2 (claims_split _ _ _ H)).
Qed.

Theorem rejected_item_separate offer w f l xs x r e y :
  push_post describe offer w f l xs x r -> alloc_fail r = Some (e,y) ->
  y = x /\ push_list r = l /\ push_world r = w /\ retired_buffers r = [] /\
  valid_aggregate w (describe y) /\
  forall k, In k (origins_of (inventory_of (describe y))) -> ~ In k (list_origins l xs).
Proof.
  intros [O _ Order Ready _ _] E. unfold outcome_spec in O. rewrite E in O.
  destruct O as [_ [-> [World [List Spent]]]].
  rewrite Order, World, List in Ready.
  split; [reflexivity|]. split; [exact List|]. split; [exact World|]. split; [exact Spent|].
  exact (separate_last _ _ _ _ Ready).
Qed.

Theorem cleanup_separate w f l xs x :
  push_input describe w f l xs x ->
  exists t, cleanup_fields w (inventory_of (describe x)) = Some t /\
    cleaned w t (inventory_of (describe x)) /\ list_rep describe t f l xs /\
    forall k, In k (list_origins l xs) -> slots t k = slots w k.
Proof.
  intros [G [R Ready]].
  destruct (separate_last _ _ _ _ Ready) as [_ Apart].
  destruct (proj1 (items_split _ _ _ _ _ Ready)) as [F _ D].
  pose proof (items_live _ _ _ _ Ready) as V. rewrite claims_snoc in V.
  destruct (cleanup_partition _ _ _ (claims_permutation _ _ _ V (Permutation_app_comm _ _)))
    as (t & Run & Paid & Live).
  assert (Frame : forall k, In k (list_origins l xs) -> slots t k = slots w k).
  { intros k K. apply (cleanup_outside _ _ _ Paid). intro I. exact (Apart _ I K). }
  exists t. split; [exact Run|]. split; [exact Paid|]. split; [|exact Frame].
  constructor; [exact G| |now constructor].
  destruct R as [L N C E B]. constructor; try assumption.
  unfold list_origins in Frame. destruct (storage_ref l) as [b|]; [|exact B].
  destruct B as [P [Align Slot]]. split; [exact P|]. split; [exact Align|].
  rewrite Frame; [exact Slot|apply in_app_iff; left; now left].
Qed.
End Ownership.

(* Consuming an AllocFail value is the caller's separate decision.
   Cleanup of that argument cannot affect the list it failed to enter. *)
Theorem cleanup_rejected {A} (describe : A -> aggregate bundle)
    offer w f l xs x r e y :
  push_post describe offer w f l xs x r -> alloc_fail r = Some (e,y) ->
  exists t, cleanup_fields (push_world r) (inventory_of (describe y)) = Some t /\
    cleaned w t (inventory_of (describe y)) /\ list_rep describe t f l xs /\
    forall k, In k (list_origins describe l xs) -> slots t k = slots w k.
Proof.
  intros Post Failed.
  destruct (rejected_item_separate _ _ _ _ _ _ _ _ _ _ Post Failed)
    as (-> & Same & World & _).
  destruct Post as [_ [G R _] Order Ready _ _].
  unfold kept_items in R. rewrite Failed, Same, World in R.
  rewrite Order, World, Same in Ready. rewrite World.
  exact (cleanup_separate describe w f l xs x (conj G (conj R Ready))).
Qed.
