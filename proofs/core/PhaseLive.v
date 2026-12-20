From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Storage Loans ListLayout ListGrowth ListReceiver ListIssue
  ListEnd ListBorrow ListRemoval ListGuard PhaseSyntax PhaseData PhaseFlow PhaseCheck
  PhaseTypes PhaseExec PhaseContracts.
Import ListNotations.
Open Scope nat_scope.

Theorem live_claims : analyze pop_live = pop_live_claims.
Proof. vm_compute. reflexivity. Qed.

Theorem live_conflicts :
  supported pop_live = true /\ accepted (analyze pop_live) = false /\
  held_at pop_live 8 6 0 = Some [4] /\ held_at pop_live 8 8 0 = Some [4] /\
  live_at pop_live 8 7 = Some [(0,false,(201,208));(2,false,(176,189))] /\
  live_at pop_live 8 8 = Some [(0,false,(201,208));(2,true,(176,189))] /\
  issues pop_live = [((8,6),None,(0,E1102)); ((8,8),Some 2,(0,E1102))] /\
  reports (analyze pop_live) = [Diagnostic E1102 (180,182) (115,117) (201,208)].
Proof. vm_compute. repeat split. Qed.

(* A second shared grant can be prepared, but releasing just that grant
   cannot make the list available while a distinct view still resolves. *)
Theorem other_reader_blocks (l : words) b pending h q :
  receiver_ok l b -> resolve b h = Some (Shared,q) -> pending <> h ->
  idle_receiver b = false /\ activate b pending l = None.
Proof.
  intros V H N. split; [exact (proj1 (live_blocks_owner _ _ _ _ _ V H))|].
  unfold activate. destruct (resolve b pending) as [[[|] p]|]; try reflexivity.
  destruct (end_ref b pending) as [c|] eqn:E; [|reflexivity].
  destruct (end_sound _ _ _ _ V E) as [C [_ Keep]].
  rewrite <- (Keep h (not_eq_sym N)) in H.
  unfold owner_pop, with_owner. now rewrite (proj1 (live_blocks_owner _ _ _ _ _ C H)).
Qed.

Theorem live_replay l i :
  execute pop_live l i = guarded l i (Denied (8,6)) /\
  simulate ActivationOnly pop_live l i =
    guarded l i (Trace (Reserve (8,6) (ListRef 0 3))
                  (Trace (Activate (8,8) (ListRef 0 3)) (Denied (8,8)))).
Proof. split; reflexivity. Qed.

Theorem live_rejected w l xs i :
  represented w l xs -> i64 i -> in_range xs i ->
  observe (execute pop_live l i) = Denied (8,6) /\
  observe (simulate ActivationOnly pop_live l i) = Denied (8,8).
Proof.
  intros Rep Signed Range. destruct (live_replay l i) as [A B]. rewrite A,B.
  split; match goal with
    | |- observe (guarded _ _ ?body) = _ =>
      destruct (guard_cases _ _ _ i body Rep) as [[Bad _]|[_ Run]];
      [unfold outside, in_range in *; lia|exact Run]
    end.
Qed.

(* Hypothetically bypass both gates. The reservation persists, while
   the old window violates the receiver invariant after a one-word pop. *)
Require Import ListPush Examples.
Open Scope nat_scope.
Theorem stale_window w l x :
  represented w l [x] ->
  exists y, pop l = Some (Taken x y) /\ storage_ref y = storage_ref l /\
    index_inside 0 (slot_count (method_window l Items)) = true /\
    ~ in_list y (method_window l Items) /\ index_inside 0 (used y) = false.
Proof.
  intros [Rep _]. destruct (pop_sound scalar w (Layout 8 8) l [] x Rep)
    as [y [Pop Post]]. exists y.
  pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ Rep)) as Old.
  pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ (remaining_valid _ _ _ _ _ _ _ _ Post))) as New.
  split; [exact Pop|]. split; [exact (same_reservation _ _ _ _ _ _ _ _ Post)|].
  unfold in_list,method_window. cbn [subscript first_slot slot_count].
  rewrite Old,New. split; [reflexivity|]. split; [intros [_ Bad]; inversion Bad|reflexivity].
Qed.

Example retained_bytes :
  let l := Vector (Some (Backing 0 16)) 1 2 [Some 24%Z;None] in
  let y := Vector (storage_ref l) 0 2 [None;None] in
  observe (execute pop_live l 0) = Denied (8,6) /\
  pop l = Some (Taken 24%Z y) /\ nth_error (entries y) 0 = Some None /\
  load64 old_heap alice base_ptr = Some 24%Z.
Proof. repeat split; reflexivity. Qed.
