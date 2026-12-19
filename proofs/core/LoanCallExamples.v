(* Borrow two different allocations. Both receive tag 1. Only their
   allocation IDs distinguish them. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Machine Frames LinearExit LoanContracts LoanBodies LoanRouting
  LoanLinks LoanParents BorrowedCalls Contracts CallInputs JoinExamples CreationExamples CallExamples.
Import ListNotations.
Open Scope nat_scope.

Definition pair_loans z :=
  match lend_view (pair_heap z) 0 16 0 Shared with
  | Some (t,v) =>
      match lend_view t 1 32 0 Exclusive with
      | Some (u,x) => Some (u,[v;x])
      | None => None
      end
  | None => None
  end.

Lemma pair_loans_ready z :
  i64 z -> exists w vs, pair_loans z = Some (w,vs) /\
    ready_views w vs /\ map view_mode vs = [Shared;Exclusive].
Proof.
  intros Z. destruct (pair_ready z Z) as [_ Inputs].
  assert (F : frame (pair_heap z) 0 16 1 []) by exact (Inputs 0 ltac:(lia)).
  assert (G : frame (pair_heap z) 1 32 1 []) by exact (Inputs 1 ltac:(lia)).
  destruct (lend_view_sound _ _ _ _ _ Shared F (fun _ => eq_refl))
    as (t & L & A & _ & _ & K).
  pose proof (same_frame _ _ _ _ _ _ (frame_safe _ _ _ _ _ A) (K 1 ltac:(lia)) G) as B.
  destruct (lend_view_sound _ _ _ _ _ Exclusive B (fun _ => eq_refl))
    as (u & R & H & _ & _ & J).
  pose proof (frame_safe _ _ _ _ _ H) as S.
  unfold pair_loans. cbn [key] in L, R. rewrite L, R.
  eexists. eexists. split; [reflexivity|]. split; [|reflexivity].
  split; [exact S|]. split.
  - repeat constructor; cbn [In]; intuition discriminate.
  - constructor.
    + exists 2,[]. exact (same_frame _ _ _ _ _ _ S (J 0 ltac:(lia)) A).
    + constructor; [now exists 2,[]|constructor].
Qed.

Definition save_sig := LoanContract [Shared;Exclusive]
  (Some [Retain 7;ReturnLoan]) (Some [ReturnLoan;Release]).
Definition save_body :=
  Decide 0 (FinishViews Success [Retain 7;ReturnLoan])
           (FinishViews Failure [ReturnLoan;Release]).

Theorem save_checked : checks_loans save_sig (eval_loans save_body).
Proof. apply checked_loan_body. reflexivity. Qed.

Definition after_save_sig why :=
  match why with
  | Success => LoanContract [Exclusive] None (Some [Release])
  | Failure => LoanContract [Shared] (Some [Release]) None
  end.
Definition after_save why :=
  match why with
  | Success => WriteView 0 88 (FinishViews Failure [Release])
  | Failure => FinishViews Success [Release]
  end.

Definition whole_sig := LoanContract [Shared;Exclusive]
  (Some [Release;Release]) (Some [Retain 7;Release]).
Definition save_then_finish :=
  call_with_loans (eval_loans save_body) (fun why => eval_loans (after_save why)).

Theorem save_then_finish_checked : checks_loans whole_sig save_then_finish.
Proof.
  apply (loan_call_rule _ save_sig after_save_sig); [reflexivity|exact save_checked|].
  intros why ds _. apply checked_loan_body. now destruct why.
Qed.

Definition try_loans (f : loan_proc) z :=
  match pair_loans z with
  | Some (w,vs) => option_map (pair vs) (f w vs)
  | None => None
  end.

Example return_only_the_second :
  match try_loans (eval_loans save_body) 0 with
  | Some (vs,r) =>
      outcome r = Success /\ receive Caller vs (actions r) = [ViewArg 1 32 1 Exclusive] /\
      receive (TransferTo 7) vs (actions r) = [ViewArg 0 16 1 Shared] /\
      receive (TransferTo 8) vs (actions r) = [] /\
      read_word (loan_world r) 0 0 16 = None /\ read_word (loan_world r) 1 0 32 = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example failure_releases_only_the_second :
  match try_loans (eval_loans save_body) 9 with
  | Some (vs,r) =>
      outcome r = Failure /\ receive Caller vs (actions r) = [ViewArg 0 16 1 Shared] /\
      receive (TransferTo 7) vs (actions r) = [] /\
      read_word (loan_world r) 0 1 16 = Some 9%Z /\ read_word (loan_world r) 1 1 32 = None /\
      read_word (loan_world r) 1 0 32 = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example retention_survives_later_failure :
  match try_loans save_then_finish 0 with
  | Some (vs,r) =>
      let t := loan_world r in
      outcome r = Failure /\ actions r = [Retain 7;Release] /\
      receive Caller vs (actions r) = [] /\
      read_word t 1 0 32 = Some 88%Z /\ read_word t 1 1 32 = None /\
      read_word t 0 1 16 = Some 0%Z /\ perform t 0 0 (Free 16) = None /\
      release_received Caller vs r = Some t /\
      match release_received (TransferTo 7) vs r with
      | Some u => read_word u 0 1 16 = None /\ read_word u 0 0 16 = Some 0%Z
      | None => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example recovery_releases_both :
  match try_loans save_then_finish 9 with
  | Some (_,r) => outcome r = Success /\ actions r = [Release;Release] /\
      read_word (loan_world r) 0 0 16 = Some 9%Z /\ read_word (loan_world r) 1 0 32 = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Failure may still include a write. A scoped call releases on both
   outcomes and can be used by the ordinary ownership linker. *)
