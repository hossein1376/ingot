(* Two distinct owner inputs, a zero or nonzero first word, and
   separately checked terminal paths. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit Linear
  JoinExamples LoopExamples AutoExamples.
Import ListNotations.
Open Scope nat_scope.

Definition try_pair k z prog :=
  match check_linear small 2 prog with
  | Some (code,_) => run_linear k (pair_heap z) (initial_regs pair_layout 2) code
  | None => None
  end.
Definition accepts_pair prog :=
  match check_linear small 2 prog with Some _ => true | None => false end.

(* Remember the input flag and reset it on the first trip. Zero goes
   directly to success. Nonzero exits through the failure arm. *)
Definition flagged e :=
  ProgramBody (Seq (load_from 2 0) (op (Literal 3 0))) (While 0 (write_to 0 3) Skip) e.
Definition commit_item := Leave Success (One (Destroy 0)) [(1,TransferTo 17)].
Definition return_item :=
  Leave Failure (Seq (move_to 4 1) (One (Destroy 0))) [(4,Caller)].
Definition send_or_return := flagged (Select 2 commit_item return_item).

Example delivered_on_success :
  match try_pair 1 0 send_or_return with
  | Some (Completed rep) =>
      reason rep = Success /\ consumed rep = [0] /\
      outgoing rep = [Deliver (TransferTo 17) 1 32] /\
      slots (final_world rep) 0 = None /\ read_word (final_world rep) 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example returned_on_failure :
  match try_pair 2 8 send_or_return with
  | Some (Completed rep) =>
      reason rep = Failure /\ consumed rep = [0] /\
      outgoing rep = [Deliver Caller 1 32] /\ read_word (final_world rep) 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The resource may be destroyed on just one arm. Requiring identical
   dispositions on both would reject this program. *)
Definition consume_or_send := flagged (Select 2
  (Leave Success (One (Destroy 1)) [(0,Caller)])
  (Leave Failure Skip [(0,Caller); (1,TransferTo 8)])).

Example different_dispositions :
  match try_pair 1 0 consume_or_send, try_pair 2 9 consume_or_send with
  | Some (Completed a), Some (Completed b) =>
      consumed a = [1] /\ outgoing a = [Deliver Caller 0 16] /\
      consumed b = [] /\ outgoing b = [Deliver Caller 0 16; Deliver (TransferTo 8) 1 32]
  | _, _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The failure arm loses one owner. Reject the program even for an
   input that would take the success arm. *)
Example leak_only_on_failure :
  accepts_pair (flagged (Select 2 commit_item (Leave Failure (One (Destroy 0)) []))) = false.
Proof. vm_compute. reflexivity. Qed.

Definition closing tail sends := flagged (Leave Success tail sends).
Example twice_to_different_destinations :
  accepts_pair (closing Skip [(0,Caller);(0,TransferTo 3)]) = false.
Proof. vm_compute. reflexivity. Qed.
Example destroy_then_return :
  accepts_pair (closing (One (Destroy 1)) [(0,Caller);(1,Caller)]) = false.
Proof. vm_compute. reflexivity. Qed.
Example destroy_twice :
  accepts_pair (closing (Seq free_pair (One (Destroy 0))) []) = false.
Proof. vm_compute. reflexivity. Qed.
Example borrow_cannot_discharge :
  accepts_pair (closing (borrow_from 4 Shared 1) [(0,Caller);(4,TransferTo 8)]) = false.
Proof. vm_compute. reflexivity. Qed.
Example owner_move_is_not_consumption :
  accepts_pair (closing (move_to 4 1) [(0,Caller)]) = false.
Proof. vm_compute. reflexivity. Qed.
Example copied_owner_cannot_supply_output :
  accepts_pair (closing (copy_ref 4 1) [(0,Caller);(4,Caller)]) = false.
Proof. vm_compute. reflexivity. Qed.

(* Moving two owners through a temporary permutes their real identities
   while restoring the required set of locals on the back edge. *)
