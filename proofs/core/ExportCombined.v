From Stdlib Require Import List ZArith.
Require Import ReadAt Storage Slices ExportSyntax ExportExec ExportProof ExportPair
  Imported ExportExamples.
Import ListNotations.
Open Scope nat_scope.

Theorem combined_before_valid : validate combined_before = true.
Proof. reflexivity. Qed.

Definition joined s i := if (i <? 0)%Z then true else (count s <=? i)%Z.
Definition combined_trace s i :=
  let lo := (i <? 0)%Z in
  let hi := (count s <=? i)%Z in
  let answer := joined s i in
  [Enter 0; SetBool (0,5) 3 lo; SetBool (0,7) 4 lo; Tested (0,9) lo] ++
  (if lo then [Enter 4; SetBool (4,0) 5 true] else
    [Enter 3; Measured (3,3) s; SetBool (3,7) 9 hi;
     SetBool (3,9) 10 hi; SetBool (3,10) 5 hi]) ++
  [Enter 5; SetBool (5,1) 11 answer; Tested (5,2) answer] ++
  if answer then [Enter 1] else
    [Enter 2; Enter 6; Checking (6,7) s i; Loading (6,9) s i].

(* Reduce both incoming frames through the actual copy at [5,1]. *)
Theorem combined_correspondence h u s i :
  replay combined_before h u s i =
  (combined_trace s i, observe (mem_run KeepBounds h u s i read_at)).
Proof. replay_paths h u s i. Qed.

Definition join_event e :=
  match e with SetBool _ 5 _ | SetBool _ 11 _ | Tested (5,2) _ => true | _ => false end.

Theorem combined_join h u s xs i :
  represents h u s xs ->
  let answer := holds xs i outside_guard in
  filter join_event (fst (replay combined_before h u s i)) =
    [SetBool (if (i <? 0)%Z then (4,0) else (3,10)) 5 answer;
     SetBool (5,1) 11 answer; Tested (5,2) answer].
Proof.
  intro Rep. rewrite combined_correspondence.
  cbn [fst outside_guard holds test word]. unfold combined_trace, joined.
  rewrite (length_ok _ _ _ _ Rep).
  destruct (i <? 0)%Z, (lengthZ xs <=? i)%Z; reflexivity.
Qed.

Theorem combined_before_correct h u s xs i :
  represents h u s xs -> i64 i -> implements combined_before h u s xs i.
Proof.
  intros Rep Signed. apply (from_memory _ KeepBounds); try assumption.
  - unfold execute_graph. rewrite combined_correspondence. reflexivity.
  - rewrite combined_correspondence. cbn [fst].
    unfold combined_trace, joined, expected_accesses, outside.
    destruct (i <? 0)%Z, (count s <=? i)%Z; reflexivity.
Qed.

Theorem combined_pair :
  validate_pair combined_before combined_after
    combined_before_claim combined_after_claim = true /\
  action combined_before_claim = Retained /\ combined_before = combined_after /\
  checks combined_after = [((6,7), Bounds 0 (Copy 14))] /\
  loads combined_after = [((6,9), Assign 15 (Indexed 0 (Copy 14)))].
Proof. repeat split; reflexivity. Qed.

Theorem combined_after_correct h u s xs i :
  represents h u s xs -> i64 i -> implements combined_after h u s xs i.
Proof. rewrite <- (proj1 (proj2 (proj2 combined_pair))). apply combined_before_correct. Qed.

Theorem combined_preserved h u s xs i :
  represents h u s xs -> i64 i ->
  exists out, execute_graph combined_before h u s i = Completed out /\
              execute_graph combined_after h u s i = Completed out /\ contract xs i out.
Proof.
  intros Rep Signed. apply defined_equivalence.
  - now apply combined_before_correct.
  - now apply combined_after_correct.
Qed.

Example wrong_short_answer :
  let wrong := change combined_before (4,0) (Assign 5 (Use (BoolLit false))) in
  validate wrong = true /\ run_old wrong full_view (-1)%Z = Trapped (6,7) (-1)%Z 2%Z.
Proof. split; reflexivity. Qed.

Example missing_join_input :
  let wrong := edit combined_before (4,0) None in
  validate wrong = false /\ run_old wrong full_view (-1)%Z = Stuck /\
  run_old wrong full_view 1%Z = Completed (Returned 42).
Proof. repeat split; reflexivity. Qed.

Example combined_boundaries :
  boundaries combined_before = expected /\ boundaries combined_after = expected.
Proof. split; reflexivity. Qed.
