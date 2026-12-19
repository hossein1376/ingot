(* The alias is used on every back edge. The exit first resumes the
   parent, writes through it, then ends the last loan. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListRemovalExamples ListBorrowExamples.
Import ListNotations.
Open Scope nat_scope.

Definition sample := tokens [10;20;30].
Definition start_book := new_receiver 7.
Definition parent_ref := ListRef 7 1.
Definition child_ref := ListRef 7 2.
Definition outer_book :=
  add_window start_book (Window None 0 3)
    (issue (self_book start_book) (owner 0 1) (self_grant Exclusive)).
Definition nested_book :=
  add_window outer_book (Window None 1 2)
    (issue (self_book outer_book) (child (self_book start_book) (owner 0 1) (self_grant Exclusive))
      (self_grant Shared)).

Definition alias_loop : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 1 0 Shared 1 3) [2];
   Node (CopyView 2 1) [3];
   Node (ReadView 2 0) [3;4];
   Node (WriteView 0 0) []].

Example alias_liveness : live_views alias_loop = [[];[0];[1;0];[2;0];[0]].
Proof. reflexivity. Qed.

Inductive alias_invariant : view_invariant :=
| begin_loop : alias_invariant 0 start_book no_views
| opened r : r 0 = Some parent_ref -> alias_invariant 1 outer_book r
| sliced r : r 0 = Some parent_ref -> r 1 = Some child_ref -> alias_invariant 2 nested_book r
| copied r : r 0 = Some parent_ref -> r 2 = Some child_ref -> alias_invariant 3 nested_book r
| leaving r : r 0 = Some parent_ref -> alias_invariant 4 nested_book r.

Example all_iterations_checked : inductive_views sample alias_loop alias_invariant.
Proof.
  intros pc b r H. destruct H as [|r R|r R S|r R S|r R];
    eexists; eexists; eexists; split; try reflexivity.
  { split; [reflexivity|]. split; [|discriminate].
    intros q [<-|[]]. apply opened. reflexivity. }
  all: unfold node_plan,at_pc; rewrite alias_liveness; cbn [nth permissions];
    unfold prepare_views,trim,roots; cbn [flat_map]; rewrite ?R,?S;
    unfold check_action,register_step,check_access,forget_dead; cbn;
    rewrite ?R,?S; split; [reflexivity|].
  - split; [|discriminate]. intros q [<-|[]]. apply sliced; [exact R|reflexivity].
  - split; [|discriminate]. intros q [<-|[]]. apply copied; [exact R|reflexivity].
  - split; [|discriminate]. intros q [<-|[<-|[]]].
    + apply copied; assumption.
    + apply leaving. exact R.
  - split; [intros q Q; contradiction|]. intros _. eexists. eexists. reflexivity.
Qed.

Theorem alias_loop_safe pcs plan :
  schedule alias_loop (0::pcs) = Some plan ->
  exists z c s, execute_views (set_to 99) sample start_book no_views plan = Some (z,c,s) /\
    ready z c s /\ preserves_slots (describe:=plain) vacant (Layout 0 1) sample [10;20;30] z /\
    (forall h, stale start_book h -> stale c h).
Proof.
  exact (collection_paths (set_to 99) sample _ _ 0 _ _ _ _ _
    (empty_ready _ _) token_rep all_iterations_checked begin_loop pcs plan).
Qed.

Definition simulate_views p pcs :=
  match schedule p pcs with
  | Some plan => execute_views (set_to 99) sample start_book no_views plan
  | None => None
  end.

Example pause_and_return :
  match simulate_views alias_loop [0;1;2;3;3],
        simulate_views alias_loop [0;1;2;3;3;3;4] with
  | Some (y,c,r),Some (z,d,s) =>
      r 1 = None /\ r 2 = Some child_ref /\ read_ref c child_ref y 0 = Some 20 /\
      resolve c parent_ref = None /\ idle_receiver c = false /\
      z = tokens [99;20;30] /\ idle_receiver d = true /\ s 0 = None /\
      resolve d child_ref = None /\ resolve d parent_ref = None
  | _,_ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Ending at the last local read of this trip would wrongly permit
   the write even on the path that goes straight to the exit. *)
Definition bad_loop : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 1 0 Shared 0 1) [2];
   Node (CopyView 2 1) [3];
   Node (ReadView 2 0) [4];
   Node (WriteView 0 2) [3;5];
   Node PassView []].

Example back_edge_blocks_write :
  In 2 (at_pc (live_views bad_loop) 4) /\
  match schedule bad_loop [0;1;2;3;4;5] with
  | Some plan => permissions sample start_book no_views plan = None /\
                 execute_views (set_to 99) sample start_book no_views plan = None
  | None => False
  end.
Proof. vm_compute. intuition congruence. Qed.

