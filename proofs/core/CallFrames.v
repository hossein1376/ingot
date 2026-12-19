(* Split a callee's outgoing packets into returned owners and external
   deliveries. Only the first group enters the continuation. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Storage Machine Frames LinearExit Funding CallInputs Contracts.
Import ListNotations.
Open Scope nat_scope.

Definition to_caller d := match d with Caller => true | TransferTo _ => false end.
Definition returns ps := filter (fun p => to_caller (receiver p)) ps.
Definition sent ps := filter (fun p => negb (to_caller (receiver p))) ps.
Definition external_ports ds := filter (fun d => negb (to_caller d)) ds.
Definition resume_args rep keep := returns (outgoing rep) ++ keep.
Definition committed rep := sent (outgoing rep).

Lemma split_packets ps : Permutation ps (returns ps ++ sent ps).
Proof.
  unfold returns, sent. induction ps as [|p ps IH]; [reflexivity|].
  cbn [filter]. destruct (to_caller (receiver p)); cbn [negb app].
  - now apply perm_skip.
  - etransitivity; [apply perm_skip; exact IH|apply Permutation_middle].
Qed.

Lemma split_receivers ps :
  map receiver (returns ps) = filter to_caller (map receiver ps) /\
  map receiver (sent ps) = external_ports (map receiver ps).
Proof.
  unfold returns, sent, external_ports. induction ps as [|p ps [R T]]; [auto|].
  cbn [map filter]. destruct (to_caller (receiver p)); cbn [map negb]; now rewrite R, T.
Qed.

Lemma ids_app ps qs : ids (ps ++ qs) = ids ps ++ ids qs.
Proof. apply map_app. Qed.

Lemma apart (xs ys : list alloc_id) :
  NoDup (xs ++ ys) -> forall j, In j ys -> ~ In j xs.
Proof.
  induction xs as [|x xs IH]; cbn [app In]; [tauto|].
  intros N j Y. apply NoDup_cons_iff in N as [A B].
  intros [->|I]; [apply A; apply in_app_iff; auto|exact (IH B j Y I)].
Qed.

Lemma owned_split w ps qs :
  owned w (ps ++ qs) -> owned w ps /\ owned w qs.
Proof.
  unfold owned. rewrite Forall_app, ids_app. intros [[P Q] N].
  exact (conj (conj P (NoDup_app_remove_r _ _ N)) (conj Q (NoDup_app_remove_l _ _ N))).
Qed.

(* A call cannot invalidate a saved packet, even by changing its ledger. *)
Theorem saved_owners w t ps keep :
  safe t -> outside w t ps -> owned w (ps ++ keep) -> Forall (deliverable t) keep.
Proof.
  intros Safe F [D N]. rewrite Forall_app in D. destruct D as [_ V]. rewrite ids_app in N.
  rewrite Forall_forall in V |- *. intros p I.
  pose proof (V _ I) as R. pose proof (packet_older _ _ R) as J.
  assert (K : slots t (resource p) = slots w (resource p)).
  { apply F; [exact J|]. apply (apart _ _ N). unfold ids. now apply in_map. }
  destruct R as [n [_ A H]]. exists n. constructor; [exact Safe|exact A|]. now rewrite K.
Qed.

Lemma funded_frame w t used xs ys keep :
  funded w t used xs ys -> funded w t used (xs ++ keep) (ys ++ keep).
Proof.
  intros [S G P]. constructor; [exact S|exact G|].
  rewrite <- app_assoc. etransitivity.
  - apply Permutation_app_head. apply Permutation_app_comm.
  - rewrite !app_assoc. now apply Permutation_app_tail.
Qed.

(* Return packets replace the arguments, while the caller retains its
   suffix. Previously committed transfers are set aside for the final report. *)
Lemma call_partition rep keep :
  Permutation (ids (outgoing rep) ++ ids keep)
    (ids (resume_args rep keep) ++ ids (committed rep)).
Proof.
  unfold resume_args, committed. rewrite ids_app.
  etransitivity.
  - apply Permutation_app_tail. unfold ids. apply Permutation_map. apply split_packets.
  - rewrite ids_app, <- !app_assoc. apply Permutation_app_head. apply Permutation_app_comm.
Qed.

Lemma call_funds c w args keep rep :
  respects c w args (Finished rep) ->
  funded w (final_world rep) (consumed rep) (ids (args ++ keep))
    (ids (resume_args rep keep) ++ ids (committed rep)).
Proof.
  intros [B _ _]. rewrite ids_app.
  destruct (funded_frame _ _ _ _ _ (ids keep) B) as [S G P].
  constructor; [exact S|exact G|]. etransitivity; [exact P|].
  apply Permutation_app_head. apply call_partition.
Qed.

Theorem return_ready c w args keep rep :
  safe w -> owned w (args ++ keep) -> respects c w args (Finished rep) ->
  owned (final_world rep) (resume_args rep keep ++ committed rep).
Proof.
  intros S Own H. split.
  - pose proof (saved_owners _ _ _ _ (outcome_safe _ _ _ _ S H)
      (separate _ _ _ _ H) Own) as K.
    destruct H as [_ _ [_ D]]. apply (Permutation_Forall (split_packets _)) in D.
    rewrite Forall_app in D. unfold resume_args, committed. rewrite !Forall_app. tauto.
  - rewrite ids_app. exact (NoDup_app_remove_l _ _
      (funded_unique _ _ _ _ _ Own (call_funds _ _ _ _ _ H))).
Qed.

(* Compose the two frame conditions. A previous outside ID cannot
   reappear among the new arguments, even when the callee allocated. *)
Lemma outside_compose c w args keep rep t :
  respects c w args (Finished rep) ->
  outside (final_world rep) t (resume_args rep keep) ->
  outside w t (args ++ keep).
Proof.
  intros [[S _ P] F _] G j J N. rewrite ids_app, in_app_iff in N.
  assert (Old : j < fresh (final_world rep)).
  { apply fresh_monotone in S. cbn [after_call] in S. lia. }
  rewrite (G _ Old); [apply F; tauto|].
  unfold resume_args. rewrite ids_app, in_app_iff. intros [I|I]; [|tauto].
  assert (Out : In j (ids (outgoing rep))).
  { unfold ids in *. apply in_map_iff in I as (p & <- & I).
    apply filter_In in I as [I _]. now apply in_map. }
  assert (Due : In j (ids args ++ created w (final_world rep))).
  { apply (Permutation_in _ (Permutation_sym P)). apply in_app_iff. now right. }
  rewrite in_app_iff in Due. destruct Due as [A|A]; [tauto|].
  unfold created in A. apply in_seq in A. lia.
Qed.
