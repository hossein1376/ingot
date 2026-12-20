From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Storage Loans ListLayout ListGrowth ListPush ListReceiver ListIssue
  ListEnd ListBorrow ListRemoval ListGuard PhaseSyntax PhaseData PhaseFlow PhaseCheck
  PhaseTypes PhaseExec PhaseContracts.
Import ListNotations.
Open Scope nat_scope.

Theorem after_claims : analyze pop_after = pop_after_claims.
Proof. vm_compute. reflexivity. Qed.

Theorem after_accepts :
  supported pop_after = true /\ accepted (analyze pop_after) = true /\ issues pop_after = [] /\
  held_at pop_after 8 9 0 = Some [4] /\ live_at pop_after 8 10 = Some [] /\
  option_map (fun p => (demand p,origin_of (origins p) 4,origin_of (origins p) 17))
    (point_at pop_after 8 12) = Some ([0;17],[LoanId 0;ParamId 0;Inner 0],[]) /\
  live_at pop_after 8 13 = Some [(2,false,(201,214))] /\
  live_at pop_after 8 14 = Some [(2,true,(201,214))] /\
  option_map accesses (point_at pop_after 8 14) =
    Some [Access Consume 18 Direct None [] (201,214);
          Access Request 0 Deref (Some 2) [] (205,207)].
Proof. vm_compute. repeat split. Qed.

Theorem sole_reservation (l : words) b h q :
  receiver_ok l b -> resolve b h = Some (Shared,q) ->
  (forall r, r <> h -> resolve b r = None) ->
  exists c, end_ref b h = Some c /\ idle_receiver c = true /\
    activate b h l = option_map (fun a => (c,a)) (pop l).
Proof.
  intros V H Alone. destruct (end_live _ _ _ _ _ V H) as [c Ended].
  pose proof (proj2 (last_end_restores _ _ _ _ V Ended) Alone) as Idle.
  exists c. split; [exact Ended|]. split; [exact Idle|].
  unfold activate,owner_pop,with_owner. now rewrite H,Ended,Idle.
Qed.

Definition after_copy (l : words) v :=
  Trace (Reserve (8,12) (ListRef 0 3))
    (Trace (Activate (8,14) (ListRef 0 3))
      (match pop l with
       | Some (Taken _ y) | Some (EmptyPop y) => Trace (Enter 9) (Done v y)
       | _ => Denied (8,14) end)).

Theorem after_replay l i :
  execute pop_after l i = guarded l i (indexed l i (after_copy l)).
Proof.
  unfold execute,simulate. rewrite (proj1 after_accepts).
  lazy -[less geq bad Z.of_nat used entries index_inside pop nth_error Z.to_nat].
  destruct (pop l) as [[z y|y|j n]|]; reflexivity.
Qed.

Theorem after_correct w l xs i :
  represented w l xs -> i64 i ->
  (outside xs i /\ observe (execute pop_after l i) = Done (-1)%Z l) \/
  (in_range xs i /\ exists v pre last y,
    at_position xs i v /\ i64 v /\ xs = pre ++ [last] /\
    observe (execute pop_after l i) = Done v y /\
    represented w y pre /\ storage_ref y = storage_ref l /\ room_for y = room_for l).
Proof.
  intros Rep Signed. rewrite after_replay.
  destruct (guard_cases _ _ _ i (indexed l i (after_copy l)) Rep)
    as [Bad|[Range Run]]; [now left|].
  right. split; [exact Range|].
  destruct (actual_read _ _ _ _ (after_copy l) Rep Range)
    as (v & Pos & Fit & _ & Read).
  assert (N : xs <> []).
  { intros E. subst xs. change (0 <= i < 0)%Z in Range. lia. }
  destruct (exists_last N) as [pre [last Eq]]. subst xs.
  destruct Rep as [ListOk Words]. apply Forall_app in Words.
  destruct (pop_sound _ _ _ _ _ _ ListOk) as [y [Pop Post]].
  exists v,pre,last,y. rewrite Run, Read. unfold after_copy. rewrite Pop.
  destruct Post as [Same Cap _ Rem _]. unfold represented. intuition.
Qed.
