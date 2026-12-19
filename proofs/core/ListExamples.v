(* The old element carries a shared loan and the new one carries an
   exclusive loan of another word. Both loans have numeric tag 1. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames
  LoanContracts LoanBodies LoanParents AggregatePlaces AggregateMemory AggregateExit
  ListSlots ListLayout ListBuffer ListGrowth ListPush ListOwnership ListLoans
  AggregateCapture Contracts BorrowedCalls CreationExamples LoanCallExamples AggregateExamples.
Import ListNotations.
Open Scope nat_scope.

Definition view_layout := Layout 8 8.
Definition view_item v := Variant 3 (Field (Bundle [] [v])).
Definition single_view w a :=
  Vector (Some (Backing (fresh w) 64)) 1 1 [Some (view_item a)].
Definition with_buffer w := reserve w 64 8.
Definition try_views offer :=
  match pair_loans 9 with
  | Some (w,[a;b]) =>
      push_or_return offer (with_buffer w) view_layout (single_view w a) (view_item b)
  | _ => None
  end.

(* Derive the precondition from the two-loan proof and an actual
   reservation. No postcondition about the push is assumed. *)
Example pair_push_ready :
  match pair_loans 9 with
  | Some (w,[a;b]) =>
      push_input id (with_buffer w) view_layout (single_view w a) [view_item a] (view_item b)
  | _ => False
  end.
Proof.
  assert (Space : match pair_loans 9 with
                  | Some (w,_) => fits_buffer w view_layout 64 1 = true
                  | _ => False end) by reflexivity.
  destruct (pair_loans_ready 9 ltac:(unfold i64; lia)) as (w & vs & E & Ready & Modes).
  rewrite E in Space |- *. destruct vs as [|a [|b [|c vs]]]; try discriminate.
  destruct Ready as [S [N F]]. apply (fits_buffer_spec _ _ _ _ S) in Space as [Room Align].
  assert (T : safe (with_buffer w)) by exact (reserve_safe _ _ _ S Room).
  apply Forall_cons_iff in F as [A F]. apply Forall_cons_iff in F as [B _].
  pose proof (current_older _ _ A) as J. pose proof (current_older _ _ B) as K.
  split.
  - unfold good_layout, view_layout, max_bytes. cbn. repeat split; try lia. exists 3. reflexivity.
  - split.
    + constructor; try reflexivity.
      * vm_compute. discriminate.
      * split; [now vm_compute|]. split; [exact Align|apply reserved_slot].
    + constructor.
      * repeat constructor.
      * split; [exact T|]. split; [exact N|].
        change (Forall (live_claim (with_buffer w)) [HoldView a; HoldView b]).
        constructor.
        -- exact (same_active _ _ _ T (reserve_preserves _ _ _ _ J) A).
        -- constructor; [exact (same_active _ _ _ T (reserve_preserves _ _ _ _ K) B)|constructor].
      * change (forall k, In k [source_id a;source_id b] -> ~ In k [fresh w]).
        intros k [<-|[<-|[]]] [H|[]]; lia.
Qed.

Definition v_first := ViewArg 0 16 1 Shared.
Definition v_last := ViewArg 1 32 1 Exclusive.
Definition two_slots :=
  [Some (view_item v_first);Some (view_item v_last);None;None].

Example grow_in_place :
  match try_views (Offer true None) with
  | Some r =>
      let t := push_world r in
      alloc_fail r = None /\ storage_ref (push_list r) = Some (Backing 2 64) /\
      entries (push_list r) = two_slots /\ retired_buffers r = [] /\ fresh t = 3 /\
      slots t 2 = Some (blank 64 32) /\
      read_view t v_first = Some 9%Z /\ read_view t v_last = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example relocate_two_views :
  match try_views (Offer false (Some 128%Z)) with
  | Some r =>
      let t := push_world r in
      alloc_fail r = None /\ storage_ref (push_list r) = Some (Backing 3 128) /\
      entries (push_list r) = two_slots /\ retired_buffers r = [2] /\
      slots t 2 = None /\ slots t 3 = Some (blank 128 32) /\
      read_view t v_first = Some 9%Z /\ read_view t v_last = Some 77%Z /\
      perform t 0 0 (Free 16) = None /\ perform t 1 0 (Free 32) = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example failed_push_keeps_views :
  match try_views (Offer false None) with
  | Some r =>
      let t := push_world r in
      alloc_fail r = Some (OutOfMemory,view_item v_last) /\
      entries (push_list r) = [Some (view_item v_first)] /\
      slots t 2 = Some (blank 64 8) /\ fresh t = 3 /\
      read_view t v_first = Some 9%Z /\ read_view t v_last = Some 77%Z
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example reject_invalid_placements :
  try_views (Offer false (Some 64%Z)) = try_views (Offer false None) /\
  try_views (Offer false (Some 16%Z)) = try_views (Offer false None) /\
  try_views (Offer false (Some 97%Z)) = try_views (Offer false None).
Proof. repeat split; reflexivity. Qed.

(* Holder 7 gets the original item and its companion. The caller's
   receipt stays outside the list. *)
Definition submitted_item rep ds := Variant 4 (Field (into_field (TransferTo 7) rep [companion] ds)).
Definition item_layout := Layout 16 8.

Example submit_to_empty_ready :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      push_input id (final_world rep) item_layout empty_list [] (submitted_item rep ds)
  | _ => False
  end.
Proof.
  pose proof submitted_valid as V.
  destruct (run_submit _) as [[|rep ds]|]; try contradiction.
  split.
  - unfold good_layout, item_layout, max_bytes. cbn. repeat split; try lia. exists 3. reflexivity.
  - split; [apply init_represents|]. constructor.
    + repeat constructor.
    + destruct V as [V _].
      change (valid_claims (final_world rep)
        (obligations (into_field (TransferTo 7) rep [companion] ds) ++
         obligations (into_field Caller rep [companion] ds) ++ [])) in V.
      unfold item_claims, inventory_of, submitted_item, contents_of. cbn [id fields flat_map app].
      rewrite !app_nil_r. exact (proj1 (claims_split _ _ _ V)).
    + intros k _ H. inversion H.
Qed.

Example push_owned_item :
  match run_submit (at_address 48) with
  | Some (DoneBoth rep ds) =>
      match push_or_return (Offer false (Some 64%Z)) (final_world rep) item_layout
                           empty_list (submitted_item rep ds) with
      | Some r =>
          let t := push_world r in
          alloc_fail r = None /\ room_for (push_list r) = 4 /\
          read_word t 0 0 16 = Some 9%Z /\ read_view t companion = Some 77%Z /\
          entries (push_list r) =
            [Some (Variant 4 (Field (Bundle [Deliver (TransferTo 7) 0 16] [companion])));
             None;None;None] /\ read_word t 2 0 48 = Some 42%Z
      | None => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example consume_rejected_argument :
  match try_views (Offer false None) with
  | Some r =>
      match alloc_fail r with
      | Some (_,y) =>
          match cleanup_fields (push_world r) (inventory_of y) with
          | Some u => read_view u v_first = Some 9%Z /\ read_view u v_last = None /\
                     read_word u 1 0 32 = Some 77%Z /\ slots u 2 = Some (blank 64 8)
          | None => False
          end
      | None => False
      end
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Several pushes, including three with spare capacity and no allocator
   offer. The fifth moves all four live elements, in order. *)
