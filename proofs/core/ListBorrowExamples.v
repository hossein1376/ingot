(* Concrete traces through the typed list API and the real receiver book. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListLoans ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListTakeSlots ListRemoval ListDrain ListDeinit ListGuard ListHistory
  LinearExit LoanContracts LoanBodies BorrowedCalls CreationExamples LoanCallExamples
  ListExamples ListConsumers ListRemovalExamples.
Import ListNotations.
Open Scope nat_scope.

Definition plain (_ : nat) := Field (Bundle [] []).
Definition set_to n := @PayloadUpdate nat plain (fun _ => n) (fun _ => eq_refl).

Example token_rep : list_rep plain vacant (Layout 0 1) (tokens [10;20;30]) [10;20;30].
Proof.
  constructor.
  - unfold good_layout. cbn. repeat split; try lia. exists 0. reflexivity.
  - constructor; try reflexivity; vm_compute; first [discriminate | lia].
  - constructor.
    + repeat constructor.
    + split; [exact vacant_safe|]. repeat constructor.
    + intros k K. contradiction.
Qed.

Example bounds_and_empty :
  let b := new_receiver 7 in
  borrow_list b (tokens [10;20]) (Get (-1)) = Some (BorrowTrap (-1) 2) /\
  borrow_list b (tokens [10;20]) (GetMut 2) = Some (BorrowTrap 2 2) /\
  match borrow_list b (tokens []) Items with
  | Some (BorrowedRef c r) =>
      read_ref c r (tokens []) 0 = None /\ owner_pop c (tokens []) = None /\
      owner_push c (Offer false None) vacant (Layout 0 1) (tokens []) 42 = None /\
      owner_deinit c count_token vacant 0 (tokens []) = None
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example two_readers :
  let l := tokens [10;20;30] in
  match borrow_list (new_receiver 7) l (Get 1) with
  | Some (BorrowedRef b r) =>
      match borrow_list b l Items with
      | Some (BorrowedRef c s) =>
          read_ref c r l 0 = Some 20 /\ read_ref c r l 1 = None /\
          read_ref c s l 2 = Some 30 /\ read_ref c s l 3 = None /\
          write_ref c s l 0 (set_to 5) = None /\ owner_write c l 2 (set_to 5) = None /\
          borrow_list c l (GetMut 0) = None /\ borrow_list c l ItemsMut = None /\
          match end_ref c r with
          | Some d =>
              read_ref d r l 0 = None /\ read_ref d s l 1 = Some 20 /\
              owner_take d ShiftDown l 0 = None /\ owner_take d SwapLast l 2 = None /\
              match end_ref d s with
              | Some e => owner_take e ShiftDown l 0 = Some (Taken 10 (tokens [20;30]))
              | None => False
              end
          | None => False
          end
      | _ => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example one_writer :
  let l := tokens [10;20;30] in
  match borrow_list (new_receiver 7) l (GetMut 1) with
  | Some (BorrowedRef b r) =>
      borrow_list b l (Get 0) = None /\ borrow_list b l (GetMut 2) = None /\
      borrow_list b l Items = None /\ owner_pop b l = None /\
      write_ref b r l (-1) (set_to 4) = None /\ write_ref b r l 1 (set_to 4) = None /\
      match write_ref b r l 0 (set_to 4), end_ref b r with
      | Some y, Some c =>
          entries y = entries (tokens [10;4;30]) /\ read_ref b r y 0 = Some 4 /\
          match borrow_list c y ItemsMut with
          | Some (BorrowedRef d s) =>
              write_ref d s y 2 (set_to 5) = Some (tokens [10;4;5]) /\
              write_ref d s y 3 (set_to 5) = None /\
              write_ref d r y 0 (set_to 5) = None /\ end_ref d r = None /\
              owner_deinit d count_token vacant 0 y = None
          | _ => False
          end
      | _,_ => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example same_tag_different_lists :
  let l := tokens [10] in
  match borrow_list (new_receiver 7) l ItemsMut, borrow_list (new_receiver 8) l ItemsMut with
  | Some (BorrowedRef b r), Some (BorrowedRef c s) =>
      ref_tag r = ref_tag s /\ read_ref c r l 0 = None /\
      write_ref b s l 0 (set_to 5) = None /\ end_ref c r = None /\ read_ref c s l 0 = Some 10
  | _,_ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Reuse the full one-slot list certified in pair_push_ready. Ending
   the element view leaves both inner loans live through relocation.
   Only the subsequent consuming callback releases those loans. *)
Example release_then_relocate :
  match pair_loans 9 with
  | Some (w,[a;b]) =>
      let t := with_buffer w in
      let l := single_view w a in
      let offer := Offer false (Some 128%Z) in
      match borrow_list (new_receiver 7) l (Get 0) with
      | Some (BorrowedRef c r) =>
          read_ref c r l 0 = Some (view_item a) /\
          owner_grow c (Offer true None) t view_layout l = None /\
          owner_push c offer t view_layout l (view_item b) = None /\
          owner_deinit c (destroy_item id) t tt l = None /\
          match end_ref c r with
          | Some d =>
              match owner_push d offer t view_layout l (view_item b) with
              | Some out =>
                  let y := push_list out in
                  let u := push_world out in
                  retired_buffers out = [2] /\ storage_ref y = Some (Backing 3 128) /\
                  read_view u a = Some 9%Z /\ read_view u b = Some 77%Z /\
                  match borrow_list d y (Get 0) with
                  | Some (BorrowedRef e s) =>
                      read_ref e r y 0 = None /\ read_ref e s y 0 = Some (view_item a) /\
                      end_ref e r = None /\
                      match end_ref e s with
                      | Some g =>
                          match owner_deinit g (destroy_item id) u tt y with
                          | Some (v,_,log) =>
                              map fst log = [view_item a;view_item b] /\ slots v 3 = None /\
                              read_view v a = None /\ read_view v b = None
                          | None => False
                          end
                      | None => False
                      end
                  | _ => False
                  end
              | None => False
              end
          | None => False
          end
      | _ => False
      end
  | _ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.
