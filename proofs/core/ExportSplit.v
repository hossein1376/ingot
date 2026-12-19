From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Elision Storage Slices ExportSyntax ExportExec ExportProof Imported.
Import ListNotations.
Open Scope nat_scope.

Theorem split_before_valid : validate split_before = true.
Proof. reflexivity. Qed.

Definition split_trace mode s i :=
  let lo := (i <? 0)%Z in
  let hi := (count s <=? i)%Z in
  [Enter 0; SetBool (0,5) 3 lo; SetBool (0,7) 4 lo; Tested (0,8) lo] ++
  if lo then [Enter 1] else
  [Enter 2; Enter 3; Measured (3,6) s; SetBool (3,10) 10 hi;
   SetBool (3,12) 11 hi; Tested (3,13) hi] ++
  if hi then [Enter 4] else
  [Enter 5; Enter 6] ++
  (match mode with KeepBounds => [Checking (6,7) s i] | OmitBounds => [] end)
  ++ [Loading (6,9) s i].

Theorem split_before_correspondence h u s i :
  replay split_before h u s i =
  (split_trace KeepBounds s i, observe (mem_run KeepBounds h u s i read_split)).
Proof.
  replay_paths h u s i.
Qed.

Lemma split_accesses mode s i :
  filter is_access (split_trace mode s i) = expected_accesses mode s i.
Proof.
  unfold split_trace, expected_accesses, outside.
  destruct (i <? 0)%Z, (count s <=? i)%Z, mode; reflexivity.
Qed.

Theorem split_before_correct h u s xs i :
  represents h u s xs -> i64 i -> implements split_before h u s xs i.
Proof.
  intros Rep Signed. apply (from_memory _ KeepBounds); try assumption.
  - unfold execute_graph. rewrite split_before_correspondence. reflexivity.
  - rewrite split_before_correspondence. apply split_accesses.
Qed.
