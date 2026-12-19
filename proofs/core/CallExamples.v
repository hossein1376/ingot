(* The callee takes an item. On success it transfers that item to 7
   and returns a freshly allocated receipt. On failure it returns the
   same item. The caller keeps a second owner across the call. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Storage Loans Mutation Machine CoreValues JoinCheck JoinFlow Endings Scheduled
  LinearExit Creation Regions Dynamic CallInputs Contracts Procedures CallFrames Calls CallRules
  JoinExamples LoopExamples CreationExamples.
Import ListNotations.
Open Scope nat_scope.

Definition submit_sig := Contract 1 (Some [Caller; TransferTo 7]) (Some [Caller]).
Definition submit_body :=
  TryNew 1 42
    (Stop (Leave Success Skip [(1,Caller);(0,TransferTo 7)]))
    (Stop (Leave Failure Skip [(0,Caller)])).

Definition handle_sig why :=
  match why with
  | Success => Contract 2 (Some [Caller]) None
  | Failure => Contract 2 None (Some [Caller;Caller])
  end.
Definition handle_body why : region flow :=
  match why with
  | Success => Stop (Leave Success (One (Destroy 1)) [(0,Caller)])
  | Failure => Stop (Leave Failure Skip [(0,Caller);(1,Caller)])
  end.

Definition client_sig := Contract 2 (Some [Caller; TransferTo 7]) (Some [Caller;Caller]).

Definition submit := straight_proc
  (TryNew 1 42 (Stop (Leave Success (EmptyBlock []) [(1,Caller);(0,TransferTo 7)]))
               (Stop (Leave Failure (EmptyBlock []) [(0,Caller)]))).
Definition handle why := straight_proc
  (match why with
   | Success => Stop (Leave Success (Execute [] (Destroy 1) []) [(0,Caller)])
   | Failure => Stop (Leave Failure (EmptyBlock []) [(0,Caller);(1,Caller)])
   end).
Definition client := invoke 1 submit handle.

Lemma submit_checked : implements submit_sig submit.
Proof. apply (straight_checked small submit_sig submit_body). reflexivity. Qed.
Lemma handle_checked why : implements (handle_sig why) (handle why).
Proof. apply (straight_checked small _ (handle_body why)). now destruct why. Qed.

Theorem client_checked : implements client_sig client.
Proof.
  apply (invoke_sound client_sig submit_sig handle_sig); [reflexivity|exact submit_checked|].
  intros why ds _. apply handle_checked.
Qed.

Definition deliver_to dest p := Deliver dest (resource p) (location p).

Definition submit_post : postcondition := fun w ps rep =>
  exists item, ps = [item] /\ consumed rep = [] /\
    match reason rep with
    | Success => exists a, outgoing rep =
        [Deliver Caller (fresh w) a; deliver_to (TransferTo 7) item]
    | Failure => final_world rep = w /\ outgoing rep = [deliver_to Caller item]
    end.

Lemma submit_exact : specifies submit_sig submit submit_post.
Proof.
  split; [exact submit_checked|].
  intros offer k w [|item [|x tail]] rep S Own Len E; try discriminate.
  exists item. split; [reflexivity|].
  unfold submit, straight_proc in E. cbn [run_region] in E.
  destruct (issue_word _ _ _) as [[t a]|] eqn:I; injection E as <-.
  - split; [reflexivity|]. now exists a.
  - now split.
Qed.

Definition handle_post why : postcondition := fun w ps rep =>
  exists p saved, ps = [p;saved] /\ reason rep = why /\
    match why with
    | Success => consumed rep = [resource saved] /\ outgoing rep = [deliver_to Caller p]
    | Failure => final_world rep = w /\ consumed rep = [] /\
        outgoing rep = [deliver_to Caller p; deliver_to Caller saved]
    end.

Lemma handle_exact why : specifies (handle_sig why) (handle why) (handle_post why).
Proof.
  split; [apply handle_checked|].
  intros offer k w ps rep S Own Len E.
  assert (N : length ps = 2) by (destruct why; exact Len).
  destruct ps as [|p [|saved [|x tail]]]; try discriminate.
  exists p,saved. split; [reflexivity|]. destruct why.
  - unfold handle, straight_proc in E.
    cbn [run_region run_exits run_block run_ends run_command arguments nth_error
      option_map] in E.
    destruct (perform _ _ _ _) eqn:F; [|discriminate]. injection E as <-. now repeat split.
  - injection E as <-. now repeat split.
Qed.

Definition client_post : postcondition := fun w ps rep =>
  exists item saved, ps = [item;saved] /\
    match reason rep with
    | Success => consumed rep = [resource saved] /\
        exists a, outgoing rep = [Deliver Caller (fresh w) a; deliver_to (TransferTo 7) item]
    | Failure => final_world rep = w /\ consumed rep = [] /\
        outgoing rep = [deliver_to Caller item; deliver_to Caller saved]
    end.

(* Use only the two postconditions here. In particular, failure returns
   the original IDs and addresses, and preserves the entire input world. *)
Theorem client_exact : specifies client_sig client client_post.
Proof.
  eapply weaken_post.
  - exact (call_rule client_sig submit_sig handle_sig submit handle submit_post handle_post
           eq_refl submit_exact (fun why _ _ => handle_exact why)).
  - intros w ps rep (first & last & _ & (item & Arg & Empty & P) &
                     _ & (p & saved & Resumed & Why & Q) & ->).
    destruct ps as [|x tail]; [discriminate|]. injection Arg as ->.
    unfold resume_args, returns in Resumed. cbn [arity submit_sig skipn] in Resumed.
    unfold client_post, join_reports, committed, sent.
    cbn [reason consumed outgoing final_world]. rewrite Why, Empty.
    destruct (reason first).
    + destruct P as [a P]. destruct Q as [Used Out].
      rewrite P in Resumed. injection Resumed as <- ->.
      exists item,saved. split; [reflexivity|]. rewrite Used, Out, P. split; [reflexivity|].
      now exists a.
    + destruct P as [W P]. destruct Q as [V [Used Out]].
      rewrite P in Resumed. injection Resumed as <- ->.
      exists item,saved. rewrite V, W, Used, Out, P. now repeat split.
Qed.

Definition pair_args := [Deliver Caller 0 16; Deliver Caller 1 32].

Example submit_succeeds :
  match client (at_address 48) 0 (pair_heap 9) pair_args with
  | Some (Finished rep) =>
      reason rep = Success /\ consumed rep = [1] /\
      outgoing rep = [Deliver Caller 2 48; Deliver (TransferTo 7) 0 16] /\
      read_word (final_world rep) 2 0 48 = Some 42%Z /\
      read_word (final_world rep) 0 0 16 = Some 9%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example submit_fails :
  match client (at_address 32) 0 (pair_heap 9) pair_args with
  | Some (Finished rep) =>
      reason rep = Failure /\ consumed rep = [] /\ outgoing rep = pair_args /\
      read_word (final_world rep) 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* A composed function can itself be a callee. A later failure destroys
   the receipt but cannot reclaim the already transferred item. *)