Definition swapped_returns :=
  ProgramBody Skip (While 1 swap_words Skip) (Leave Success Skip [(0,Caller);(1,TransferTo 9)]).
Example identified_by_allocation :
  match try_pair 2 0 swapped_returns with
  | Some (Completed rep) =>
      outgoing rep = [Deliver Caller 1 32; Deliver (TransferTo 9) 0 16]
  | _ => False
  end.
Proof. vm_compute. reflexivity. Qed.

Definition spent_before_loop :=
  ProgramBody (One (Destroy 1)) (While 0 Skip Skip) (Leave Success Skip [(0,Caller)]).
Example paused_with_owner :
  match try_pair 4 1 spent_before_loop with
  | Some (Paused w r ids) => ids = [1] /\ r 0 = Some (Handle 0 16 0) /\ slots w 1 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.
Example earlier_destruction_counted :
  match try_pair 1 0 spent_before_loop with
  | Some (Completed rep) => consumed rep = [1] /\ outgoing rep = [Deliver Caller 0 16]
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.
Example back_edge_spends_owner :
  accepts_pair (ProgramBody Skip (While 0 (One (Destroy 1)) Skip)
    (Leave Success Skip [(0,Caller)])) = false.
Proof. vm_compute. reflexivity. Qed.

(* Cleanup must end the loan only after the copy's last use. *)
Definition handoff_after_read := closing
  (Seq (borrow_from 2 Shared 1) (Seq (copy_ref 4 2) (Seq (load_from 5 4) (One (Destroy 0)))))
  [(1,TransferTo 9)].
Example handoff_gets_resumed_owner :
  match try_pair 1 0 handoff_after_read with
  | Some (Completed rep) =>
      outgoing rep = [Deliver (TransferTo 9) 1 32] /\
      read_word (final_world rep) 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. split; reflexivity. Qed.

(* No loop is needed to check an exit contract. The same cleanup rules
   work with no resources and with different outcomes on the two arms. *)
Example nothing_owed :
  check_direct 0 0 Skip (Leave Success Skip []) =
  Some (EmptyBlock [],Leave Success (EmptyBlock []) []).
Proof. reflexivity. Qed.

Example direct_failure_returns :
  match check_direct 6 2 (load_from 2 0) (Select 2 commit_item return_item) with
  | Some (q,final) =>
      match run_direct (pair_heap 12) (initial_regs pair_layout 2) q final with
      | Some rep => reason rep = Failure /\ outgoing rep = [Deliver Caller 1 32]
      | None => False
      end
  | None => False
  end.
Proof. vm_compute. split; reflexivity. Qed.

Example direct_leak_on_one_arm :
  check_direct 6 2 (load_from 2 0) (Select 2 commit_item (Leave Failure Skip [(1,Caller)]))
    = None.
Proof. vm_compute. reflexivity. Qed.

(* The second arm moves owner 1 and then tries to hand it off twice,
   leaving owner 0 behind. Counting output positions alone would miss it. *)
Example branch_cannot_hide_lost_owner :
  check_direct 6 2 (Seq (load_from 2 0) (Fork 2 (move_to 4 0) (move_to 4 1)))
    (Leave Success Skip [(4,Caller);(1,TransferTo 3)]) = None.
Proof. vm_compute. reflexivity. Qed.

Example both_arms_preserve_owners :
  match check_direct 6 2 (Seq (load_from 3 0) (Fork 3 Skip swap_words))
          (Leave Success Skip [(0,Caller); (1,TransferTo 3)]) with
  | Some (q,final) =>
      match run_direct (pair_heap 0) (initial_regs pair_layout 2) q final,
            run_direct (pair_heap 1) (initial_regs pair_layout 2) q final with
      | Some left_exit, Some right_exit =>
          dispositions left_exit = [0;1] /\ dispositions right_exit = [1;0]
      | _, _ => False
      end
  | None => False
  end.
Proof. vm_compute. split; reflexivity. Qed.
