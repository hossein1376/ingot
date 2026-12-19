(* Reuse addresses and symbolic roots while inspecting the concrete
   IDs, stored words, revocations, and exit reports. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import Bytes Storage Loans Machine CoreValues Checker JoinFacts JoinCheck JoinFlow
  LoopSolver Obligations LinearExit Linear Creation Regions Dynamic
  JoinExamples LoopExamples AutoExamples.
Import ListNotations.
Open Scope nat_scope.


Definition three := Limits 6 3 1.
Definition at_address (a : Z) : allocator := fun _ => Some a.
Definition give_up : region flow := Stop (Leave Failure Skip []).
Definition make_word :=
  TryNew 0 (-7) (Stop (Leave Success (move_to 1 0) [(1,Caller)])) give_up.

Definition construct offer w p :=
  match check_constructor three 0 p with
  | Some code => run_region offer w (initial_regs pair_layout 0) code
  | None => None
  end.

(* Unrelated live words in the caller's heap do not become inputs. *)
Example new_owner_returned :
  match construct (at_address 48) (pair_heap 1) make_word with
  | Some (Completed rep) =>
      outgoing rep = [Deliver Caller 2 48] /\ consumed rep = [] /\
      read_word (final_world rep) 2 0 48 = Some (-7)%Z /\
      read_word (final_world rep) 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example no_issue :
  forallb (fun a =>
    match construct (at_address a) (pair_heap 0) make_word with
    | Some (Completed rep) =>
        match reason rep, dispositions rep with
        | Failure, [] => fresh (final_world rep) =? 2
        | _, _ => false
        end
    | _ => false
    end) [0%Z; 16%Z; 32%Z; 41%Z; limit] = true.
Proof. vm_compute. reflexivity. Qed.

Definition run_two b offer k z p :=
  match check_dynamic b 2 p with
  | Some (code,_) => run_dynamic offer k (pair_heap z) (initial_regs pair_layout 2) code
  | None => None
  end.
Definition return_both why : region flow := Stop (Leave why Skip [(0,Caller); (1,Caller)]).
Definition work_then_free :=
  Seq (borrow_from 3 Shared 2)
    (Seq (copy_ref 4 3) (Seq (load_from 5 4) (One (Destroy 2)))).
Definition scratch_loop :=
  Dynamic (Continue Skip) 0
    (TryNew 2 63 (Continue work_then_free) (return_both Failure))
    (return_both Success).

Example one_root_many_trips :
  match run_two three (at_address 48) 4 1 scratch_loop with
  | Some (Paused w r ids) =>
      fresh w = 6 /\ ids = [2;3;4;5] /\ inventory r [0;1] = [0;1] /\
      r 5 = Some (Number 63) /\ slots w 2 = None /\ slots w 5 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Definition three_then_fail : allocator :=
  fun w => if fresh w <? 5 then Some 48%Z else None.

Example early_failure_after_successes :
  match run_two three three_then_fail 4 1 scratch_loop with
  | Some (Completed rep) =>
      reason rep = Failure /\ consumed rep = [2;3;4] /\
      outgoing rep = [Deliver Caller 0 16; Deliver Caller 1 32] /\ fresh (final_world rep) = 5
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example no_trip_no_birth :
  match run_two three (at_address 48) 1 0 scratch_loop with
  | Some (Completed rep) =>
      reason rep = Success /\ dispositions rep = [0;1] /\ fresh (final_world rep) = 2
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The carried owner is destroyed, then replaced at the same address.
   Local 1 must supply a different real allocation on the next visit. *)
Definition replace_item tail :=
  Dynamic (Continue Skip) 0
    (ThenDo (One (Destroy 1))
      (TryNew 1 42 (Continue tail) (Stop (Leave Failure Skip [(0,Caller)]))))
    (Stop (Leave Success (One (Destroy 0)) [(1,TransferTo 7)])).

Example replacement_transferred :
  match run_two small (at_address 32) 2 1
    (replace_item (Seq (op (Literal 2 0)) (write_to 0 2))) with
  | Some (Completed rep) =>
      reason rep = Success /\ consumed rep = [1;0] /\
      outgoing rep = [Deliver (TransferTo 7) 2 32] /\
      read_word (final_world rep) 1 0 32 = None /\
      read_word (final_world rep) 2 0 32 = Some 42%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example carried_through_many_replacements :
  match run_two small (at_address 32) 5 1 (replace_item Skip) with
  | Some (Paused w r ids) =>
      ids = [1;2;3;4;5] /\ inventory r [0;1] = [0;6] /\
      read_word w 5 0 32 = None /\ read_word w 6 0 32 = Some 42%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example replacement_denied :
  match run_two small (at_address 16) 1 1 (replace_item Skip) with
  | Some (Completed rep) =>
      reason rep = Failure /\ consumed rep = [1] /\ outgoing rep = [Deliver Caller 0 16]
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Both allocation sites have failure exits. The guard is itself fresh. *)
Definition build_pair :=
  Dynamic (TryNew 0 0 (Continue Skip) give_up) 0 (Continue Skip)
    (TryNew 1 19 (Stop (Leave Success Skip [(0,Caller);(1,TransferTo 8)]))
                 (Stop (Leave Failure (One (Destroy 0)) []))).