Fixpoint push_many (w : world) (l : vector nat) actions :=
  match actions with
  | [] => Some (w,l)
  | (offer,x)::tail =>
      match push_or_return offer w view_layout l x with
      | Some (PushResult t y _ None) => push_many t y tail
      | _ => None
      end
  end.

Example fifth_push_relocates :
  let deny := Offer false None in
  match push_many vacant empty_list
    [(Offer false (Some 64%Z),10);(deny,20);(deny,30);(deny,40);(Offer false (Some 128%Z),50)] with
  | Some (t,l) =>
      slots t 0 = None /\ storage_ref l = Some (Backing 1 128) /\
      used l = 5 /\ room_for l = 8 /\ entries l = slot_image [10;20;30;40;50] 8
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example zero_size_push :
  push_or_return (Offer false None) vacant (Layout 0 1) empty_list 42 =
    Some (PushResult vacant (Vector None 1 4 [Some 42;None;None;None]) [] None).
Proof. reflexivity. Qed.

Example reject_minimum_too_large :
  push_or_return (Offer true (Some 64%Z)) vacant (Layout (2^61) 8) empty_list 7 =
    Some (PushResult vacant empty_list [] (Some (BadRequest,7))).
Proof. reflexivity. Qed.

Example reject_borrowed_buffer :
  match perform (reserve vacant 64 8) 0 0 (Lend (Grant 64 72 Shared)) with
  | Some t => ~ buffer_live t view_layout 1 (Some (Backing 0 64))
  | None => False
  end.
Proof. intros [_ [_ K]]. discriminate. Qed.

Example reject_duplicate_argument w l v :
  ~ push_input id w view_layout l [view_item v] (view_item v).
Proof.
  intros [_ [_ [_ [_ [N _]] _]]]. apply NoDup_cons_iff in N as [J _]. apply J. now left.
Qed.

Example reject_invalid_slot_moves :
  move_slots 1 [None] [@None nat] = None /\
  move_slots 1 [Some 1] [Some 2] = None /\ store_last 1 [Some 1;Some 2] 3 = None.
Proof. repeat split; reflexivity. Qed.
