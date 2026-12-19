(* Model the two recipients' values together. Only their respective
   holders may supply the moves or destruction of these fields. *)
From Stdlib Require Import List Bool ZArith Sorting.Permutation Lia.
Require Import ReadAt Storage Machine Frames LinearExit Creation Isolation
  CallInputs CallFrames LoanContracts LoanBodies LoanRouting LoanParents
  AggregatePlaces AggregateCheck AggregateMemory AggregateExit AggregateCapture
  Contracts BorrowedCalls JoinExamples CreationExamples CallExamples LoanCallExamples.
Import ListNotations.
Open Scope nat_scope.

Definition companion := ViewArg 1 32 1 Shared.
Definition submit_fields rep ds :=
  Product (Product (Variant 4 (Field (into_field (TransferTo 7) rep [companion] ds)))
                   (Field (into_field Caller rep [companion] ds))) Hole.

(* First move both values together. Extract the tagged item, dispose
   of the residual product and either keep the item or destroy it. *)
Definition take_item :=
  StepField (MoveField [LeftField] [RightField])
    (StepField (MoveField [RightField;LeftField] [LeftField])
      (StepField (DestroyAt [RightField])
        (OnResult (ExitFields Success (Some [LeftField]))
          (StepField (DestroyAt [LeftField]) (ExitFields Failure None))))).

Lemma submit_inputs offer :
  exists w a, run_submit offer = Some a /\ ready_views w [companion] /\
    mixed_ok submit_sig companion_sig w [Deliver Caller 0 16] [companion] a.
Proof.
  destruct (pair_ready 9 ltac:(unfold i64; lia)) as [_ Inputs].
  assert (F : frame (pair_heap 9) 1 32 1 []) by exact (Inputs 1 ltac:(lia)).
  assert (G : frame (pair_heap 9) 0 16 1 []) by exact (Inputs 0 ltac:(lia)).
  destruct (lend_view_sound _ _ _ _ _ Shared F (fun _ => eq_refl))
    as (w & L & H & _ & _ & K).
  pose proof (frame_safe _ _ _ _ _ H) as S.
  assert (O : owned w [Deliver Caller 0 16]).
  { split.
    - constructor; [exists 1; exact (same_frame _ _ _ _ _ _ S (K 0 ltac:(lia)) G)|constructor].
    - constructor; [intro I; inversion I|constructor]. }
  assert (V : ready_views w [companion]).
  { split; [exact S|]. split.
    - constructor; [intro I; inversion I|constructor].
    - constructor; [now exists 2,[]|constructor]. }
  assert (A : disjoint_args [Deliver Caller 0 16] [companion]).
  { intros j [<-|[]] [E|[]]. discriminate. }
  destruct (submit_with_companion offer 0 _ _ _ O eq_refl V eq_refl A) as (a & E & B).
  exists w,a. unfold run_submit. cbn [key] in L. rewrite L. auto.
Qed.

(* Discharge the semantic input condition for the running example
   from the previous mixed-call proof, including the new allocation. *)
Example submitted_valid :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      valid_aggregate (final_world rep) (submit_fields rep ds) /\
      check_fields (skeleton (submit_fields rep ds)) take_item = true
  | _ => False
  end.
Proof.
  destruct (submit_inputs (at_address 48)) as (w & a & E & V & B).
  pose proof mixed_success as H. rewrite E in H |- *.
  destruct a as [|rep ds]; [contradiction|]. destruct H as [_ [D [O _]]].
  split; [|reflexivity]. eapply capture_ready; [exact V|exact B|].
  assert (R : recipients rep [companion] ds = [Caller;TransferTo 7]).
  { unfold recipients, deliveries. now rewrite O,D. }
  rewrite R. apply perm_swap.
Qed.

Definition after_submit why p :=
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      run_fields (fun _ => why) (final_world rep) (submit_fields rep ds) p
  | _ => None
  end.

Example retained_after_partial_move :
  match after_submit Success take_item with
  | Some r =>
      let t := field_world r in
      returned_value r = Variant 4 (Field (Bundle [Deliver (TransferTo 7) 0 16] [companion])) /\
      word_ids (spent_claims r) = [2] /\ slots t 2 = None /\
      read_word t 0 0 16 = Some 9%Z /\ read_view t companion = Some 77%Z /\
      perform t 1 0 (Free 32) = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example destroyed_on_later_failure :
  match after_submit Failure take_item with
  | Some r =>
      let t := field_world r in
      field_result r = Failure /\ returned_value r = Hole /\
      word_ids (spent_claims r) = [2;0] /\ slots t 0 = None /\ slots t 2 = None /\
      read_view t companion = None /\ read_word t 1 0 32 = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example destroy_item_keep_receipt :
  match after_submit Success
    (StepField (DestroyAt [LeftField;LeftField])
      (ExitFields Success (Some [LeftField;RightField]))) with
  | Some r =>
      let t := field_world r in
      returned_value r = Field (Bundle [Deliver Caller 2 48] []) /\
      read_word t 2 0 48 = Some 42%Z /\ slots t 0 = None /\
      read_view t companion = None /\ read_word t 1 0 32 = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example allocation_failure_returns_both :
  match run_submit (at_address 32) with
  | Some (DoneBoth rep ds) =>
      recipients rep [companion] ds = [Caller] /\
      into_field Caller rep [companion] ds = Bundle [Deliver Caller 0 16] [companion] /\
      into_field (TransferTo 7) rep [companion] ds = Bundle [] []
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Two independent allocations issued tag 1. Destroying the old
   container must restore only the second parent. *)
