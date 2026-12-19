(* Ordering, bounds, typed transfers and a stateful callback. *)
From Stdlib Require Import List Bool ZArith.
Require Import Storage Machine LinearExit LoanContracts LoanBodies BorrowedCalls
  CreationExamples LoanCallExamples AggregatePlaces AggregateCheck AggregateMemory
  AggregateExit AggregateExamples ListSlots ListLayout ListGrowth ListPush ListExamples ListRemoval
  ListDrain ListConsumers.
Import ListNotations.
Open Scope nat_scope.

Definition tokens xs : vector nat := Vector None (length xs) 6 (slot_image xs 6).

Example middle_removals :
  let l := tokens [10;20;30;40] in
  list_remove l 1 = Some (Taken 20 (tokens [10;30;40])) /\
  swap_remove l 1 = Some (Taken 20 (tokens [10;40;30])) /\
  list_remove l 0 = Some (Taken 10 (tokens [20;30;40])).
Proof. repeat split; reflexivity. Qed.

Example last_and_empty :
  let l := tokens [10;20;30] in
  swap_remove l 2 = pop l /\ list_remove l 2 = pop l /\
  pop l = Some (Taken 30 (tokens [10;20])) /\
  pop (tokens [5]) = Some (Taken 5 (tokens [])) /\
  pop (tokens []) = Some (EmptyPop (tokens [])).
Proof. repeat split; reflexivity. Qed.

Example trap_before_moving :
  list_remove (tokens [1;2]) (-1) = Some (IndexTrap (-1) 2) /\
  swap_remove (tokens [1;2]) 2 = Some (IndexTrap 2 2) /\
  list_remove (tokens []) 0 = Some (IndexTrap 0 0).
Proof. repeat split; reflexivity. Qed.

(* Connect the relocation example to the removal precondition. *)
Example relocated_list_ready :
  match pair_loans 9,try_views (Offer false (Some 128%Z)) with
  | Some (_,[a;b]),Some r =>
      list_rep id (push_world r) view_layout (push_list r) [view_item a;view_item b]
  | _,_ => False
  end.
Proof.
  pose proof pair_push_ready as V. pose proof relocate_two_views as H.
  unfold try_views in H |- *. destruct (pair_loans 9) as [[w vs]|]; [|contradiction].
  destruct vs as [|a [|b [|c vs]]]; try contradiction.
  destruct (push_or_return_sound _ (Offer false (Some 128%Z)) _ _ _ _ _ V)
    as (r & E & [_ R _ _ _ _]).
  rewrite E in H |- *. destruct H as [Ok _]. unfold kept_items in R. now rewrite Ok in R.
Qed.

Example popped_loan_is_independent :
  match try_views (Offer false (Some 128%Z)) with
  | Some r =>
      match pop (push_list r) with
      | Some (Taken x y) =>
          x = view_item v_last /\ entries y = [Some (view_item v_first);None;None;None] /\
          match cleanup_fields (push_world r) (inventory_of x) with
          | Some t => read_view t v_first = Some 9%Z /\ slots t 3 = Some (blank 128 32) /\
                      read_view t v_last = None /\ read_word t 1 0 32 = Some 77%Z
          | None => False
          end
      | _ => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example swap_then_destroy :
  match try_views (Offer false (Some 128%Z)) with
  | Some r =>
      match swap_remove (push_list r) 0 with
      | Some (Taken x y) =>
          x = view_item v_first /\
          match deinit_with (destroy_item id) (push_world r) tt y with
          | Some (t,_,log) =>
              map fst log = [view_item v_last] /\ slots t 3 = None /\
              read_view t v_last = None /\ read_view t v_first = Some 9%Z /\
              perform t 0 0 (Free 16) = None
          | None => False
          end
      | _ => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The first callback invocation destroys a view. The second transfers
   its view. Both source allocations issued the numeric tag 1. *)
Definition alternating : callback (aggregate bundle) bool :=
  field_callback id (fun drop _ => (negb drop,if drop then destroy_program else transfer_program))
    (fun _ _ _ => Success).

Example alternating_checked : handles_item id alternating.
Proof.
  apply checked_callback. intros [|] x H; [exact (check_destroy _ H)|exact (check_transfer _ H)].
Qed.

Example release_then_forward :
  match try_views (Offer false (Some 128%Z)) with
  | Some r =>
      match deinit_with alternating (push_world r) true (push_list r) with
      | Some (t,next,log) =>
          next = true /\ map fst log = [view_item v_first;view_item v_last] /\
          destroyed_by log = [HoldView v_first] /\ transferred_by log = [HoldView v_last] /\
          slots t 3 = None /\ read_view t v_first = None /\ read_word t 0 0 16 = Some 9%Z /\
          read_view t v_last = Some 77%Z /\ perform t 1 0 (Free 32) = None
      | None => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example destruction_after_submit :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      match push_or_return (Offer false (Some 64%Z)) (final_world rep) item_layout
                           empty_list (submitted_item rep ds) with
      | Some r =>
          match deinit_with (destroy_item id) (push_world r) tt (push_list r) with
          | Some (t,_,log) =>
              word_ids (destroyed_by log) = [0] /\ slots t 0 = None /\ slots t 3 = None /\
              read_view t companion = None /\ read_word t 1 0 32 = Some 77%Z /\
              read_word t 2 0 48 = Some 42%Z
          | None => False
          end
      | None => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Definition count_token : callback nat nat :=
  field_callback (fun _ => Field (Bundle [] []))
    (fun n _ => (S n,destroy_program)) (fun _ _ _ => Success).

Example count_checked : handles_item (fun _ => Field (Bundle [] [])) count_token.
Proof. apply checked_callback. intros; reflexivity. Qed.

Example equal_zero_sized_tokens :
  match deinit_with count_token vacant 0 (tokens [7;7;7]) with
  | Some (t,n,log) => n = 3 /\ map fst log = [7;7;7] /\ fresh t = 0
  | None => False
  end.
Proof. repeat split; reflexivity. Qed.

Example empty_allocated_list :
  match deinit_with count_token (reserve vacant 64 8) 0
      (Vector (Some (Backing 0 64)) 0 1 [None]) with
  | Some (t,n,log) => n = 0 /\ log = [] /\ slots t 0 = None
  | None => False
  end.
Proof. repeat split; reflexivity. Qed.

Example reject_hole_and_live_suffix :
  list_remove (Vector None 2 2 [Some 1;None]) 0 = None /\
  swap_remove (Vector None 2 2 [Some 1;None]) 0 = None /\
  deinit_with count_token vacant 0 (Vector None 1 1 [None]) = None /\
  deinit_with count_token vacant 0 (Vector None 0 1 [Some 1]) = None.
Proof. repeat split; reflexivity. Qed.

Example reject_forgetful_callback :
  check_fields (skeleton (view_item v_first)) (ExitFields Success None) = false.
Proof. reflexivity. Qed.
