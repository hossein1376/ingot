(* Backward ownership requirements are multisets. Aliased demands may
   never be collapsed by set union or by removing duplicates. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop.
Import ListNotations.
Open Scope nat_scope.

Definition demands := list local.

Definition contains_all (xs ys : demands) :=
  forallb (fun x => if in_dec Nat.eq_dec x ys then true else false) xs.
Fixpoint different (xs : demands) :=
  match xs with
  | [] => true
  | x::rest => if in_dec Nat.eq_dec x rest then false else different rest
  end.

Lemma different_spec xs : different xs = true <-> NoDup xs.
Proof.
  induction xs as [|x xs IH]; cbn [different].
  - split; constructor.
  - rewrite NoDup_cons_iff. destruct (in_dec Nat.eq_dec x xs); intuition discriminate.
Qed.
Definition agree xs ys :=
  different xs && different ys && contains_all xs ys && contains_all ys xs.

Lemma contains_all_spec xs ys : contains_all xs ys = true <-> incl xs ys.
Proof.
  unfold contains_all, incl. rewrite forallb_forall. split; intros H x I;
    specialize (H _ I); destruct (in_dec Nat.eq_dec x ys); auto; try discriminate; contradiction.
Qed.

Lemma agree_perm xs ys : agree xs ys = true -> Permutation xs ys.
Proof.
  unfold agree. rewrite !andb_true_iff, !contains_all_spec, !different_spec.
  intros [[[X Y] L] R]. apply NoDup_Permutation; auto. intro x. split; auto.
Qed.

Definition redirect x d (y : local) := if Nat.eq_dec y d then x else y.

(* A move renames the obligation. A new scalar or borrow cannot supply
   one. Destruction spends exactly one and leaves no owner at x. *)
Definition require_command c (out : demands) : option demands :=
  match c with
  | Destroy x => if in_dec Nat.eq_dec x out then None else Some (x::out)
  | Plain (Move d (Local x)) =>
      if in_dec Nat.eq_dec x out then None else Some (map (redirect x d) out)
  | _ =>
      match destination c with
      | Some d => if in_dec Nat.eq_dec d out then None else Some out
      | None => Some out
      end
  end.

Fixpoint require_flow p (out : demands) : option demands :=
  match p with
  | Skip => Some out
  | One c => require_command c out
  | Seq l r =>
      match require_flow r out with Some mid => require_flow l mid | None => None end
  | Fork _ l r =>
      match require_flow l out, require_flow r out with
      | Some A, Some B => if agree A B then Some A else None
      | _, _ => None
      end
  end.

(* Project actual owner handles to allocation IDs. A number, a borrowed
   handle and an empty local contribute no ownership. *)
Definition owned_id (r : registers) x : list alloc_id :=
  match r x with Some (Handle k _ 0) => [k] | _ => [] end.
Definition inventory r (xs : demands) := flat_map (owned_id r) xs.

Lemma inventory_perm r xs ys :
  agree xs ys = true -> Permutation (inventory r xs) (inventory r ys).
Proof.
  intro E. unfold inventory. apply Permutation_flat_map. now apply agree_perm.
Qed.

Lemma inventory_write r d v xs :
  ~ In d xs -> inventory (set_local r d v) xs = inventory r xs.
Proof.
  induction xs as [|x xs IH]; [reflexivity|]. intro N.
  unfold inventory in *. cbn [flat_map].
  rewrite IH by (intro I; apply N; now right).
  unfold owned_id, set_local. destruct (Nat.eq_dec x d); [subst; exfalso; apply N; now left|reflexivity].
Qed.

Lemma inventory_move r d x v xs :
  r x = Some v -> ~ In x xs ->
  inventory (set_local (set_local r x None) d (Some v)) xs =
  inventory r (map (redirect x d) xs).
Proof.
  intros X. induction xs as [|y xs IH]; [reflexivity|]. intro N.
  unfold inventory in *. cbn [flat_map map]. rewrite IH by (intro I; apply N; now right).
  unfold owned_id, set_local, redirect.
  destruct (Nat.eq_dec y d); [now rewrite X|].
  destruct (Nat.eq_dec y x); [subst; exfalso; apply N; now left|reflexivity].
Qed.

Definition destroyed c r :=
  match c with Destroy x => owned_id r x | _ => [] end.

Theorem command_balance c out pre w r t v :
  require_command c out = Some pre -> run_command w r c = Some (t,v) ->
  inventory r pre = destroyed c r ++ inventory v out.
Proof.
  intros C E.
  destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [require_command destination defines] in C;
    cbn [run_command eval_op] in E; try discriminate;
    repeat match type of C with
    | context [if ?b then _ else _] => destruct b; [discriminate|]
    end;
    injection C as <-;
    cbn [destroyed app].
  - injection E as _ <-. symmetry. now apply inventory_write.
  - destruct (r x) eqn:X; [|discriminate]. injection E as _ <-.
    symmetry. now apply inventory_move.
  - destruct (r x); [|discriminate]. injection E as _ <-. symmetry. now apply inventory_write.
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (read_word _ _ _ _); [|discriminate]. injection E as _ <-.
    symmetry. now apply inventory_write.
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (acquire _ _ _ _ _) as [[? ?]|]; [|discriminate]. injection E as _ <-.
    symmetry. now apply inventory_write.
  - destruct (r y) as [[|k a u]|], (r x) as [[z|]|]; try discriminate.
    destruct (perform _ _ _ _); now inversion E.
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (perform _ _ _ _); now inversion E.
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (drain _ _); now inversion E.
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (perform _ _ _ _); now inversion E.
Qed.
