(* The same continuation is checked once, then evaluated on both inputs. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames CoreValues Checker Bodies
  JoinFacts JoinEffects JoinCheck JoinFlow.
Import ListNotations.
Open Scope nat_scope.

Definition op i := One (Plain i).
Definition load_from d x := op (Copy d (Through x)).
Definition borrow_from d m x := op (Borrow d m (Through x)).
Definition write_to y x := op (Assign (Through y) x).
Definition move_to d x := op (Move d (Local x)).
Definition succeeds G p := match analyze G p with Some _ => true | None => false end.

(* Locals 0 and 1 own separate words. Local 2 selects the branch.
   Local 3 receives the borrow, whose first ID is 1 in either allocation. *)
Definition choose m := Seq (load_from 2 0)
  (Fork 2 (borrow_from 3 m 0) (borrow_from 3 m 1)).
Definition observed := Seq (choose Shared) (load_from 4 3).
Definition cleanup :=
  Seq (One (EndScope 0)) (Seq (One (EndScope 1))
    (Seq (One (Destroy 0)) (One (Destroy 1)))).
Definition complete_read := Seq observed cleanup.

Example same_tag_distinct_roots :
  match analyze (inputs 2) (choose Shared) with
  | Some G => origin_set G 3 = [(0,1);(1,1)] /\ status (G 3) = Init
  | None => False
  end.
Proof. split; reflexivity. Qed.
Example merged_read : succeeds (inputs 2) complete_read = true.
Proof. reflexivity. Qed.
Example shared_copy_then_read :
  succeeds (inputs 2) (Seq (choose Shared)
    (Seq (op (Copy 4 (Local 3))) (load_from 5 4))) = true.
Proof. reflexivity. Qed.
Example reject_store_to_either_owner :
  analyze (inputs 2) (Seq (choose Shared) (write_to 0 2)) = None /\
  analyze (inputs 2) (Seq (choose Shared) (write_to 1 2)) = None.
Proof. split; reflexivity. Qed.
Example refuse_overwriting_third_owner :
  succeeds (inputs 3) (Seq (choose Shared) (write_to 2 2)) = false.
Proof. reflexivity. Qed.
Example disjoint_store :
  succeeds (inputs 3) (Seq (load_from 3 0)
    (Seq (Fork 3 (borrow_from 4 Shared 0) (borrow_from 4 Shared 1))
         (write_to 2 3))) = true.
Proof. reflexivity. Qed.
Example through_may_exclusive :
  succeeds (inputs 2) (Seq (choose Exclusive)
    (Seq (write_to 3 2) (load_from 4 3))) = true.
Proof. reflexivity. Qed.
Example deny_mixed_write :
  analyze (inputs 2) (Seq (load_from 2 0)
    (Seq (Fork 2 (borrow_from 3 Exclusive 0) (borrow_from 3 Shared 1))
         (write_to 3 2))) = None.
Proof. reflexivity. Qed.
Example no_upgrade_at_join :
  analyze (inputs 2) (Seq (choose Shared) (borrow_from 4 Exclusive 3)) = None.
Proof. reflexivity. Qed.
Example shared_reborrow_across_join :
  succeeds (inputs 2) (Seq (choose Shared)
    (Seq (borrow_from 4 Shared 3) (Seq (load_from 5 4) (One (Close 4))))) = true.
Proof. reflexivity. Qed.
Example closing_invalidates_copies :
  analyze (inputs 2) (Seq (choose Shared)
    (Seq (op (Copy 4 (Local 3))) (Seq (One (Close 3)) (load_from 5 4)))) = None.
Proof. reflexivity. Qed.
Example no_use_after_scope :
  analyze (inputs 2) (Seq (choose Shared) (Seq (One (EndScope 0)) (load_from 4 3))) = None.
Proof. reflexivity. Qed.
Example no_free_of_possible_loan :
  analyze (inputs 2) (Seq (choose Shared) (One (Destroy 0))) = None.
Proof. reflexivity. Qed.
Example reborrow_keeps_both_origins :
  match analyze (inputs 2) (Seq (choose Shared) (borrow_from 4 Shared 3)) with
  | Some G => origin_set G 4 = [(0,2); (0,1); (1,2); (1,1)]
  | None => False
  end.
Proof. reflexivity. Qed.

Definition maybe_move := Seq (load_from 2 0) (Fork 2 (move_to 3 0) Skip).
Example both_names_maybe :
  match analyze (inputs 2) maybe_move with
  | Some G => status (G 0) = Maybe /\ status (G 3) = Maybe /\ status (G 1) = Init
  | None => False
  end.
Proof. repeat split; reflexivity. Qed.
Example no_read_maybe :
  analyze (inputs 2) (Seq maybe_move (load_from 4 0)) = None /\
  analyze (inputs 2) (Seq maybe_move (load_from 4 3)) = None.
Proof. split; reflexivity. Qed.
Example no_overwrite_maybe :
  analyze (inputs 2) (Seq maybe_move (op (Literal 3 42))) = None.
Proof. reflexivity. Qed.
Example unaffected_by_move :
  succeeds (inputs 2) (Seq maybe_move (load_from 4 1)) = true.
Proof. reflexivity. Qed.
Example moved_in_both :
  match analyze (inputs 2) (Seq (load_from 2 0) (Fork 2 (move_to 3 0) (move_to 3 0))) with
  | Some G => status (G 0) = Moved /\ status (G 3) = Init
  | None => False
  end.
Proof. split; reflexivity. Qed.
Example restored_at_join :
  succeeds (inputs 2) (Seq (load_from 2 0)
    (Seq (Fork 2 (Seq (move_to 3 0) (move_to 0 3)) Skip) (load_from 4 0))) = true.
Proof. reflexivity. Qed.
Example branch_must_have_both_sides :
  analyze (inputs 2) (Seq (load_from 2 0) (Fork 2 Skip (move_to 3 4))) = None.
Proof. reflexivity. Qed.

Definition pair_layout : layout :=
  Layout (fun i => i) (fun i => if Nat.eqb i 0 then 16%Z else 32%Z)
    (fun _ _ H => H).
Definition installed w a z :=
  replace_slot (reserve w a 8) (fresh w) (Some (cell_at a z 1 [])).
Definition pair_heap z := installed (installed vacant 16 z) 32 77.

Lemma pair_ready z : i64 z -> inputs_ready pair_layout 2 (pair_heap z).
Proof.
  intro Z.
  assert (S : safe (pair_heap z)).
  { apply (steps_safe vacant _ vacant_safe).
    assert (A : space vacant 16 8).
    { unfold space, limit. repeat split; try lia. intros; discriminate. }
    assert (B : space (installed vacant 16 z) 32 8).
    { unfold space, limit. repeat split; try lia. intros k c K.
      destruct k as [|k]; [|discriminate].
      change (Some (cell_at 16 z 1 []) = Some c) in K. injection K as <-.
      right. change (16 + 8 <= 32)%Z. lia. }
    destruct (initialize_frame vacant 16 z vacant_safe A eq_refl Z) as (w & W & R & _).
    assert (P : perform (reserve vacant 16 8) 0 0 (Store 16 z) =
                Some (installed vacant 16 z)).
    { unfold perform. cbn [reserve replace_slot fresh vacant slots].
      cbn [edit]. unfold writable. destruct Z as [L H].
      rewrite (proj2 (Z.leb_le _ _) L), (proj2 (Z.ltb_lt _ _) H). reflexivity. }
    change (perform (reserve vacant 16 8) 0 0 (Store 16 z) = Some w) in W.
    rewrite P in W. injection W as <-.
    eapply op_step with (m:=reserve (installed vacant 16 z) 32 8) (k:=1) (u:=0)
                        (op:=Store 32 77).
    - exact (new_step _ _ _ _ R B).
    - reflexivity. }
  split; [exact S|]. intros [|[|i]] I; [| |lia].
  - constructor; [exact S|reflexivity|]. exists z. auto.
  - constructor; [exact S|reflexivity|]. exists 77%Z. split; [unfold i64; lia|reflexivity].
Qed.

Definition execute_pair z p := run_flow (pair_heap z) (initial_regs pair_layout 2) p.
Definition observe_pair z :=
  match execute_pair z complete_read with
  | Some (t,r) => (r 4, slots t 0, slots t 1)
  | None => (None,None,None)
  end.
Example left_value : observe_pair 0 = (Some (Number 0),None,None).
Proof. reflexivity. Qed.
Example right_value : observe_pair (-7) = (Some (Number 77),None,None).
Proof. reflexivity. Qed.

(* If a checker retained just the left state, it would permit the store.
   Executing on the other incoming state actually denies the access. *)
Definition wrong_store := Seq (choose Shared) (write_to 1 2).
Example omitted_predecessor :
  succeeds (inputs 2) (Seq (load_from 2 0) (Seq (borrow_from 3 Shared 0) (write_to 1 2))) = true /\
  analyze (inputs 2) wrong_store = None /\
  execute_pair (-7) wrong_store = None.
Proof. repeat split; reflexivity. Qed.
