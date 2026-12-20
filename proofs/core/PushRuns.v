From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Storage Machine Loans ListSlots ListLayout ListGrowth ListPush
  ListReceiver ListIssue ListEnd ListBorrow ListAccess ListGuard
  ListHolders PhaseSyntax PhaseData PhaseFlow PhaseExec PhaseContracts PushExec.
Import ListNotations.
Open Scope nat_scope.

Definition pending := ListRef 0 2.
Definition enter_view body :=
  Trace (Enter 0) (Trace (Enter 1) (Trace (Test (1,12) false)
    (Trace (Enter 3) (Trace (Enter 4) body)))).
Definition early l := Trace (Enter 0) (Trace (Enter 1) (Trace (Test (1,12) true)
  (Trace (Enter 2) (Done 0 l)))).
Definition read_first (l : words) j body :=
  Trace (Bounds (4,j) initial_view 0 (used l))
    (Trace (Load (4,j+2) initial_view 0 (used l)) body).
Definition caught block (r : push_result Z) :=
  Trace (Pushed r) (Trace (Enter block)
    (match alloc_fail r with
     | None => Trace (Enter (S block)) (Trace (Enter (block+3)) (Done 1 (push_list r)))
     | Some _ => Trace (Enter (block+2)) (Done (-1) (push_list r)) end)).
Definition call_trace p h block offer w (l : words) x :=
  Trace (Activate p h)
    (match push_or_return offer w word_layout l x with
     | Some r => caught block r
     | None => Stuck end).

Lemma first_facts w l x xs :
  represented w l (x::xs) ->
  less (Z.of_nat (used l)) 1 = false /\ bad 0 (used l) = false /\
  index_inside 0 (used l) = true /\ exists tl, entries l = Some x :: tl.
Proof.
  intros [[G [L N B E V] I] F]. rewrite E,L. unfold bad,less,index_inside.
  cbn [length]. split; [apply Z.ltb_ge; lia|]. repeat split; eexists; reflexivity.
Qed.

Ltac replay_first R :=
  let L := fresh "L" in let B := fresh "B" in let I := fresh "I" in let E := fresh "E" in
  destruct (first_facts _ _ _ _ R) as (L & B & I & ?tl & E);
  lazy -[less bad Z.of_nat used entries index_inside push_or_return word_layout];
  rewrite L; try rewrite B,I,E; lazy -[push_or_return word_layout used Z.of_nat].

Theorem between_run offer w l x xs :
  represented w l (x::xs) ->
  replay ActivationOnly push_between offer w l =
    enter_view (Trace (Reserve (4,5) pending)
      (read_first l 6 (call_trace (4,10) pending 5 offer w l x))).
Proof.
  intro R. replay_first R.
  destruct (push_or_return offer w word_layout l x) as [[t y ids [[e a]|]]|]; reflexivity.
Qed.

Theorem before_run policy offer w l x xs :
  represented w l (x::xs) ->
  replay policy push_before offer w l =
    enter_view (read_first l 4 (Trace (Reserve (4,8) pending)
      (call_trace (4,12) pending 5 offer w l x))).
Proof.
  intro R. destruct policy; replay_first R;
    destruct (push_or_return offer w word_layout l x) as [[t y ids [[e a]|]]|]; reflexivity.
Qed.

Theorem rejected_runs offer w l x xs :
  represented w l (x::xs) ->
  replay BothGates push_between offer w l = enter_view (Denied (4,5)) /\
  replay BothGates push_through offer w l = enter_view (Denied (4,5)) /\
  replay ActivationOnly push_through offer w l =
    enter_view (Trace (Reserve (4,5) pending)
      (read_first l 6 (Trace (Activate (4,10) pending) (Denied (4,10))))).
Proof. intro R. repeat split; replay_first R; reflexivity. Qed.

Theorem guarded_empty policy offer w l :
  represented w l [] ->
  replay policy push_between offer w l = early l /\
  replay policy push_before offer w l = early l /\
  replay policy push_through offer w l = early l.
Proof.
  intros [[_ [L _ _ _ _] _] _]. destruct policy; repeat split;
    lazy -[less bad Z.of_nat used entries index_inside push_or_return word_layout];
    rewrite L; reflexivity.
Qed.

Theorem len_run policy offer w l :
  replay policy push_len offer w l =
    Trace (Enter 0) (Trace (Reserve (0,2) initial_view)
      (Trace (LengthRead pending [2;1;0] (used l))
        (Trace (Enter 1) (call_trace (1,3) initial_view 2 offer w l (Z.of_nat (used l)))))).
