(* A completed mixed call contributes one indivisible bundle per
   recipient. Grouping must account for all escaping obligations. *)
From Stdlib Require Import List Bool ZArith Sorting.Permutation Lia.
Require Import ReadAt Storage Machine Frames LinearExit Creation Isolation
  CallInputs CallFrames LoanContracts LoanBodies LoanRouting LoanParents
  AggregatePlaces AggregateCheck AggregateMemory AggregateExit
  Receipts Funding Contracts BorrowedCalls.
Import ListNotations.
Open Scope nat_scope.

Definition addressed who dest := if recipient_eq dest who then true else false.
Definition into_field who rep vs ds :=
  Bundle (filter (fun p => addressed who (receiver p)) (outgoing rep))
         (receive who vs ds).

Theorem capture_view who rep vs ds i v d :
  NoDup (map source_id vs) -> nth_error vs i = Some v -> nth_error ds i = Some d ->
  (In v (retained_views (into_field who rep vs ds)) <-> destination_of d = Some who).
Proof. exact (receive_handle who vs ds i v d). Qed.

Theorem capture_word who rep vs ds p :
  In p (words (into_field who rep vs ds)) <-> In p (outgoing rep) /\ receiver p = who.
Proof.
  cbn [words into_field]. rewrite filter_In. unfold addressed.
  destruct (recipient_eq _ _); intuition congruence.
Qed.

(* Specification in original formal order, before grouping by recipient. *)
Fixpoint loan_deliveries (vs : list view) (ds : list fate) : list (recipient * obligation) :=
  match vs,ds with
  | v::tail,d::rest =>
      let more := loan_deliveries tail rest in
      match destination_of d with
      | Some who => (who,HoldView v)::more
      | None => more
      end
  | _,_ => []
  end.

Definition deliveries rep vs ds :=
  loan_deliveries vs ds ++ map (fun p => (receiver p,OwnWord p)) (outgoing rep).

Definition for_recipient who (xs : list (recipient * obligation)) :=
  map snd (filter (fun x => addressed who (fst x)) xs).

Lemma loan_deliveries_exact who vs ds :
  for_recipient who (loan_deliveries vs ds) = map HoldView (receive who vs ds).
Proof.
  unfold for_recipient. revert ds. induction vs as [|v vs IH]; intros [|d ds]; try reflexivity.
  cbn [loan_deliveries receive]. destruct (destination_of d) as [r|] eqn:D.
  - cbn [filter fst]. unfold addressed at 1. destruct (recipient_eq r who) as [->|N].
    + rewrite (proj2 (routed_spec _ _) D). cbn [map snd]. now rewrite IH.
    + destruct (routed who d) eqn:E; [apply routed_spec in E; congruence|apply IH].
  - destruct (routed who d) eqn:E; [apply routed_spec in E; congruence|apply IH].
Qed.

Lemma delivery_exact who rep vs ds :
  for_recipient who (deliveries rep vs ds) = obligations (into_field who rep vs ds).
Proof.
  unfold deliveries, for_recipient. rewrite filter_app, map_app.
  fold (for_recipient who (loan_deliveries vs ds)).
  rewrite loan_deliveries_exact.
  unfold obligations, into_field. cbn [words retained_views]. f_equal.
  induction (outgoing rep) as [|p ps IH]; [reflexivity|].
  cbn [map filter fst]. destruct (addressed who (receiver p)); cbn [map snd]; now rewrite IH.
Qed.

Lemma group_cons rs who c xs :
  NoDup rs ->
  Permutation (flat_map (fun r => for_recipient r ((who,c)::xs)) rs)
    ((if in_dec recipient_eq who rs then [c] else []) ++
     flat_map (fun r => for_recipient r xs) rs).
Proof.
  intro N. induction N as [|r rs H N IH]; [reflexivity|].
  cbn [flat_map]. unfold for_recipient at 1. cbn [filter fst]. unfold addressed at 1.
  destruct (recipient_eq who r) as [->|Ne].
  - destruct (in_dec recipient_eq r (r::rs)) as [|F]; [|exfalso; apply F; now left].
    destruct (in_dec recipient_eq r rs); [contradiction|]. cbn [app map snd].
    apply perm_skip. now apply Permutation_app_head.
  - etransitivity; [apply Permutation_app_head; exact IH|].
    destruct (in_dec recipient_eq who (r::rs)) as [[E|I]|I]; [congruence| |].
    + destruct (in_dec recipient_eq who rs);
        [cbn [app]; apply Permutation_sym, Permutation_middle|contradiction].
    + destruct (in_dec recipient_eq who rs); [exfalso; apply I; now right|reflexivity].
Qed.

Lemma group_deliveries rs xs :
  NoDup rs -> incl (map fst xs) rs ->
  Permutation (map snd xs) (flat_map (fun r => for_recipient r xs) rs).
Proof.
  intros N. induction xs as [|[who c] xs IH]; intro All.
  - clear All. induction N; cbn [flat_map]; auto.
  - etransitivity; [|symmetry; exact (group_cons _ _ _ _ N)].
    destruct (in_dec recipient_eq who rs); [|exfalso; apply n, All; now left].
    apply perm_skip, IH. intros j I. apply All. now right.
Qed.

Lemma loan_sources vs ds :
  incl (origins_of (map snd (loan_deliveries vs ds))) (map source_id vs).