Definition reject_receipt_sig := Contract 1 None (Some []).
Definition reject_receipt := straight_proc
  (Stop (Leave Failure (Execute [] (Destroy 0) []) [])).
Definition nested_sig := Contract 2 None (Some [TransferTo 7]).
Definition abandon_sig why :=
  match why with
  | Success => reject_receipt_sig
  | Failure => Contract 2 None (Some [TransferTo 7])
  end.
Definition abandon why :=
  match why with
  | Success => reject_receipt
  | Failure => straight_proc
      (Stop (Leave Failure (Execute [] (Destroy 1) []) [(0,TransferTo 7)]))
  end.
Definition nested := invoke 2 client abandon.

Theorem nested_checked : implements nested_sig nested.
Proof.
  apply (invoke_sound nested_sig client_sig abandon_sig); [reflexivity|exact client_checked|].
  intros [|] ds _.
  - apply (straight_checked small _ (Stop (Leave Failure (One (Destroy 0)) []))). reflexivity.
  - apply (straight_checked small _ (Stop (Leave Failure (One (Destroy 1)) [(0,TransferTo 7)]))).
    reflexivity.
Qed.

Example failure_after_transfer :
  match nested (at_address 48) 0 (pair_heap 9) pair_args with
  | Some (Finished rep) =>
      reason rep = Failure /\ consumed rep = [1;2] /\
      outgoing rep = [Deliver (TransferTo 7) 0 16] /\
      read_word (final_world rep) 0 0 16 = Some 9%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* A looping callee allocates at the same address until the allocator
   declines. Its caller owns local 1 throughout. *)