Example create_before_and_after :
  match check_dynamic small 0 build_pair with
  | Some (code,_) =>
      match run_dynamic (fun w => if fresh w =? 0 then Some 16%Z else Some 32%Z)
              1 vacant (initial_regs pair_layout 0) code with
      | Some (Completed rep) =>
          outgoing rep = [Deliver Caller 0 16; Deliver (TransferTo 8) 1 32]
      | _ => False
      end
  | _ => False
  end.
Proof. vm_compute. reflexivity. Qed.

Example failure_owns_earlier_success :
  match check_dynamic small 0 build_pair with
  | Some (code,_) =>
      match run_dynamic (at_address 16) 1 vacant (initial_regs pair_layout 0) code with
      | Some (Completed rep) =>
          reason rep = Failure /\ consumed rep = [0] /\ fresh (final_world rep) = 1
      | _ => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example reject_lost_birth :
  check_constructor small 0 (TryNew 0 7 (Stop (Leave Success Skip [])) give_up) = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_double_send :
  check_constructor small 0 (TryNew 0 7
    (Stop (Leave Success Skip [(0,Caller);(0,TransferTo 1)])) give_up) = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_missing_cleanup_on_failure :
  check_constructor small 1
    (TryNew 1 7 (Stop (Leave Success Skip [(0,Caller);(1,Caller)])) give_up) = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_phantom_on_failure :
  check_constructor small 0
    (TryNew 0 7 (Stop (Leave Success Skip [(0,Caller)])) (Stop (Leave Failure Skip [(0,Caller)]))) = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_back_edge_leak :
  check_dynamic three 2 (Dynamic (Continue Skip) 0
    (TryNew 2 63 (Continue Skip) (return_both Failure)) (return_both Success)) = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_exhausted_roots :
  check_dynamic small 2 scratch_loop = None.
Proof. vm_compute. reflexivity. Qed.
Example reject_invalid_initializer :
  check_constructor small 0 (TryNew 0 (2^63) (Stop (Leave Success Skip [(0,Caller)])) give_up) = None.
Proof. vm_compute. reflexivity. Qed.

(* A fresh owner and the old one can reach the same test. On success
   replace local 1 via a move. On failure preserve its original value. *)
Definition optional_upgrade :=
  Dynamic
    (TryNew 2 21 (Continue (Seq (One (Destroy 1)) (move_to 1 2))) (Continue Skip))
    0 (Continue Skip) (return_both Success).

Example join_old_and_new :
  match run_two three (at_address 48) 1 0 optional_upgrade,
        run_two three (fun _ => None) 1 0 optional_upgrade with
  | Some (Completed yes), Some (Completed no) =>
      consumed yes = [1] /\ outgoing yes = [Deliver Caller 0 16; Deliver Caller 2 48] /\
      consumed no = [] /\ outgoing no = [Deliver Caller 0 16; Deliver Caller 1 32]
  | _, _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Allocation must preserve an existing loan until its last use. *)
Definition preserve_loan :=
  ThenDo (borrow_from 1 Shared 0)
    (TryNew 2 7
      (Stop (Leave Success (Seq (load_from 3 1) (One (Destroy 2))) [(0,Caller)]))
      (Stop (Leave Failure (load_from 3 1) [(0,Caller)]))).
Example existing_alias_survives :
  match check_constructor small 1 preserve_loan with
  | Some code =>
      match run_region (at_address 48) (pair_heap 5) (initial_regs pair_layout 1) code with
      | Some (Completed rep) =>
          consumed rep = [2] /\ outgoing rep = [Deliver Caller 0 16]
      | _ => False
      end
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.

Example reject_stale_alias_after_reuse :
  check_constructor small 1
    (ThenDo (Seq (borrow_from 1 Shared 0) (Seq (One (Close 1)) (One (Destroy 0))))
      (TryNew 0 42 (Stop (Leave Success (load_from 2 1) [(0,Caller)])) give_up)) = None.
Proof. vm_compute. reflexivity. Qed.
