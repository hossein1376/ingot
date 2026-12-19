(* Each invocation is identified by its original list position, even
   if equal values occur more than once. Follow an individual field
   through that invocation, all later callbacks and the buffer free. *)
From Stdlib Require Import List Sorting.Permutation.
Require Import ReadAt Machine Receipts CallFrames LoanContracts LoanBodies LoanParents LoanRouting
  AggregatePlaces AggregateMemory AggregateExit ListLayout ListGrowth ListPush
  ListOwnership ListRemoval ListTransfer ListDrain ListDeinit.
Import ListNotations.
Open Scope nat_scope.

Section Disposition.
Context {A State : Type} (describe : A -> aggregate bundle).
Implicit Types (cb : callback A State) (s final : State) (l : vector A)
               (xs : list A) (log : visits_of A).

Lemma event_call cb w s log m final i x r :
  callback_trace describe cb w s log m final -> nth_error log i = Some (x,r) ->
  exists u before next, valid_aggregate u (describe x) /\
    cb before u x = Some (next,r) /\ field_balance u (describe x) r.
Proof.
  intro Path. revert i. induction Path as [|w s a next rep log t final V E B T IH];
    intros [|i] I; try discriminate.
  - injection I as -> ->. exists w,s,next. auto.
  - exact (IH i I).
Qed.

Theorem deinit_at_index cb w s f l xs t final log i x :
  deinit_post describe cb w s f l xs t final log -> nth_error xs i = Some x ->
  exists r, nth_error log i = Some (x,r) /\
    exists u before next, valid_aggregate u (describe x) /\
      cb before u x = Some (next,r) /\ field_balance u (describe x) r.
Proof.
  intros [Order [m [Trace _]] _ _ _ _ _ _] I.
  rewrite <- Order, nth_error_map in I.
  destruct (nth_error log i) as [[a r]|] eqn:E; [|discriminate]. injection I as ->.
  exists r. split; [reflexivity|]. exact (event_call _ _ _ _ _ _ _ _ _ Trace E).
Qed.

Theorem deinit_exactly_once cb w s f l xs t final log :
  list_rep describe w f l xs -> deinit_post describe cb w s f l xs t final log ->
  exact_ids (list_origins describe l xs)
    (buffer_ids (storage_ref l) ++ origins_of (destroyed_by log) ++ origins_of (transferred_by log)).
Proof.
  intros [_ _ Ready] [_ _ _ P _ _ _ _].
  assert (Q : Permutation (list_origins describe l xs)
    (buffer_ids (storage_ref l) ++ origins_of (destroyed_by log) ++ origins_of (transferred_by log))).
  { unfold list_origins, origins_of. rewrite <- map_app.
    apply Permutation_app_head. now apply Permutation_map. }
  exact (unique_partition _ _ Q (Permutation_NoDup Q (list_origins_unique _ _ _ _ Ready))).
Qed.

Theorem deinit_loan_at cb w s f l xs t final log holder i x path b v :
  list_rep describe w f l xs -> deinit_post describe cb w s f l xs t final log ->
  nth_error xs i = Some x -> project path (describe x) = Some (Field b) ->
  In v (retained_views b) ->
  exists r, nth_error log i = Some (x,r) /\
    ((In b (destroyed_fields r) /\ ~ In (source_id v) (origins_of (transferred_by log)) /\
      fulfills w t v Release /\
      forall u, steps t u -> read_view u v = None /\
        forall op, perform u (source_id v) (loan_id v) op = None) \/
     (In b (fields (returned_value r)) /\ ~ In (source_id v) (origins_of (destroyed_by log)) /\
      fulfills w t v (Retain holder) /\ current_view t v /\
      (exists z, read_view t v = Some z /\ i64 z) /\
      forall id a, perform t (source_id v) id (Free a) = None)).
