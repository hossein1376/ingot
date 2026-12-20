(* Relate a discrete compiler decision to an actual permission check.
   Restrict this equivalence to the in-range path: the failing access is
   never executed on an early return, even in the rejected graph. *)
From Stdlib Require Import List ZArith Lia.
Require Import ReadAt ListGrowth PhaseSyntax PhaseData PhaseFlow PhaseCheck
  PhaseTypes PhaseExec PhaseContracts PhaseShared PhaseLive PhaseAfter.
Import ListNotations.
Open Scope nat_scope.

Definition snapshots := [(shared_len,shared_len_claims);(pop_live,pop_live_claims);
                         (pop_after,pop_after_claims)].

Theorem correspondence :
  Forall (fun '(g,e) => supported g = true /\ analyze g = e) snapshots.
Proof.
  constructor; [exact (conj (proj1 shared_accepts) shared_claims)|].
  constructor; [exact (conj (proj1 live_conflicts) live_claims)|].
  constructor; [exact (conj (proj1 after_accepts) after_claims)|constructor].
Qed.

Definition permission_result w l xs i g :=
  if accepted (analyze g) then
    exists v y ys, observe (execute g l i) = Done v y /\
      at_position xs i v /\ i64 v /\ represented w y ys
  else observe (execute g l i) = Denied (8,6) /\
       observe (simulate ActivationOnly g l i) = Denied (8,8).

Theorem decision_sound w l xs i :
  represented w l xs -> i64 i -> in_range xs i ->
  Forall (permission_result w l xs i) (map fst snapshots).
Proof.
  intros Rep Signed Range.
  assert (NotOutside : ~ outside xs i) by (unfold in_range,outside in *; lia).
  cbn [snapshots map fst]. constructor.
  - unfold permission_result. rewrite (proj1 (proj2 shared_accepts)).
    destruct (shared_correct _ _ _ _ Rep Signed) as [[Bad _]|[_ (v & Pos & Fit & Run)]].
    + contradiction.
    + exists v,l,xs. auto.
  - constructor.
    + unfold permission_result. rewrite (proj1 (proj2 live_conflicts)).
      exact (live_rejected _ _ _ _ Rep Signed Range).
    + constructor; [|constructor].
      unfold permission_result. rewrite (proj1 (proj2 after_accepts)).
      destruct (after_correct _ _ _ _ Rep Signed)
        as [[Bad _]|[_ (v & pre & z & y & Pos & Fit & _ & Run & Ok & _)]].
      * contradiction.
      * exists v,y,pre. auto.
Qed.

(* Static rejection is a whole-body property. On the selected early
   edge the execution model reaches no mutation or index operation. *)
Theorem early_return w l xs i :
  represented w l xs -> i64 i -> outside xs i ->
  Forall (fun g => observe (execute g l i) = Done (-1)%Z l) (map fst snapshots).
Proof.
  intros Rep Signed Bad.
  assert (No : ~ in_range xs i) by (unfold in_range,outside in *; lia).
  cbn [snapshots map fst]. constructor.
  - destruct (shared_correct _ _ _ _ Rep Signed) as [[_ H]|[H _]]; tauto.
  - constructor.
    + rewrite (proj1 (live_replay l i)).
      destruct (guard_cases _ _ _ i (Denied (8,6)) Rep) as [[_ H]|[H _]]; tauto.
    + constructor; [|constructor].
      destruct (after_correct _ _ _ _ Rep Signed) as [[_ H]|[H _]]; tauto.
Qed.
