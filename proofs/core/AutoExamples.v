(* Source examples contain no Close or EndScope. All release operations
   below are inferred. Check the emitted plans and concrete executions. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops Backward Endings Scheduled AutoLoop JoinExamples LoopExamples.
Import ListNotations.
Open Scope nat_scope.

Definition free_pair := Seq (One (Destroy 0)) (One (Destroy 1)).
Definition copy_ref d x := op (Copy d (Local x)).
Definition execute_auto k z pre p :=
  match automatic small 2 pre p [] with
  | Some (q,_) => run_plan k (pair_heap z) (initial_regs pair_layout 2) q
  | None => None
  end.

(* The child is last named when copied, but its alias is needed until
   the load. Only the child ends there. The parent is used again on the
   next trip, and ends on the exit edge. *)
Definition child_body :=
  Seq (borrow_from 3 Shared 2) (Seq (copy_ref 4 3)
    (Seq (load_from 5 4) (write_to 2 5))).
Definition child_loop := While 0 child_body free_pair.

Example child_then_parent :
  match automatic small 2 parent child_loop [] with
  | Some (q,c) =>
      iteration q =
        Follow (Execute [] (Plain (Borrow 3 Shared (Through 2))) [])
          (Follow (Execute [] (Plain (Copy 4 (Local 3))) [])
            (Follow (Execute [] (Plain (Copy 5 (Through 4))) [(1,1)])
                    (Execute [] (Plain (Assign (Through 2) 5)) []))) /\
      continuation q =
        Follow (Execute [(1,0)] (Destroy 0) []) (Execute [] (Destroy 1) []) /\
      origin_set (invariant c) 2 = [(1,1)] /\ status (invariant c 4) = Moved
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example parent_resumes_each_time :
  match execute_auto 3 1 parent child_loop with
  | Some (AtHeader,w,r) =>
      r 4 = Some (Handle 1 32 4) /\ read_word w 1 4 32 = None /\
      read_word w 1 1 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example parent_ends_even_on_zero_trips :
  match execute_auto 1 0 parent child_loop with
  | Some (Exited,w,_) => slots w 0 = None /\ slots w 1 = None
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.

(* Checking just one trip would end the shared loan before the store.
   The next iteration still needs it through a copy. *)
Definition carried_copy := Seq (borrow_from 2 Shared 1) (copy_ref 3 2).
Definition use_then_store := Seq (load_from 4 3) (write_to 1 4).
Definition conflict_next := While 0 use_then_store free_pair.

Example later_trip_blocks_store :
  match schedule 6 (Seq carried_copy use_then_store) [] (inputs 2) with
  | Some _ => In 3 (live_header conflict_next []) /\
              automatic small 2 carried_copy conflict_next [] = None
  | None => False
  end.
Proof. vm_compute. intuition. Qed.

(* A fresh definition in the next iteration kills the old value.
   No child needs to cross the header. *)
Definition replace_each := While 0
  (Seq (borrow_from 2 Shared 1) (Seq (load_from 3 2) (write_to 1 3))) free_pair.

Example redefinition_kills_old_value :
  match automatic (Limits 4 2 0) 2 Skip replace_each [] with
  | Some (_,c) => ~ In 2 (live_header replace_each []) /\ status (invariant c 2) = Moved
  | None => False
  end.
Proof. vm_compute. intuition discriminate. Qed.

(* A branch uses the loan on one arm and writes through its owner on
   the other. Releasing before the fork would invalidate the load.
   Waiting for the join would block the store. *)
Definition branch_body := Seq (borrow_from 2 Shared 1)
  (Seq (op (Literal 3 55)) (Fork 3 (load_from 4 2) (write_to 1 3))).
Definition branch_loop := While 0 branch_body free_pair.

Example separate_edges :
  match automatic small 2 Skip branch_loop [] with
  | Some (q,_) =>
      iteration q =
        Follow (Execute [] (Plain (Borrow 2 Shared (Through 1))) [])
          (Follow (Execute [] (Plain (Literal 3 55)) [])
            (Choose 3 (Execute [] (Plain (Copy 4 (Through 2))) [(1,0)])
                      (Execute [(1,0)] (Plain (Assign (Through 1) 3)) [])))
  | None => False
  end.
Proof. vm_compute. reflexivity. Qed.

Example store_on_second_arm :
  match execute_auto 2 1 Skip branch_loop with
  | Some (AtHeader,w,_) => read_word w 1 0 32 = Some 55%Z
  | _ => False
  end.
Proof. vm_compute. reflexivity. Qed.

(* The guard is a copy of a shared loan on either root. Both roots
   need protection at the join. After the final read, exactly one of
   the two emitted operations has a concrete loan to end. *)
Definition joined_copy := Seq (choose Shared) (copy_ref 4 3).
Definition joined_loop := While 4 Skip (Seq (load_from 5 4) free_pair).

Example both_origins_survive :
  match automatic small 2 joined_copy joined_loop [] with
  | Some (q,c) =>
      origin_set (invariant c) 4 = [(0,1);(1,1)] /\
      origin_set (invariant c) 3 = [] /\
      continuation q =
        Follow (Execute [] (Plain (Copy 5 (Through 4))) [(0,0);(1,0)])
          (Follow (Execute [] (Destroy 0) []) (Execute [] (Destroy 1) []))
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example joined_exit_frees_both :
  match execute_auto 1 0 joined_copy joined_loop with
  | Some (Exited,w,r) => r 5 = Some (Number 0) /\ slots w 0 = None /\ slots w 1 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example joined_guard_live_after_three_trips :
  match execute_auto 3 1 joined_copy joined_loop with
  | Some (AtHeader,w,r) => test_word w r 4 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. reflexivity. Qed.

(* Neither the body nor the guard reads the copy, but a later exit
   could still need it. The same holds for an external live-out. *)
Definition write_loop finish := While 0 (Seq (op (Literal 4 0)) (write_to 1 4)) finish.
Example exit_or_external_use_blocks_store :
  automatic small 2 carried_copy (write_loop (load_from 5 3)) [] = None /\
  automatic small 2 carried_copy (write_loop Skip) [3] = None /\
  match automatic small 2 carried_copy (write_loop Skip) [] with
  | Some _ => True
  | None => False
  end.
Proof. vm_compute. auto. Qed.

Example live_owner_cannot_be_forgotten :
  automatic small 2 Skip (While 0 (op (Literal 1 0)) Skip) [] = None.
Proof. vm_compute. reflexivity. Qed.

(* No future instruction names the parent. The child's path alone
   keeps both loans, so a store through the owner is still forbidden. *)
Definition carried_child := Seq parent (borrow_from 3 Shared 2).
Example reborrow_keeps_unnamed_parent :
  match automatic (Limits 6 2 2) 2 carried_child (While 3 Skip free_pair) [] with
  | Some (_,c) => status (invariant c 2) = Moved /\
                  origin_set (invariant c) 3 = [(1,2);(1,1)] /\
                  automatic (Limits 6 2 2) 2 carried_child conflict_next [] = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The guard changes allocation on each trip. The second pass sees
   both alternatives, including the loan moved through temporary 4. *)
Definition two_views := Seq (borrow_from 2 Shared 0) (borrow_from 3 Shared 1).
Definition rotate := Seq (move_to 4 2) (Seq (move_to 2 3) (move_to 3 4)).
Definition rotate_loop := While 2 rotate free_pair.

Example growing_header_keeps_both :
  match automatic small 2 two_views rotate_loop [] with
  | Some (_,c) =>
      In (0,1) (origin_set (invariant c) 2) /\
      In (1,1) (origin_set (invariant c) 2) /\
      status (invariant c 4) = Moved
  | None => False
  end.
Proof. vm_compute. intuition. Qed.

Example changing_guard_runs :
  match execute_auto 3 1 two_views rotate_loop with
  | Some (AtHeader,w,r) => test_word w r 2 = Some 77%Z /\ test_word w r 3 = Some 1%Z
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.
