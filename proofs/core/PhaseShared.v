From Stdlib Require Import List ZArith.
Require Import Storage PhaseSyntax PhaseData PhaseFlow PhaseCheck.
Import ListNotations.
Open Scope nat_scope.
Theorem shared_claims : analyze shared_len = shared_len_claims.
Proof. vm_compute. reflexivity. Qed.

Require Import ListGrowth ListReceiver PhaseTypes PhaseExec.
Theorem shared_accepts :
  supported shared_len = true /\ accepted (analyze shared_len) = true /\
  issues shared_len = [] /\
  held_at shared_len 4 5 0 = Some [4] /\ held_at shared_len 4 5 1 = Some [10] /\
  held_at shared_len 2 0 0 = Some [] /\ held_at shared_len 3 0 0 = Some [4] /\
  held_at shared_len 8 9 0 = Some [4] /\ held_at shared_len 8 10 0 = Some [].
Proof. vm_compute. repeat split. Qed.

Require Import ReadAt ListBorrow PhaseContracts.

Theorem shared_replay l i :
  PhaseExec.execute shared_len l i = guarded l i (indexed l i (fun v => Done v l)).
Proof. reflexivity. Qed.

Theorem shared_correct w l xs i :
  represented w l xs -> i64 i ->
  (outside xs i /\ observe (PhaseExec.execute shared_len l i) = Done (-1)%Z l) \/
  (in_range xs i /\ exists v, at_position xs i v /\ i64 v /\
    observe (PhaseExec.execute shared_len l i) = Done v l).
Proof.
  intros Rep Signed. rewrite shared_replay.
  destruct (guard_cases _ _ _ i (indexed l i (fun v => Done v l)) Rep)
    as [Bad|[Range Run]]; [now left|].
  right. split; [exact Range|].
  destruct (actual_read _ _ _ _ (fun v => Done v l) Rep Range)
    as (v & Pos & Fit & _ & Read).
  exists v. rewrite Run, Read. auto.
Qed.