Proof.
  intros [_ _ [_ V Sep]] Post I Path H.
  destruct (deinit_at_index _ _ _ _ _ _ _ _ _ _ _ Post I)
    as (r & E & u & before & next & Init & Call & Balance).
  exists r. split; [exact E|]. apply nth_error_In in E.
  destruct Post as [_ _ _ P Paid [T [_ Live]] Frame Bill].
  destruct (claims_permutation _ _ _ V P) as [Safe [N _]].
  unfold origins_of in N. rewrite map_app in N.
  destruct (lifetime_of_field _ _ _ _ _ _ Init Balance Path H) as [[D _]|[K _]].
  - assert (J : In (HoldView v) (destroyed_by log)).
    { apply in_flat_map. exists (x,r). split; [exact E|exact (field_holds _ _ _ D H)]. }
    rewrite Forall_forall in Paid. specialize (Paid _ J).
    left. split; [exact D|]. split.
    + intro K. exact (apart _ _ N _ K (in_map origin_of _ _ J)).
    + exact (conj Paid (released_forever _ _ _ Safe Paid (legal _ _ _ _ _ Bill))).
  - assert (J : In (HoldView v) (transferred_by log)).
    { apply in_flat_map. exists (x,r). split; [exact E|exact (field_holds _ _ _ K H)]. }
    pose proof (apart _ _ N _ (in_map origin_of _ _ J)) as D.
    assert (Outside : ~ In (source_id v) (buffer_ids (storage_ref l))).
    { apply Sep. apply (Permutation_in _ (Permutation_map origin_of (Permutation_sym P))).
      rewrite map_app, in_app_iff. right. exact (in_map origin_of _ _ J). }
    rewrite Forall_forall in Live. specialize (Live _ J).
    right. split; [exact K|]. split; [exact D|]. split.
    + apply fulfill_same; [exact T|apply Frame; rewrite in_app_iff; tauto|reflexivity].
    + split; [exact Live|]. exact (escape_access _ _ v ReturnLoan Live
        (fulfill_same _ _ _ ReturnLoan T eq_refl eq_refl) eq_refl).
Qed.
End Disposition.

(* A caller may tear down the residual list before using the removed
   value. Its claims remain valid jointly with all callback transfers. *)
Theorem deinit_after_removal {A State} (describe : A -> aggregate bundle)
    (cb : callback A State) s w f l xs x y ys :
  handles_item describe cb -> removal_post describe w f l xs x y ys ->
  exists t final log, deinit_with cb w s y = Some (t,final,log) /\
    deinit_post describe cb w s f y ys t final log /\
    valid_claims t (transferred_by log ++ inventory_of (describe x)) /\
    (forall k, In k (origins_of (inventory_of (describe x))) -> slots t k = slots w k) /\
    exact_ids (list_origins describe l xs)
      (buffer_ids (storage_ref y) ++ origins_of (destroyed_by log) ++
       origins_of (transferred_by log) ++ origins_of (inventory_of (describe x))).
Proof.
  intros Checked [Ref _ Part Rep [_ [_ Ready]]].
  destruct (deinit_with_sound describe cb w s f y ys Checked Rep) as (t & final & log & E & Post).
  exists t,final,log. split; [exact E|]. split; [exact Post|].
  destruct Post as [_ _ _ P _ [Safe [_ Live]] Frame _].
  destruct (separate_last _ _ _ _ _ Ready) as [[_ [_ X]] Apart].
  assert (Same : forall k, In k (origins_of (inventory_of (describe x))) ->
      slots t k = slots w k).
  { intros k I. apply Frame. intro J. apply (Apart _ I). apply in_app_iff.
    apply in_app_iff in J as [K|K]; [now left|]. right.
    apply (Permutation_in _ (Permutation_map origin_of (Permutation_sym P))).
    rewrite map_app, in_app_iff. now left. }
  assert (Perm : Permutation (list_origins describe l xs)
    (buffer_ids (storage_ref y) ++ origins_of (destroyed_by log) ++
     origins_of (transferred_by log) ++ origins_of (inventory_of (describe x)))).
  { unfold list_origins, origins_of. rewrite Ref. apply Permutation_app_head.
    rewrite <- !map_app. apply Permutation_map.
    assert (Q : Permutation (item_claims describe xs) (item_claims describe (ys ++ [x])))
      by (now apply Permutation_flat_map).
    etransitivity; [exact Q|].
    rewrite claims_snoc, app_assoc. now apply Permutation_app_tail. }
  assert (Unique : NoDup (list_origins describe l xs)).
  { rewrite Ref in Ready. apply (list_origins_unique _ _ _ _
      (permute_items _ _ _ _ _ Ready (Permutation_sym Part))). }
  pose proof (Permutation_NoDup Perm Unique) as N.
  split; [|exact (conj Same (unique_partition _ _ Perm N))].
  split; [exact Safe|]. split.
  - unfold origins_of. rewrite map_app. apply (NoDup_app_remove_l _ _ (NoDup_app_remove_l _ _ N)).
  - apply Forall_app. split; [exact Live|]. rewrite Forall_forall in X |- *.
    intros c I. apply (live_elsewhere _ _ _ Safe (Same _ (in_map _ _ _ I)) (X _ I)).
Qed.