Example equal_tags_separate :
  match pair_loans 9 with
  | Some (w,[a;b]) =>
      let x := Product (Product (Field (Bundle [] [a])) (Field (Bundle [] [b]))) Hole in
      let p := StepField (MoveField [LeftField;LeftField] [RightField])
                 (StepField (DestroyAt [LeftField]) (ExitFields Success (Some [RightField]))) in
      loan_id a = loan_id b /\ check_fields (skeleton x) p = true /\
      match run_fields (fun _ => Success) w x p with
      | Some r =>
          let t := field_world r in
          read_view t a = Some 9%Z /\ read_view t b = None /\
          read_word t 0 0 16 = None /\ read_word t 1 0 32 = Some 77%Z
      | None => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Definition occupied := Product (Variant 4 (Field tt)) (Field tt).
Definition spare := Product occupied Hole.
Definition clear_all := StepField (DestroyAt []) (ExitFields Success None).

Example reject_wrong_tag :
  check_fields occupied (StepField (DestroyAt [LeftField;Payload 5]) clear_all) = false.
Proof. reflexivity. Qed.
Example reject_overwrite :
  check_fields occupied (StepField (MoveField [LeftField] [RightField]) clear_all) = false.
Proof. reflexivity. Qed.
Example reject_move_into_self :
  check_fields spare (StepField (MoveField [] [RightField]) clear_all) = false.
Proof. reflexivity. Qed.
Example reject_moved_source :
  check_fields spare (StepField (MoveField [LeftField] [RightField])
    (StepField (DestroyAt [LeftField]) clear_all)) = false.
Proof. reflexivity. Qed.
Example reject_partial_move :
  check_fields spare (StepField (DestroyAt [LeftField;LeftField])
    (StepField (MoveField [LeftField] [RightField]) clear_all)) = false.
Proof. reflexivity. Qed.
Example reject_partial_return :
  check_fields occupied (StepField (DestroyAt [LeftField])
    (ExitFields Success (Some []))) = false.
Proof. reflexivity. Qed.
Example reject_double_destruction :
  check_fields occupied (StepField (DestroyAt [LeftField])
    (StepField (DestroyAt [LeftField]) clear_all)) = false.
Proof. reflexivity. Qed.
Example reject_failure_forgets_sibling :
  check_fields occupied (OnResult clear_all (ExitFields Failure (Some [LeftField]))) = false.
Proof. reflexivity. Qed.
Example invalid_repeated_loan w v :
  ~ valid_aggregate w (Product (Field (Bundle [] [v])) (Field (Bundle [] [v]))).
Proof. intros [_ [N _]]. apply NoDup_cons_iff in N as [A _]. apply A. now left. Qed.
Example invalid_owner_under_loan w p v :
  resource p = source_id v ->
  ~ valid_aggregate w (Product (Field (Bundle [p] [])) (Field (Bundle [] [v]))).
Proof. intros E [_ [N _]]. apply NoDup_cons_iff in N as [A _]. apply A. left. symmetry. exact E. Qed.

(* The caller can dispose of its receipt without ever receiving
   the other holder's item or its loan. *)
Example caller_cleanup_isolated :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      let x := Field (into_field Caller rep [companion] ds) in
      let saved := Variant 4 (Field (into_field (TransferTo 7) rep [companion] ds)) in
      exists r, run_fields (fun _ => Success) (final_world rep) x clear_all = Some r /\
        valid_aggregate (field_world r) saved /\
        slots (field_world r) 1 = slots (final_world rep) 1
  | _ => False
  end.
Proof.
  pose proof submitted_valid as V. pose proof mixed_success as S.
  destruct (run_submit _) as [[|rep ds]|]; try contradiction.
  destruct V as [V _]. destruct S as [_ [D _]].
  set (x := Field (into_field Caller rep [companion] ds)).
  set (saved := Variant 4 (Field (into_field (TransferTo 7) rep [companion] ds))).
  assert (H : valid_aggregate (final_world rep) (Product x saved)).
  { eapply claims_permutation; [exact V|]. apply contents_permutation, perm_swap. }
  destruct (framed_aggregate_sound _ _ _ clear_all H eq_refl (fun _ => Success))
    as (r & E & B & R & K).
  exists r. split; [exact E|]. split.
  - unfold valid_aggregate, inventory_of in R. cbn [fields] in R. rewrite contents_append in R.
    exact (proj2 (claims_split _ _ _ R)).
  - apply (K (HoldView companion)). unfold saved. rewrite D. now left.
Qed.
