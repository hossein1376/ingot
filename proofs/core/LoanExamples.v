(* Successful and refused operations evaluated by reduction.
   A failed prefix stops the trace. All actions below target slot zero. *)
From Stdlib Require Import ZArith List Lia.
Require Import ReadAt Bytes Storage Slices Loans Mutation Machine LoanViews.
Import ListNotations.
Open Scope Z_scope.

Definition trace := list (principal * operation).
Fixpoint play w (actions : trace) :=
  match actions with
  | [] => Some w
  | (u, op) :: rest =>
      match perform w 0%nat u op with
      | Some t => play t rest
      | None => None
      end
  end.
Lemma play_steps actions w t :
  steps vacant w -> play w actions = Some t -> steps vacant t.
Proof.
  revert w. induction actions as [|[u op] rest IH]; intros w R E; cbn [play] in E.
  - now injection E as <-.
  - destruct (perform w 0%nat u op) eqn:F; [|discriminate].
    exact (IH _ (op_step _ _ _ _ _ _ R F) E).
Qed.

Definition start_state := reserve vacant 16 16.
Lemma start_reachable : steps vacant start_state.
Proof.
  apply new_step; [constructor|]. unfold space, limit.
  repeat split; try lia. intros. discriminate.
Qed.
Definition run_trace := play start_state.
Definition inspect actions u a :=
  match run_trace actions with
  | None => None
  | Some w => Some (read_word w 0%nat u a)
  end.

Definition init_words : trace := [(0%nat, Store 16 24); (0%nat, Store 24 42)].
Definition left_only := init_words ++ [(0%nat, Lend (Grant 16 24 Exclusive))].
Definition siblings := left_only ++ [(0%nat, Lend (Grant 24 32 Exclusive))].
Definition nested := siblings ++ [(1%nat, Lend (Grant 16 24 Shared))].
Definition readers := nested ++ [(3%nat, Lend (Grant 16 24 Shared))].
Definition written := readers ++ [(2%nat, Store 24 (-7))].

Example fresh_uninitialized : inspect [] 0%nat 16 = Some None.
Proof. reflexivity. Qed.
Example out_of_word_range : run_trace [(0%nat, Store 16 (2^63))] = None.
Proof. reflexivity. Qed.
Example store_unaligned : run_trace [(0%nat, Store 17 1)] = None.
Proof. reflexivity. Qed.
Example partial_outside : run_trace [(0%nat, Lend (Grant 24 33 Shared))] = None.
Proof. reflexivity. Qed.
Example empty_loan : run_trace [(0%nat, Lend (Grant 16 16 Shared))] = None.
Proof. reflexivity. Qed.
Example parent_suspended_in_full : inspect left_only 0%nat 24 = Some None.
Proof. reflexivity. Qed.
Example sibling_conflict :
  run_trace (left_only ++ [(0%nat, Lend (Grant 20 32 Shared))]) = None.
Proof. reflexivity. Qed.
Example child_cannot_widen :
  run_trace (left_only ++ [(1%nat, Lend (Grant 16 32 Shared))]) = None.
Proof. reflexivity. Qed.
Example sibling_cannot_write_across :
  run_trace (siblings ++ [(2%nat, Store 16 9)]) = None.
Proof. reflexivity. Qed.
Example suspended_ancestor_still_protected :
  run_trace (nested ++ [(0%nat, Lend (Grant 16 24 Shared))]) = None.
Proof. reflexivity. Qed.
Example no_upgrade :
  run_trace (nested ++ [(3%nat, Lend (Grant 16 24 Exclusive))]) = None.
Proof. reflexivity. Qed.
Example no_shared_store : run_trace (readers ++ [(4%nat, Store 16 9)]) = None.
Proof. reflexivity. Qed.
Example no_parent_store : run_trace (readers ++ [(1%nat, Store 16 9)]) = None.
Proof. reflexivity. Qed.
Example no_early_end : run_trace (readers ++ [(3%nat, EndLoan)]) = None.
Proof. reflexivity. Qed.
Example never_end_owner : run_trace (init_words ++ [(0%nat, EndLoan)]) = None.
Proof. reflexivity. Qed.
Example no_free_with_descendants : run_trace (readers ++ [(0%nat, Free 16)]) = None.
Proof. reflexivity. Qed.
Example no_free_by_child : run_trace (left_only ++ [(1%nat, Free 16)]) = None.
Proof. reflexivity. Qed.
Example wrong_base : run_trace (init_words ++ [(0%nat, Free 24)]) = None.
Proof. reflexivity. Qed.

Example disjoint_update :
  inspect written 2%nat 24 = Some (Some (-7)) /\
  inspect written 3%nat 16 = Some (Some 24) /\
  inspect written 4%nat 16 = Some (Some 24).
