From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Machine ListLayout ListBuffer ListGrowth ListPush
  PhaseSyntax PhaseData PhaseFlow PhaseCheck PhaseExec PhaseContracts PushExec PushReplay PushRuns.
Import ListNotations.
Open Scope nat_scope.

(* A rejected scalar has no linear inventory or destructor effect. *)
Lemma scalar_input w l xs x :
  represented w l xs -> push_input scalar w word_layout l xs x.
Proof.
  intros [[G V [F C D]] _]. split; [exact G|]. split; [exact V|].
  assert (E : item_claims scalar (xs ++ [x]) = item_claims scalar xs).
  { unfold item_claims. rewrite flat_map_app. apply app_nil_r. }
  constructor; [apply Forall_app; split; [exact F|repeat constructor]|now rewrite E|now rewrite E].
Qed.

Lemma signed_length w l xs :
  represented w l xs -> i64 (Z.of_nat (used l)).
Proof.
  intros [[G [L N B E V] _] _].
  pose proof (proj2 (capacity_bytes _ _ G B)) as H. unfold i64,max_bytes in *. lia.
Qed.

(* Keep the call receipt and the ordinary caller result. Early returns
   have no receipt. The exact traces above also rule out a second call. *)
Fixpoint settlement t : option (push_result Z) * run :=
  match t with
  | Trace (Pushed r) tail => (Some r,observe tail)
  | Trace _ tail => settlement tail
  | _ => (None,t)
  end.
Definition returns r := (Some r,Done
    (match alloc_fail r with None => 1 | Some _ => -1 end) (push_list r)).
Definition effect offer w l xs x r :=
  push_or_return offer w word_layout l x = Some r /\
  block_change w (storage_ref l) (push_world r) (storage_ref (push_list r)) (retired_buffers r) /\
  match alloc_fail r with
  | None => represented (push_world r) (push_list r) (xs ++ [x])
  | Some (e,y) => growth_error offer w word_layout l e /\ y = x /\
      push_world r = w /\ push_list r = l /\ retired_buffers r = [] /\ represented w l xs
  end.

Theorem scalar_sound offer w l xs x :
  represented w l xs -> i64 x -> exists r, effect offer w l xs x r.
Proof.
  intros Rep Fit.
  destruct (push_or_return_sound scalar offer _ _ _ _ _ (scalar_input _ _ _ x Rep))
    as (r & E & [O F Order Items Bill Frame]).
  exists r. split; [exact E|]. split; [exact Bill|].
  unfold kept_items in F. unfold outcome_spec in O.
  destruct (alloc_fail r) as [[e y]|].
  - intuition.
  - split; [exact F|]. apply Forall_app. split; [exact (proj2 Rep)|auto].
Qed.

Theorem identical_pushes policy offer w l x xs :
  represented w l (x::xs) ->
  exists r, effect offer w l (x::xs) x r /\
    settlement (replay ActivationOnly push_between offer w l) = returns r /\
    settlement (replay policy push_before offer w l) = returns r.
Proof.
  intro R. destruct (scalar_sound offer _ _ _ x R (proj1 (proj1 (Forall_cons_iff _ _ _) (proj2 R))))
    as [r H]. exists r. split; [exact H|].
  rewrite (between_run _ _ _ _ _ R), (before_run _ _ _ _ _ _ R).
  unfold call_trace. rewrite (proj1 H). unfold caught,returns.
  destruct (alloc_fail r); split; reflexivity.
Qed.

Theorem push_length policy offer w l xs :
  represented w l xs ->
  exists r, effect offer w l xs (lengthZ xs) r /\
    settlement (replay policy push_len offer w l) = returns r.
Proof.
  intro R. destruct (scalar_sound offer _ _ _ _ R (signed_length _ _ _ R)) as [r H].
  exists r. unfold lengthZ. rewrite <- (length_exact _ _ _ _ (array_rep _ _ _ _ _ (proj1 R))).
  split; [exact H|]. rewrite len_run. unfold call_trace. rewrite (proj1 H).
  unfold caught,returns. destruct (alloc_fail r); reflexivity.
Qed.

Corollary push_empty_length policy offer w l :
  represented w l [] -> exists r, effect offer w l [] 0%Z r /\
    settlement (replay policy push_len offer w l) = returns r.
Proof. exact (push_length policy offer w l []). Qed.

Definition checker policy :=
  match policy with BothGates => analyze | ActivationOnly => delayed end.
Definition result_ok g offer w l xs t :=
  match signature_of g ItemsCall,xs with
  | Some _,[] => settlement t = (None,Done 0 l)
  | Some _,x::_ => exists r, effect offer w l xs x r /\ settlement t = returns r
  | None,_ => exists r, effect offer w l xs (lengthZ xs) r /\ settlement t = returns r
  end.

(* Denial is a counterfactual run up to the first failing gate. In
   particular a static rejection does not prevent the empty arm. *)
Ltac decide_graph :=
  cbv zeta;
  match goal with |- context[accepted ?e] =>
    let v := eval vm_compute in (accepted e) in
    let H := fresh "decision" in
    assert (H : accepted e = v) by (vm_compute; reflexivity);
    rewrite H; clear H
  end.

Theorem correspondence g policy offer w l xs :
  In g callers -> represented w l xs ->
  let e := checker policy g in
  let t := replay policy g offer w l in
  if accepted e then result_ok g offer w l xs t
  else match xs with
       | [] => settlement t = (None,Done 0 l)
       | _::_ => exists p a rest, conflicts_of e = (p,a,(0,E1102))::rest /\
                                 settlement t = (None,Denied p)
       end.
Proof.
  intros [<-|[<-|[<-|[<-|[]]]]] R.
  - destruct xs as [|x xs].
    + destruct (guarded_empty policy offer _ _ R) as [E _].
      destruct policy; decide_graph; rewrite E; reflexivity.
    + destruct policy.
      * destruct (rejected_runs offer _ _ _ _ R) as [E _]. decide_graph.
        rewrite E. eexists; eexists; eexists; split; solve [vm_compute; reflexivity].
      * destruct (identical_pushes BothGates offer _ _ _ _ R) as (r & H & T & _).
        decide_graph. exists r. auto.
  - destruct xs as [|x xs].
    + destruct (guarded_empty policy offer _ _ R) as [_ [E _]].
      destruct policy; decide_graph; rewrite E; reflexivity.
    + destruct (identical_pushes policy offer _ _ _ _ R) as (r & H & _ & T).
      destruct policy; decide_graph; exists r; auto.
  - destruct xs as [|x xs].
    + destruct (guarded_empty policy offer _ _ R) as [_ [_ E]].
      destruct policy; decide_graph; rewrite E; reflexivity.
    + destruct (rejected_runs offer _ _ _ _ R) as (_ & A & B).
      destruct policy; decide_graph; [rewrite A|rewrite B];
        eexists; eexists; eexists; split; solve [vm_compute; reflexivity].
  - destruct policy; decide_graph; exact (push_length _ offer _ _ _ R).
Qed.