Definition scratch_sig := Contract 1 (Some [Caller]) (Some [Caller]).
Definition scratch_body :=
  Dynamic (Continue Skip) 0
    (TryNew 1 63 (Continue (One (Destroy 1))) (Stop (Leave Failure Skip [(0,Caller)])))
    (Stop (Leave Success Skip [(0,Caller)])).
Definition loop_client_sig := Contract 2 (Some [Caller]) (Some [Caller;Caller]).
Definition checked_loop_client :=
  match check_procedure small scratch_sig scratch_body with
  | Some f => link loop_client_sig scratch_sig handle_sig f handle
  | None => None
  end.

Theorem loop_client_checked f :
  checked_loop_client = Some f -> implements loop_client_sig f.
Proof.
  unfold checked_loop_client. destruct (check_procedure small scratch_sig scratch_body)
    as [g|] eqn:C; [|discriminate].
  intro L. eapply link_sound; [exact L|exact (procedure_checked _ _ _ _ C)|].
  intros why ds _. apply handle_checked.
Qed.

Definition observe_client k :=
  match checked_loop_client with
  | Some f => f three_then_fail k (pair_heap 1) pair_args
  | None => None
  end.
Example caller_suspended :
  match observe_client 3 with
  | Some (Waiting t spent pending) =>
      spent = [2;3;4] /\ pending = [0;1] /\ read_word t 1 0 32 = Some 77%Z
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.
Example callee_early_failure :
  match observe_client 4 with
  | Some (Finished rep) =>
      reason rep = Failure /\ consumed rep = [2;3;4] /\ outgoing rep = pair_args
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* A function may lend, end the loan, return its owner and lend again
   on the next call. The two loan tags must never coincide. *)
Definition read_sig := Contract 1 (Some [Caller]) None.
Definition read_body :=
  Stop (Leave Success (Seq (borrow_from 1 Shared 0) (load_from 2 1)) [(0,Caller)]).
Definition read_twice :=
  match check_straight small read_sig read_body with
  | Some f => link read_sig read_sig (fun _ => read_sig) f (fun _ => f)
  | None => None
  end.
Example two_distinct_loans :
  match read_twice with
  | Some f =>
      match f (fun _ => None) 0 (pair_heap 9) [Deliver Caller 0 16] with
      | Some (Finished rep) =>
          outgoing rep = [Deliver Caller 0 16] /\
          option_map (fun c => next_loan (ledger c)) (slots (final_world rep) 0) = Some 3 /\
          read_word (final_world rep) 0 1 16 = None /\ read_word (final_world rep) 0 2 16 = None
      | _ => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Rejections cover the callee, both caller branches and the boundary.
   A caller cannot rely on a branch being rare or an allocator being generous. *)
Example undeclared_failure :
  check_straight small (Contract 1 (Some [Caller;TransferTo 7]) None) submit_body = None.
Proof. vm_compute. reflexivity. Qed.
Example wrong_recipient :
  check_straight small (Contract 1 (Some [Caller;TransferTo 8]) (Some [Caller]))
    submit_body = None.
Proof. vm_compute. reflexivity. Qed.
Example leak_in_handler :
  check_straight small (Contract 2 None (Some [Caller]))
    (Stop (Leave Failure Skip [(0,Caller)])) = None.
Proof. vm_compute. reflexivity. Qed.
Example missing_failure_argument :
  linkable client_sig submit_sig
    (fun why => match why with Success => handle_sig Success
                  | Failure => Contract 1 None (Some [Caller;Caller]) end) = false.
Proof. vm_compute. reflexivity. Qed.
Example transfer_cannot_reenter :
  linkable client_sig submit_sig
    (fun why => match why with Success => Contract 3 (Some [Caller]) None
                  | Failure => handle_sig Failure end) = false.
Proof. vm_compute. reflexivity. Qed.
Example cannot_hide_transfer :
  linkable (Contract 2 (Some [Caller]) (Some [Caller;Caller])) submit_sig handle_sig = false.
Proof. vm_compute. reflexivity. Qed.
Example duplicate_actual w p : ~ owned w [p;p].
Proof. intros [_ N]. apply NoDup_cons_iff in N as [A _]. apply A. now left. Qed.
