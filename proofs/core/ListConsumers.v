(* Concrete callback policies. Return of a field from the small field
   program denotes transfer to the callback's external recipient.
   The list itself never receives a value back from the callback. *)
From Stdlib Require Import List Sorting.Permutation.
Require Import LinearExit Receipts AggregatePlaces AggregateCheck AggregateMemory
  AggregateExit ListLayout ListGrowth ListPush ListDrain ListDeinit.
Import ListNotations.
Open Scope nat_scope.

Definition destroy_program := StepField (DestroyAt []) (ExitFields Success None).
Definition transfer_program := ExitFields Success (Some []).

Lemma check_destroy (x : aggregate bundle) :
  whole x = true -> check_fields (skeleton x) destroy_program = true.
Proof. destruct x; [discriminate|reflexivity|reflexivity|reflexivity]. Qed.

Lemma check_transfer (x : aggregate bundle) :
  whole x = true -> check_fields (skeleton x) transfer_program = true.
Proof.
  intro H. cbn [transfer_program check_fields handoff project replace_at].
  now rewrite skeleton_whole, H.
Qed.

Section Consumers.
Context {A : Type} (describe : A -> aggregate bundle).

Definition destroy_item : callback A unit :=
  field_callback describe (fun _ _ => (tt,destroy_program)) (fun _ _ _ => Success).

Theorem destroy_checked : handles_item describe destroy_item.
Proof. apply checked_callback. intros s x H. exact (check_destroy _ H). Qed.

Lemma destroy_no_output w s log m final :
  callback_trace describe destroy_item w s log m final -> transferred_by log = [].
Proof.
  intro Path. induction Path as [|w s x next r log m final Init E B T IH]; [reflexivity|].
  change (returned_claims r ++ transferred_by log = []). rewrite IH, app_nil_r.
  unfold destroy_item, field_callback in E. cbn [destroy_program run_fields] in E.
  destruct (run_field_op _ _ _) as [[[u y] gone]|]; [|discriminate].
  unfold handoff in E. destruct (cleared y); [|discriminate].
  injection E as _ <-. reflexivity.
Qed.

(* If the consumer destroys each argument, all element owners and the
   backing allocation stay absent and every loan is released. *)
Theorem deinit_destroy w f l xs :
  list_rep describe w f l xs ->
  exists t log, deinit_with destroy_item w tt l = Some (t,tt,log) /\
    map fst log = xs /\ transferred_by log = [] /\
    Forall (discharged w t) (item_claims describe xs) /\
    gone_forever t (buffer_ids (storage_ref l) ++ word_ids (item_claims describe xs)).
Proof.
  intro V. destruct (deinit_with_sound _ _ _ tt _ _ _ destroy_checked V)
    as (t & [] & log & E & [Order [m [Trace _]] _ P Paid _ _ Bill]).
  pose proof (destroy_no_output _ _ _ _ _ Trace) as Empty.
  rewrite Empty, app_nil_r in P. exists t,log. split; [exact E|]. split; [exact Order|].
  split; [exact Empty|]. split; [exact (Permutation_Forall (Permutation_sym P) Paid)|].
  intros u U k K. apply (freed _ _ _ _ _ Bill u U k).
  apply (Permutation_in _ (l := buffer_ids (storage_ref l) ++ word_ids (item_claims describe xs)));
    [apply Permutation_app_head, Permutation_flat_map; exact P|exact K].
Qed.
End Consumers.