Proof.
  revert ds. induction vs as [|v vs IH]; intros [|d ds]; try apply incl_nil_l.
  cbn [loan_deliveries]. destruct (destination_of d); intros j I.
  - destruct I as [<-|I]; [now left|right; exact (IH _ _ I)].
  - right. exact (IH _ _ I).
Qed.

Lemma routed_loans_live w t vs ds :
  NoDup (map source_id vs) -> Forall (current_view w) vs -> Forall2 (fulfills w t) vs ds ->
  NoDup (origins_of (map snd (loan_deliveries vs ds))) /\
  Forall (live_claim t) (map snd (loan_deliveries vs ds)).
Proof.
  intros N V B. induction B as [|v d vs ds F B IH]; [split; constructor|].
  apply NoDup_cons_iff in N as [A N]. apply Forall_cons_iff in V as [H V].
  specialize (IH N V). cbn [loan_deliveries]. destruct (destination_of d) eqn:D; [|exact IH].
  split; constructor; try tauto.
  - intro I. exact (A (loan_sources _ ds _ I)).
  - apply (still_live _ _ _ _ H F). destruct d; [discriminate|reflexivity|reflexivity].
Qed.

Lemma deliveries_ready owners c w ps vs rep ds :
  ready_views w vs -> mixed_ok owners c w ps vs (DoneBoth rep ds) ->
  valid_claims (final_world rep) (map snd (deliveries rep vs ds)).
Proof.
  intros [S [N L]] [Bill [U [[_ O] [_ [F [Apart _]]]]]].
  destruct (routed_loans_live _ _ _ _ N L F) as [A V].
  unfold deliveries. rewrite map_app, map_map. split.
  - exact (steps_safe _ _ S (legal _ _ _ _ _ Bill)).
  - split.
    + unfold origins_of. rewrite map_app, (map_map _ origin_of (outgoing rep)).
      apply NoDup_app; [exact A|exact (NoDup_app_remove_l _ _ U)|].
      intros j I. exact (Apart j (loan_sources _ ds _ I)).
    + apply Forall_app. split; [exact V|]. rewrite Forall_map. exact O.
Qed.

Definition captures rep vs ds rs := map (fun who => into_field who rep vs ds) rs.
Definition recipients rep vs ds := nodup recipient_eq (map fst (deliveries rep vs ds)).

(* Every recipient appears once. The layout may put the bundles under
   any products, active variants and spare holes. *)
Theorem capture_partition rep vs ds :
  Permutation (map snd (deliveries rep vs ds))
    (contents_of (captures rep vs ds (recipients rep vs ds))).
Proof.
  unfold recipients. etransitivity.
  - apply group_deliveries with (rs := nodup recipient_eq (map fst (deliveries rep vs ds))).
    + apply NoDup_nodup.
    + intros j I. now apply nodup_In.
  - unfold contents_of, captures. induction (nodup _ _) as [|r rs IH]; [reflexivity|].
    cbn [map flat_map]. rewrite delivery_exact. now apply Permutation_app_head.
Qed.

Theorem capture_ready owners c w ps vs rep ds x :
  ready_views w vs -> mixed_ok owners c w ps vs (DoneBoth rep ds) ->
  Permutation (captures rep vs ds (recipients rep vs ds)) (fields x) ->
  valid_aggregate (final_world rep) x.
Proof.
  intros V H P. eapply claims_permutation; [exact (deliveries_ready _ _ _ _ _ _ _ V H)|].
  etransitivity; [apply capture_partition|now apply contents_permutation].
Qed.

Lemma delivered_words rep vs ds :
  word_ids (map snd (deliveries rep vs ds)) = ids (outgoing rep).
Proof.
  unfold deliveries, word_ids. rewrite map_app, flat_map_app.
  assert (H : word_ids (map snd (loan_deliveries vs ds)) = []).
  { revert ds. induction vs as [|v vs IH]; intros [|d ds]; try reflexivity.
    cbn [loan_deliveries]. destruct (destination_of d); apply IH. }
  unfold word_ids in H. rewrite H. cbn [app]. induction (outgoing rep); cbn; congruence.
Qed.

(* Compose the original allocation ledger with the actual destruction
   trace. Both typed outcomes of a completed call use this rule. *)
Theorem mixed_aggregate_sound owners c w ps vs rep ds x p :
  ready_views w vs -> mixed_ok owners c w ps vs (DoneBoth rep ds) ->
  Permutation (captures rep vs ds (recipients rep vs ds)) (fields x) ->
  check_fields (skeleton x) p = true ->
  forall choices, exists r,
    run_fields choices (final_world rep) x p = Some r /\
    field_balance (final_world rep) x r /\
    funded w (field_world r) (consumed rep ++ word_ids (spent_claims r))
      (ids ps) (word_ids (returned_claims r)).
Proof.
  intros V H P C choices. pose proof (capture_ready _ _ _ _ _ _ _ _ V H P) as Init.
  destruct (aggregate_sound _ _ _ C Init choices) as (r & E & B).
  exists r. split; [exact E|]. split; [exact B|].
  eapply funded_compose; [exact (proj1 H)|].
  destruct (account_fields _ _ _ B) as [S F Q]. constructor; [exact S|exact F|].
  etransitivity; [|exact Q]. apply Permutation_app_tail.
  rewrite <- (delivered_words rep vs ds).
  apply Permutation_flat_map. etransitivity; [apply capture_partition|now apply contents_permutation].
Qed.
