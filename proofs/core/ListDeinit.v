(* Deinitialization transfers the elements to the callback in order.
   The final free is separate from the callback's own disposals. *)
From Stdlib Require Import List Lia Sorting.Permutation.
Require Import Machine Frames Receipts Funding AggregatePlaces AggregateMemory
  AggregateExit ListSlots ListLayout ListBuffer ListGrowth ListPush ListDrain.
Import ListNotations.
Open Scope nat_scope.

Lemma buffer_preserved w t f cap p :
  buffer_live w f cap p ->
  (forall k, In k (buffer_ids p) -> slots t k = slots w k) ->
  buffer_live t f cap p.
Proof.
  destruct p as [b|]; [|auto]. intros [P [A E]] K.
  split; [exact P|]. split; [exact A|]. rewrite K; [exact E|now left].
Qed.

Section Deinit.
Context {A State : Type} (describe : A -> aggregate bundle).
Implicit Types (cb : callback A State) (s final : State) (l : vector A)
               (xs : list A) (log : visits_of A).

Lemma trace_outside cb w s log m final j :
  callback_trace describe cb w s log m final ->
  ~ In j (origins_of (destroyed_by log)) ->
  Forall (fun e => slots (field_world (snd e)) j = slots w j) log.
Proof.
  intro T. induction T as [|w s x next r log t final V Call B Tail IH]; intro N; [constructor|].
  change (~ In j (map origin_of (spent_claims r ++ destroyed_by log))) in N.
  rewrite map_app, in_app_iff in N.
  assert (K : slots (field_world r) j = slots w j).
  { apply (cleanup_outside _ _ _ (disposal_proof _ _ _ B)). tauto. }
  constructor; [exact K|]. rewrite <- K. apply IH. tauto.
Qed.

Record deinit_post cb w s f l xs t final log : Prop := {
  visit_order : map fst log = xs;
  final_free : exists m, callback_trace describe cb w s log m final /\
    buffer_live m f (room_for l) (storage_ref l) /\ retire_buffer m (storage_ref l) = Some t;
  buffer_during_visits : forall j, In j (buffer_ids (storage_ref l)) ->
    Forall (fun e => slots (field_world (snd e)) j = slots w j) log;
  claim_partition : Permutation (item_claims describe xs) (destroyed_by log ++ transferred_by log);
  completed_drops : Forall (discharged w t) (destroyed_by log);
  live_transfers : valid_claims t (transferred_by log);
  deinit_frame : forall j, ~ In j (buffer_ids (storage_ref l) ++ origins_of (destroyed_by log)) ->
    slots t j = slots w j;
  deinit_funded : funded w t
    (buffer_ids (storage_ref l) ++ word_ids (destroyed_by log))
    (buffer_ids (storage_ref l) ++ word_ids (item_claims describe xs))
    (word_ids (transferred_by log))
}.

Lemma drain_account w m t p xs log :
  Permutation (item_claims describe xs) (destroyed_by log ++ transferred_by log) ->
  cleaned w m (destroyed_by log) ->
  steps m t -> fresh t = fresh m -> gone_forever t (buffer_ids p) ->
  Forall (discharged w t) (destroyed_by log) ->
  funded w t (buffer_ids p ++ word_ids (destroyed_by log))
    (buffer_ids p ++ word_ids (item_claims describe xs)) (word_ids (transferred_by log)).
Proof.
  intros P [S C _ _] Free Fresh Gone Paid. apply no_creation; [congruence|].
  constructor.
  - exact (steps_compose _ _ _ S Free).
  - intros u U k I. apply in_app_iff in I as [I|I]; [exact (Gone u U k I)|].
    apply in_flat_map in I as ([packet|v] & H & I); [|contradiction].
    destruct I as [<-|[]]. rewrite Forall_forall in Paid. exact (Paid _ H u U).
  - rewrite <- app_assoc. apply Permutation_app_head.
    unfold word_ids. rewrite <- flat_map_app. now apply Permutation_flat_map.
Qed.

Lemma retire_after_callbacks cb w s f l xs m final log :
  list_rep describe w f l xs -> map fst log = xs ->
  callback_trace describe cb w s log m final ->
  exists t, retire_buffer m (storage_ref l) = Some t /\ deinit_post cb w s f l xs t final log.
Proof.
  intros [_ [_ _ _ _ Buffer] [_ V D]] Order Trace.
  destruct (trace_partition _ _ _ _ _ _ _ Trace) as [P Replay]. rewrite Order in P.
  pose proof (claims_permutation _ _ _ V P) as Ready.
  destruct (cleanup_partition _ _ _ Ready) as (u & Run & Clean & Live).
  rewrite Replay in Run. injection Run as <-.
  assert (Sep : forall k, In k (origins_of (destroyed_by log)) \/
      In k (origins_of (transferred_by log)) -> ~ In k (buffer_ids (storage_ref l))).
  { intros k I. apply D. apply (Permutation_in _ (Permutation_map origin_of (Permutation_sym P))).
    rewrite map_app, in_app_iff. exact I. }
  assert (Keep : forall k, In k (buffer_ids (storage_ref l)) ->
      ~ In k (origins_of (destroyed_by log))) by (intros k I J; exact (Sep _ (or_introl J) I)).
  assert (B : buffer_live m f (room_for l) (storage_ref l)).
  { apply (buffer_preserved _ _ _ _ _ Buffer). intros k I.
    exact (cleanup_outside _ _ _ Clean _ (Keep k I)). }
  destruct Live as [Safe [N L]].
  destruct (retire_buffer_sound _ _ _ _ Safe B) as (t & E & Free & C & Gone & Frame).
  pose proof (steps_safe _ _ Safe Free) as T.
  assert (Paid : Forall (discharged w t) (destroyed_by log)).
  { pose proof (cleanup_exact _ _ _ Clean) as H. rewrite Forall_forall in H |- *.
    intros c I. eapply discharge_later; [exact Free|exact T| |exact (H _ I)].
    apply Frame, Sep. left. now apply in_map. }
  exists t. split; [exact E|]. constructor.
  - exact Order.
  - exists m. auto.
  - intros j I. exact (trace_outside _ _ _ _ _ _ _ Trace (Keep _ I)).
  - exact P.
  - exact Paid.
  - split; [exact T|]. split; [exact N|]. rewrite Forall_forall in L |- *.
    intros c I. apply (live_elsewhere m _ _ T); [|exact (L _ I)].
    apply Frame, Sep. right. now apply in_map.
  - intros j J. rewrite in_app_iff in J. rewrite Frame by tauto.
    apply (cleanup_outside _ _ _ Clean). tauto.
  - exact (drain_account _ _ _ _ _ _ P Clean Free C Gone Paid).
Qed.

Theorem deinit_with_sound cb w s f l xs :
  handles_item describe cb -> list_rep describe w f l xs ->
  exists t final log, deinit_with cb w s l = Some (t,final,log) /\
    deinit_post cb w s f l xs t final log.
Proof.
  intros Checked Rep. pose proof Rep as [_ [L N C E B] [Whole V D]].
  destruct (drain_slots_sound describe cb w s xs (repeat None (room_for l - length xs))
    Checked Whole V) as (m & final & log & Run & Order & Trace).
  destruct (retire_after_callbacks _ _ _ _ _ _ _ _ _ Rep Order Trace) as (t & Free & Post).
  exists t,final,log. split; [|exact Post].
  unfold deinit_with. rewrite L,E. unfold slot_image. rewrite Run, <- repeat_app.
  assert (Empty : forall n, forallb vacancy (repeat (@None A) n) = true).
  { induction n; cbn; auto. }
  now rewrite Empty, Free.
Qed.
End Deinit.