Proof.
  destruct policy; lazy -[Z.of_nat used push_or_return word_layout];
    destruct (push_or_return offer w word_layout l (Z.of_nat (used l)))
      as [[t y ids [[e a]|]]|]; reflexivity.
Qed.

(* Reconstruct the dynamic two-sibling state. A book tag is fresh, even
   when the projections agree. An end of the pending tag alone can
   never grant mutation in this state. *)
Definition siblings (l : words) :=
  let b := projected_book l in
  add_window b (method_window l Items)
    (issue (self_book b) (owner 0 1) (self_grant Shared)).

Theorem shared_pending l :
  issue_ref (projected_book l) Shared (method_window l Items) = Some (siblings l) /\
  receiver_ok l (siblings l) /\
  resolve (siblings l) initial_view = Some (Shared,method_window l Items) /\
  resolve (siblings l) pending = Some (Shared,method_window l Items) /\
  idle_receiver (siblings l) = false.
Proof.
  assert (I : issue_ref (projected_book l) Shared (method_window l Items) = Some (siblings l))
    by reflexivity.
  destruct (view_valid l) as [V H].
  assert (Q : in_list l (method_window l Items)) by (split; [reflexivity|apply Nat.le_refl]).
  destruct (issue_sound _ _ _ _ _ V Q I) as [C _].
  split; [exact I|]. split; [exact C|]. repeat split; reflexivity.
Qed.

Theorem surviving_reader (l : words) b h r q c offer w x :
  receiver_ok l b -> resolve b r = Some (Shared,q) -> r <> h ->
  release_pending b h = Some c ->
  resolve c r = Some (Shared,q) /\ owner_push c offer w word_layout l x = None.
Proof.
  intros V H N. unfold release_pending.
  destruct (resolve b h) as [[[|] a]|]; try discriminate.
  intro E. destruct (end_sound _ _ _ _ V E) as [C [_ Keep]].
  rewrite <- (Keep r N) in H. split; [exact H|].
  unfold owner_push,with_owner. now rewrite (proj1 (live_blocks_owner _ _ _ _ _ C H)).
Qed.

Theorem pending_read w l x xs :
  represented w l (x::xs) ->
  locate (siblings l) initial_view 0 = Some (Shared,0) /\
  read_ref (siblings l) initial_view l 0 = Some x.
Proof.
  intros [R _]. destruct (shared_pending l) as (_ & V & H & _).
  assert (L : locate (siblings l) initial_view 0 = Some (Shared,0)).
  { apply locate_spec. exists (method_window l Items). split; [exact H|].
    change ((0 <= 0 < Z.of_nat (used l))%Z /\ 0 = 0).
    rewrite (length_exact _ _ _ _ (array_rep _ _ _ _ _ R)). cbn [length]. lia. }
  split; [exact L|]. exact (proj1 (proj2 (read_ref_exact _ _ _ _ _ _ _ _ _ _ R V L))).
Qed.

Definition argument_frame x := [(9,Word x);(8,Pending pending);(3,View initial_view);(0,Input)].
Definition after_load g l x :=
  trim (siblings l) (binding (argument_frame x)) (map fst (nth 9 (uses_at g 4) [])).

Theorem after_argument l x :
  after_load push_through l x = Some (siblings l) /\
  exists c d, after_load push_between l x = Some c /\
    end_ref (siblings l) initial_view = Some c /\
    resolve c initial_view = None /\ resolve c pending = Some (Shared,method_window l Items) /\
    release_pending c pending = Some d /\ idle_receiver d = true /\
    (forall y : words, receiver_ok y d).
Proof.
  split; [reflexivity|].
  destruct (shared_pending l) as (_ & V & H & P & _).
  destruct (end_live _ _ _ _ _ V H) as [c E].
  destruct (end_sound _ _ _ _ V E) as [C [Old Keep]].
  assert (R : resolve c pending = Some (Shared,method_window l Items))
    by (rewrite Keep; [exact P|discriminate]).
  destruct (end_live _ _ _ _ _ C R) as [d D].
  assert (I : idle_receiver d = true).
  { assert (A : exists u v, end_ref (siblings l) initial_view = Some u /\
        end_ref u pending = Some v /\ idle_receiver v = true)
      by (eexists; eexists; repeat split; reflexivity).
    destruct A as (u & v & U & W & J). congruence. }
  exists c,d. split; [exact E|]. split; [exact E|]. split; [exact (proj1 (stale_denied _ _ Old))|].
  split; [exact R|]. split; [unfold release_pending; now rewrite R|].
  split; [exact I|]. intro y. exact (receiver_after_owner _ _ _ (proj1 (end_sound _ _ _ _ C D)) I).
Qed.
