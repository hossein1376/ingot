(* A separate optimization theorem for the read-only, acyclic fragment. *)
From Stdlib Require Import ZArith List Lia.
Require Import ReadAt.
Import ListNotations.
Open Scope Z_scope.

(* Follow only the reachable path. A vacuous branch cannot justify a load. *)
Fixpoint loads_valid (xs : list Z) (i : Z) (p : code) : Prop :=
  match p with
  | FailOutside => True
  | ReturnAt x => in_range xs (word xs i x)
  | Branch c yes no =>
      if test xs i c then loads_valid xs i yes else loads_valid xs i no
  end.

(* This is an obligation for a replacement load. No assumption is made about
   its behavior outside valid indices. *)
Definition correct_on_elements (load : list Z -> Z -> outcome) : Prop :=
  forall xs j v, at_position xs j v -> load xs j = Returned v.

Theorem elision_sound load :
  correct_on_elements load ->
  forall xs i p, loads_valid xs i p ->
    execute load xs i p = run xs i p.
Proof.
  intros Hok xs i p. unfold run.
  induction p as [|x|c yes IHy no IHn]; cbn [loads_valid execute].
  - reflexivity.
  - intro H. destruct (checked_in_range _ _ H) as [v [Hcheck Hpos]].
    rewrite Hcheck. exact (Hok _ _ _ Hpos).
  - destruct (test xs i c); assumption.
Qed.

Theorem read_at_loads_valid xs i : loads_valid xs i read_at.
Proof.
  rewrite same_core. cbn [read_split loads_valid test word].
  destruct (i <? 0) eqn:Hlo; [exact I | ].
  destruct (lengthZ xs <=? i) eqn:Hhi; [exact I | ].
  split; [apply Z.ltb_ge | apply Z.leb_gt]; assumption.
Qed.

(* A total list selection with an arbitrary fallback models a replacement.
   The fallback is a proof device. It is unreachable in read_at. *)
Definition select_word (fallback : Z) (xs : list Z) (j : Z) : outcome :=
  Returned (nth (Z.to_nat j) xs fallback).

Lemma select_word_correct fallback : correct_on_elements (select_word fallback).
Proof.
  intros xs j v [k [Hk Hnth]]. subst j. unfold select_word.
  rewrite Nat2Z.id. f_equal. exact (nth_error_nth _ _ _ Hnth).
Qed.

Theorem read_at_elision fallback xs i :
  execute (select_word fallback) xs i read_at = run xs i read_at.
Proof.
  apply elision_sound.
  - apply select_word_correct.
  - apply read_at_loads_valid.
Qed.

(* The very same rewrite would be wrong in the absence of either guard. *)
Example elision_changes_missing_lower :
  execute (select_word 0) [24; 42] (-1) missing_lower <>
  run [24; 42] (-1) missing_lower.
Proof. discriminate. Qed.

Example elision_changes_strict_upper :
  execute (select_word 0) [24; 42] 2 strict_upper <>
  run [24; 42] 2 strict_upper.
Proof. discriminate. Qed.

Print Assumptions elision_sound.
Print Assumptions read_at_loads_valid.
Print Assumptions read_at_elision.
