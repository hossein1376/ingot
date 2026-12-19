(* Executable regressions on the two-word heap from JoinExamples. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops JoinExamples.
Import ListNotations.
Open Scope nat_scope.

Definition small := Limits 6 2 1.

Definition check_pair pre p :=
  match analyze (inputs 2) pre with
  | Some G => check_loop small (compress G) p
  | None => None
  end.
Definition run_pair k z pre p :=
  match execute_pair z pre with
  | Some (t,v) => run_loop k t v p
  | None => None
  end.

(* The parent in 2 lives around the loop. Each trip borrows a new child
   and copies it. Close invalidates both child bindings before re-entry. *)
Definition parent := borrow_from 2 Exclusive 1.
Definition round_trip := Seq (borrow_from 3 Shared 2)
  (Seq (op (Copy 4 (Local 3))) (One (Close 3))).
Definition recycle := While 0 round_trip (Seq (One (Close 2)) cleanup).

Example carried_parent :
  match check_pair parent recycle with
  | Some c => origin_set (invariant c) 2 = [(1,1)] /\
              status (invariant c 3) = Moved /\ status (invariant c 4) = Moved
  | None => False
  end.
Proof. repeat split; reflexivity. Qed.

Example fresh_each_trip :
  match run_pair 5 1 parent recycle with
  | Some (AtHeader,w,r) =>
      option_map (fun c => next_loan (ledger c)) (slots w 1) = Some 7 /\
      r 2 = Some (Handle 1 32 1) /\ r 4 = Some (Handle 1 32 6) /\
      read_word w 1 6 32 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example zero_trips :
  match run_pair 1 0 parent recycle with
  | Some (Exited,w,_) => slots w 0 = None /\ slots w 1 = None
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.

(* A genuinely growing header. After a swap either owner can be the
   guard, and a common exit can read the other one. *)
Definition swap_words := Seq (move_to 2 0) (Seq (move_to 0 1) (move_to 1 2)).
Definition swap_loop := While 1 swap_words (load_from 3 0).

Example both_owners_at_header :
  match check_pair Skip swap_loop with
  | Some c => In (Points 0 [] 1 []) (invariant c 1) /\
              In (Points 1 [] 1 []) (invariant c 1) /\ status (invariant c 1) = Init
  | None => False
  end.
Proof. vm_compute. intuition. Qed.
Example second_test_exits :
  match run_pair 2 0 Skip swap_loop with
  | Some (Exited,_,r) => r 3 = Some (Number 77)
  | _ => False
  end.
Proof. vm_compute. reflexivity. Qed.

(* The first trip succeeds. Rechecking from the enlarged header catches
   the double free and the independent evaluator denies the second trip. *)
Definition twice := While 0 (One (Destroy 1)) Skip.
Example second_trip_fails :
  succeeds (inputs 2) (body twice) = true /\
  infer small (inputs 2) (body twice) = Rejected /\
  run_pair 2 1 Skip twice = None.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Both the old and new shared borrow have static identity (1,1).
   Only the new register holds a live tag. The guard is set to zero so
   the stale read really is attempted at the next test. *)
Definition saved := Seq (borrow_from 2 Shared 1)
  (Seq (op (Copy 3 (Local 2))) (op (Literal 4 0))).
Definition replace_child := Seq (One (Close 2))
  (Seq (borrow_from 2 Shared 1) (write_to 0 4)).
Definition use_child x := While 0 replace_child (load_from 5 x).

Example old_copy_stays_dead :
  match check_pair saved (use_child 2) with
  | Some c => status (invariant c 3) = Maybe /\
              origin_set (invariant c) 2 = [(1,1)] /\
              check_pair saved (use_child 3) = None /\
              run_pair 2 1 saved (use_child 3) = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example replacement_reads :
  match run_pair 2 1 saved (use_child 2) with
  | Some (Exited,_,r) => r 2 = Some (Handle 1 32 2) /\
                         r 3 = Some (Handle 1 32 1) /\ r 5 = Some (Number 77)
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example insufficient_depth :
  infer (Limits 4 2 0) (inputs 2) (borrow_from 2 Shared 1) = OverLimit.
Proof. reflexivity. Qed.
Example cannot_read_untracked_guard :
  check_loop (Limits 1 2 0) (inputs 2) (While 1 Skip Skip) = None.
Proof. reflexivity. Qed.

(* The body stays valid on its own, but invalidates the next guard. *)
Definition borrow_guard := borrow_from 2 Shared 1.
Definition dead_guard := While 2 (One (EndScope 1)) Skip.
Example check_guard_after_stabilizing :
  match analyze (inputs 2) borrow_guard with
  | Some G =>
      match infer small (compress G) (body dead_guard) with
      | Converged h => status (header small h 2) = Maybe /\
                       check_pair borrow_guard dead_guard = None /\
                       run_pair 2 1 borrow_guard dead_guard = None
      | _ => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example move_on_back_edge :
  succeeds (inputs 2) (move_to 2 1) = true /\
  infer small (inputs 2) (move_to 2 1) = Rejected.
Proof. split; reflexivity. Qed.
