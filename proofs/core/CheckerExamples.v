(* Executable acceptance, rejection and scheduling tests. Local 0 initially
   owns one initialized i64. All loans and end counts are inferred. *)
From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames CoreValues Checker Liveness Bodies.
Import ListNotations.
Open Scope nat_scope.

Definition sequence (ops : list instruction) b := fold_right Do b ops.
Definition accepts b := match check b with Some _ => true | None => false end.
Definition peek d x := Copy d (Through x).
Definition lend d m x := Borrow d m (Through x).
Definition put x v := Assign (Through x) v.

Example move_transfers_owner :
  accepts (sequence [Move 1 (Local 0); peek 2 1] (Finish 1)) = true.
Proof. reflexivity. Qed.
Example moved_source_denied :
  check (sequence [Move 1 (Local 0); peek 2 0] (Finish 1)) = None.
Proof. reflexivity. Qed.
Example moved_destination_reusable :
  accepts (sequence [Move 1 (Local 0); Move 0 (Local 1)] (Finish 0)) = true.
Proof. reflexivity. Qed.
Example no_owner_copy : check (Do (Copy 1 (Local 0)) (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_owner_overwrite : check (Do (Literal 0 7) (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_move_through : check (Do (Move 1 (Through 0)) (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_exclusive_copy :
  check (sequence [lend 1 Exclusive 0; Copy 2 (Local 1)] (Finish 0)) = None.
Proof. reflexivity. Qed.
Example move_unique_reference :
  accepts (sequence [lend 1 Exclusive 0; Move 2 (Local 1);
                     Literal 3 24; put 2 3] (Finish 0)) = true.
Proof. reflexivity. Qed.
Example no_move_with_child :
  check (sequence [lend 1 Shared 0; Move 2 (Local 0); peek 3 1] (Finish 2)) = None.
Proof. reflexivity. Qed.
Example no_forged_pointer :
  check (sequence [Literal 1 16; peek 2 1] (Finish 0)) = None.
Proof. reflexivity. Qed.
Example missing_local : check (Do (peek 2 1) (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_exit_by_child : check (Do (lend 1 Exclusive 0) (Finish 1)) = None.
Proof. reflexivity. Qed.
Example no_shared_write :
  check (sequence [lend 1 Shared 0; Literal 2 42; put 1 2] (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_shared_upgrade :
  check (sequence [lend 1 Shared 0; lend 2 Exclusive 1] (Finish 0)) = None.
Proof. reflexivity. Qed.
Example no_out_of_range_literal :
  check (Do (Literal 1 (2^63)%Z) (Finish 0)) = None.
Proof. reflexivity. Qed.

(* Same operations, different order. Copying a shared handle keeps the
   original loan live until the last use of the copy. *)
Definition alias_prefix := [lend 1 Shared 0; Copy 2 (Local 1); Literal 3 5].
Definition good_alias := sequence (alias_prefix ++ [peek 4 2; put 0 3]) (Finish 0).
Definition bad_alias := sequence (alias_prefix ++ [put 0 3; peek 4 2]) (Finish 0).

Example after_last_use :
  check good_alias =
    Some (RunAt 0 (lend 1 Shared 0)
           (RunAt 0 (Copy 2 (Local 1))
            (RunAt 0 (Literal 3 5)
             (RunAt 0 (peek 4 2)
              (RunAt 1 (put 0 3) (ExitAt 0 0)))))).
Proof. reflexivity. Qed.
Example before_last_use : check bad_alias = None.
Proof. reflexivity. Qed.

Example child_keeps_parent :
  check (sequence [lend 1 Exclusive 0; lend 2 Shared 1; peek 3 2] (Finish 0)) =
    Some (RunAt 0 (lend 1 Exclusive 0) (RunAt 0 (lend 2 Shared 1)
      (RunAt 0 (peek 3 2) (ExitAt 2 0)))).
Proof. reflexivity. Qed.
Example suspended_parent_denied :
  check (sequence [lend 1 Exclusive 0; lend 2 Shared 1; peek 3 1; peek 4 2]
                   (Finish 0)) = None.
Proof. reflexivity. Qed.
Example parent_resumes_after_child :
  accepts (sequence [lend 1 Exclusive 0; lend 2 Shared 1; peek 3 2; put 1 3]
                     (Finish 0)) = true.
Proof. reflexivity. Qed.
Example overwrite_kills_old_reference :
  check (sequence [lend 1 Shared 0; Literal 1 8; put 0 1] (Finish 0)) =
    Some (RunAt 0 (lend 1 Shared 0) (RunAt 1 (Literal 1 8)
           (RunAt 0 (put 0 1) (ExitAt 0 0)))).
Proof. reflexivity. Qed.

(* The input word determines the arm. The loan must reach the branch,
   then ends before the write on one arm and after the read on the other. *)
Definition branching :=
  sequence [peek 1 0; lend 2 Shared 0]
    (IfZero 1 (Do (put 0 1) (Finish 0)) (Do (peek 3 2) (Finish 0))).
Example branch_local_ends :
  check branching = Some (RunAt 0 (peek 1 0) (RunAt 0 (lend 2 Shared 0)
    (TestAt 0 1 (RunAt 1 (put 0 1) (ExitAt 0 0)) (RunAt 0 (peek 3 2) (ExitAt 1 0))))).
Proof. reflexivity. Qed.
Example both_arms_required :
  check (Do (Literal 1 0) (IfZero 1 (Finish 0) bad_alias)) = None.
Proof. reflexivity. Qed.
Example one_arm_still_reads :
  check (sequence [peek 1 0; lend 2 Shared 0; put 0 1]
    (IfZero 1 (Finish 0) (Do (peek 3 2) (Finish 0)))) = None.
Proof. reflexivity. Qed.

Definition replay (b : body) (z : Z) :=
  match check b, perform (reserve vacant 16 8) 0 0 (Store 16 z) with
  | Some q, Some w =>
      match evaluate 0 w (entry_values 0 16) q with
      | Some t => match slots t 0 with None => true | Some _ => false end
      | None => false
      end
  | _, _ => false
  end.
Example run_zero : replay branching 0 = true.
Proof. reflexivity. Qed.
Example run_nonzero : replay branching (-7) = true.
Proof. reflexivity. Qed.
Example run_alias : replay good_alias 42 = true.
Proof. reflexivity. Qed.

(* Negative control on the evaluator itself. Suppress the inferred end
   before the store. The existing loan machine rejects the write. *)
Example missing_end_faults :
  let q := RunAt 0 (lend 1 Shared 0) (RunAt 0 (Copy 2 (Local 1))
    (RunAt 0 (Literal 3 5) (RunAt 0 (peek 4 2)
      (RunAt 0 (put 0 3) (ExitAt 1 0))))) in
  exists w, perform (reserve vacant 16 8) 0 0 (Store 16 42) = Some w /\
    erase q = good_alias /\ evaluate 0 w (entry_values 0 16) q = None.
Proof. eexists. repeat split; reflexivity. Qed.