(* Redefining the slice each trip lets the previous child expire. *)
Definition renewed_loop : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 1 0 Shared 0 1) [2];
   Node (ReadView 1 0) [3];
   Node (WriteView 0 2) [1;4];
   Node PassView []].

Example fresh_on_back_edge :
  match simulate_views renewed_loop [0;1;2;3;1] with
  | Some (y,c,r) =>
      y = tokens [10;20;99] /\ r 1 = Some (ListRef 7 3) /\
      read_ref c child_ref y 0 = None /\ read_ref c (ListRef 7 3) y 0 = Some 10 /\
      resolve c parent_ref = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Definition choose_arm : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 1 0 Shared 0 1) [2;4];
   Node (CopyView 2 1) [3];
   Node (ReadView 2 0) [5];
   Node (WriteView 0 1) [5];
   Node (WriteView 0 2) []].

Example cleanup_on_chosen_edge :
  match simulate_views choose_arm [0;1;2;3;5],simulate_views choose_arm [0;1;4;5] with
  | Some (y,c,_),Some (z,d,_) =>
      y = tokens [10;20;99] /\ z = tokens [10;99;99] /\
      idle_receiver c = true /\ idle_receiver d = true /\
      schedule choose_arm [0;1;5] = None
  | _,_ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* Two children share a read-only parent. The parent binding can die
   while the children and the suspended exclusive root stay in the book. *)
Definition siblings : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 1 0 Shared 1 3) [2];
   Node (SliceView 2 1 Shared 0 1) [3];
   Node (SliceView 3 1 Shared 1 2) [4];
   Node (ReadView 2 0) [5];
   Node (ReadView 3 0) [6];
   Node (WriteOwner 0) []].

Example last_descendant :
  match simulate_views siblings [0;1;2;3;4;5], simulate_views siblings [0;1;2;3;4;5;6] with
  | Some (y,c,r),Some (z,d,_) =>
      r 0 = None /\ r 1 = None /\ r 2 = None /\ r 3 = Some (ListRef 7 4) /\
      map tag (loans (self_book c)) = [4;2;1;0] /\
      read_ref c (ListRef 7 4) y 0 = Some 30 /\ owner_pop c y = None /\
      map tag (loans (self_book d)) = [0] /\ z = tokens [99;20;30]
  | _,_ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example reject_escalation_and_escape :
  reborrow nested_book child_ref Exclusive 0 1 = None /\
  reborrow nested_book child_ref Shared 1 3 = None /\
  reborrow nested_book child_ref Shared (-1) 1 = None /\
  reborrow nested_book child_ref Shared 2 1 = None /\
  reborrow nested_book parent_ref Exclusive 0 1 = None /\
  register_step sample outer_book (set_local no_views 0 (Some parent_ref)) (CopyView 1 0) = None.
Proof. vm_compute. repeat split; reflexivity. Qed.

Example exclusive_move_and_empty_child :
  let p := [Node (OpenView 0 ItemsMut) [1];
            Node (SliceView 1 0 Exclusive 1 3) [2];
            Node (MoveView 2 1) [3];
            Node (WriteView 2 0) [4];
            Node (SliceView 3 2 Shared 2 2) [5];
            Node (CopyView 4 3) []] in
  match simulate_views p [0;1;2;3;4] with
  | Some (y,c,r) =>
      y = tokens [10;99;30] /\ r 1 = None /\ r 3 = Some (ListRef 7 3) /\
      resolve c (ListRef 7 3) = Some (Shared,Window None 3 0) /\
      resolve c child_ref = None /\ read_ref c (ListRef 7 3) y 0 = None /\ owner_pop c y = None
  | None => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.

(* The same name reaches the common use through different tags and
   windows. One arm first creates a short-lived intermediate view. *)
Definition joined_views : graph :=
  [Node (OpenView 0 ItemsMut) [1;2];
   Node (SliceView 1 0 Shared 0 1) [4];
   Node (SliceView 2 0 Exclusive 1 3) [3];
   Node (SliceView 1 2 Shared 1 2) [4];
   Node (ReadView 1 0) [5];
   Node (WriteOwner 0) []].

Example joined_origins :
  match simulate_views joined_views [0;1;4], simulate_views joined_views [0;2;3;4] with
  | Some (y,b,r),Some (z,c,s) =>
      r 1 = Some child_ref /\ read_ref b child_ref y 0 = Some 10 /\
      s 1 = Some (ListRef 7 3) /\ read_ref c (ListRef 7 3) z 0 = Some 30 /\
      map tag (loans (self_book b)) = [2;1;0] /\
      map tag (loans (self_book c)) = [3;2;1;0]
  | _,_ => False
  end.
Proof. vm_compute. repeat split; reflexivity. Qed.