Proof. repeat split; reflexivity. Qed.

(* The right sibling can end before the nested loans on the left. *)
Definition partial := written ++ [(2%nat, EndLoan); (4%nat, EndLoan)].
Definition returned := partial ++ [(3%nat, EndLoan)].
Definition restored := returned ++ [(1%nat, Store 16 99); (1%nat, EndLoan)].
Definition lent_again := restored ++ [(0%nat, Lend (Grant 16 32 Shared))].
Definition released := lent_again ++ [(5%nat, EndLoan); (0%nat, Free 16)].
Example still_suspended : inspect partial 1%nat 16 = Some None.
Proof. reflexivity. Qed.
Example child_restored : inspect returned 1%nat 16 = Some (Some 24).
Proof. reflexivity. Qed.
Example owner_observes_both_updates :
  inspect restored 0%nat 16 = Some (Some 99) /\
  inspect restored 0%nat 24 = Some (Some (-7)).
Proof. split; reflexivity. Qed.
Example new_tag_only :
  inspect lent_again 1%nat 16 = Some None /\
  inspect lent_again 5%nat 16 = Some (Some 99).
Proof. split; reflexivity. Qed.
Example no_double_free : run_trace (released ++ [(0%nat, Free 16)]) = None.
Proof. reflexivity. Qed.

(* Connect a concrete reachable trace to the original read_at theorem. *)
Example reached_read_at :
  exists w, run_trace lent_again = Some w /\
    represents (snapshot w) 5%nat (Slice (Ptr (Some 0%nat) 16) 2) [99; -7] /\
    mem_run OmitBounds (snapshot w) 5%nat (Slice (Ptr (Some 0%nat) 16) 2)
      1 read_at = Some (Returned (-7)).
Proof.
  eexists. split; [reflexivity|].
  match goal with |- represents (snapshot ?w) _ _ _ /\ _ =>
    assert (Rep : represents (snapshot w) 5%nat (Slice (Ptr (Some 0%nat) 16) 2) [99; -7])
  end.
  { constructor.
    - apply reachable_well_formed. apply (play_steps lent_again start_state _ start_reachable).
      reflexivity.
    - reflexivity.
    - change (2 <= 2^62). lia.
    - repeat constructor; unfold i64; lia.
    - change (0 < 16 < 2^64). lia.
    - reflexivity.
    - right.
      eexists. exists ([] : list cell), ([] : list cell), (Grant 16 32 Shared).
      split; [reflexivity|]. repeat split; try reflexivity; apply Z.leb_le; reflexivity. }
  split; [exact Rep|]. now rewrite (read_at_refines OmitBounds _ _ _ _ 1 Rep).
Qed.

Lemma space_after_release w :
  safe w -> fresh w = 1%nat -> slots w 0%nat = None -> space w 16 8.
Proof.
  intros [V _] F R. unfold space, limit. repeat split; try lia.
  intros k c K. specialize (V _ _ K). assert (k = 0%nat) by lia.
  subst. congruence.
Qed.

Example reuse_after_loans :
  exists w t, run_trace released = Some w /\ space w 16 8 /\
    perform (reserve w 16 8) 1%nat 0%nat (Store 16 77) = Some t /\
    steps vacant t /\ read_word t 0%nat 0%nat 16 = None /\
    read_word t 1%nat 0%nat 16 = Some 77.
Proof.
  assert (Ready : exists w, run_trace released = Some w /\
                           fresh w = 1%nat /\ slots w 0%nat = None).
  { eexists. split; [reflexivity|]. split; reflexivity. }
  destruct Ready as (w & E & F & R).
  pose proof (play_steps _ _ _ start_reachable E) as Reach.
  pose proof (space_after_release _ (steps_safe _ _ vacant_safe Reach) F R) as Room.
  exists w. eexists. split; [exact E|]. split; [exact Room|].
  assert (Empty : slots (reserve w 16 8) 1%nat = Some (blank 16 8)).
  { rewrite <- F. apply slot_here. }
  assert (Gone : slots (reserve w 16 8) 0%nat = None).
  { cbn [reserve replace_slot slots]. rewrite F. exact R. }
  split.
  - unfold perform. rewrite Empty. reflexivity.
  - split.
    + eapply op_step with (k:=1%nat) (u:=0%nat) (op:=Store 16 77).
      * exact (new_step _ _ _ _ Reach Room).
      * unfold perform. rewrite Empty. reflexivity.
    + split; unfold read_word, load64; cbn [live lookup_ptr provenance snapshot].
      * rewrite slot_elsewhere by discriminate. now rewrite Gone.
      * rewrite slot_here. reflexivity.
Qed.