Definition change_sig := LoanContract [Exclusive] (Some [Release]) (Some [Release]).
Definition change_body :=
  Decide 0 (FinishViews Success [Release]) (WriteView 0 29 (FinishViews Failure [Release])).
Definition change_proc := scoped_call Exclusive (eval_loans change_body).
Theorem change_checked : implements (scoped_signature change_sig) change_proc.
Proof.
  apply scoped_call_sound; [apply checked_loan_body| |apply check_scope_spec]; reflexivity.
Qed.

Example failure_after_write :
  match change_proc (fun _ => None) 0 (pair_heap 1) [Deliver Caller 0 16] with
  | Some (Finished r) =>
      reason r = Failure /\ outgoing r = [Deliver Caller 0 16] /\
      read_word (final_world r) 0 0 16 = Some 29%Z /\
      read_word (final_world r) 0 1 16 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example nested_parent_resumes :
  match lend_view (pair_heap 1) 0 16 0 Exclusive with
  | Some (w,_) =>
      match lend_and_call (eval_loans (FinishViews Success [Release])) w 0 16 1 Shared with
      | Some (v,r) =>
          v = ViewArg 0 16 2 Shared /\ read_word (loan_world r) 0 2 16 = None /\
          read_word (loan_world r) 0 1 16 = Some 1%Z /\ read_word (loan_world r) 0 0 16 = None
      | None => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Reuse the independently checked submit operation from CallExamples.
   The item moves into submit. Its companion loan stays separate from
   the receipt and the item even on allocation failure. *)
Definition companion_sig := LoanContract [Shared] (Some [Retain 7]) (Some [ReturnLoan]).
Definition companion_policy why :=
  match why with Success => [Retain 7] | Failure => [ReturnLoan] end.

Theorem submit_with_companion offer k w ps vs :
  owned w ps -> length ps = 1 ->
  ready_views w vs -> map view_mode vs = [Shared] -> disjoint_args ps vs ->
  exists a, mixed_call submit companion_policy offer k w ps vs = Some a /\
    mixed_ok submit_sig companion_sig w ps vs a.
Proof. exact (mixed_call_sound submit_sig companion_sig companion_policy submit eq_refl
  submit_checked offer k w ps vs). Qed.

Definition run_submit offer :=
  match lend_view (pair_heap 9) 1 32 0 Shared with
  | Some (w,v) => mixed_call submit companion_policy offer 0 w [Deliver Caller 0 16] [v]
  | None => None
  end.

Example mixed_success :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      reason rep = Success /\ ds = [Retain 7] /\
      outgoing rep = [Deliver Caller 2 48; Deliver (TransferTo 7) 0 16] /\
      read_word (final_world rep) 1 1 32 = Some 77%Z /\
      read_word (final_world rep) 1 0 32 = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example mixed_failure :
  match run_submit (at_address 32) with
  | Some (DoneBoth rep ds) =>
      reason rep = Failure /\ ds = [ReturnLoan] /\
      outgoing rep = [Deliver Caller 0 16] /\ read_word (final_world rep) 1 1 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example reject_retention_on_failure :
  check_loan_body save_sig (Decide 0 (FinishViews Success [Retain 7;ReturnLoan])
    (FinishViews Failure [Retain 7;Release])) = false.
Proof. reflexivity. Qed.
Example reject_wrong_holder :
  check_loan_body save_sig (FinishViews Success [Retain 8;ReturnLoan]) = false.
Proof. reflexivity. Qed.
Example reject_swapped_origins :
  check_loan_body save_sig (FinishViews Failure [Release;ReturnLoan]) = false.
Proof. reflexivity. Qed.
Example reject_undeclared_return :
  check_loan_body change_sig (FinishViews Success [ReturnLoan]) = false.
Proof. reflexivity. Qed.
Example reject_too_few_dispositions :
  check_loan_body (LoanContract [Shared;Shared] (Some [Release]) None)
    (FinishViews Success [Release]) = false.
Proof. reflexivity. Qed.
Example reject_shared_write :
  check_loan_body save_sig
    (WriteView 0 99 (FinishViews Failure [ReturnLoan;Release])) = false.
Proof. reflexivity. Qed.
Example reject_mode_upgrade :
  loan_linkable whole_sig save_sig
    (fun why => match why with Success => after_save_sig Success
                 | Failure => LoanContract [Exclusive] (Some [Release]) None end) = false.
Proof. reflexivity. Qed.
Example reject_late_rollback :
  loan_linkable (LoanContract [Shared;Exclusive] (Some [Release;Release])
    (Some [Release;Release])) save_sig after_save_sig = false.
Proof. reflexivity. Qed.
Example reject_escaping_scope : check_scope companion_sig = false.
Proof. reflexivity. Qed.
Example reject_mixed_failure_leak :
  check_mixed submit_sig companion_sig (fun _ => [Retain 7]) = false.
Proof. reflexivity. Qed.
Example reject_duplicate_view w v : ~ ready_views w [v;v].
Proof. intros [_ [N _]]. apply NoDup_cons_iff in N as [A _]. apply A. now left. Qed.
Example reject_owner_and_loan k a v :
  source_id v = k -> ~ disjoint_args [Deliver Caller k a] [v].
Proof. intros <- H. apply (H (source_id v)); now left. Qed.
