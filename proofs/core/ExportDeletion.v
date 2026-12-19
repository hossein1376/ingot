From Stdlib Require Import List ZArith.
Require Import ReadAt Storage Slices ExportSyntax ExportExec ExportProof ExportPair
  Imported ExportSplit.
Import ListNotations.
Open Scope nat_scope.

Theorem split_pair :
  validate_pair split_before split_after split_before_claim split_after_claim = true /\
  action split_before_claim = Removed /\
  checks split_before = [((6,7), Bounds 0 (Copy 14))] /\ checks split_after = [] /\
  loads split_before = [((6,9), Assign 15 (Indexed 0 (Copy 14)))] /\
  loads split_after = loads split_before /\
  split_after = edit split_before (6,7) None.
Proof. repeat split; reflexivity. Qed.

Theorem split_after_correspondence h u s i :
  replay split_after h u s i =
  (split_trace OmitBounds s i, observe (mem_run OmitBounds h u s i read_split)).
Proof. replay_paths h u s i. Qed.

Theorem split_after_correct h u s xs i :
  represents h u s xs -> i64 i -> implements split_after h u s xs i.
Proof.
  intros Rep Signed. apply (from_memory _ OmitBounds); try assumption.
  - unfold execute_graph. rewrite split_after_correspondence. reflexivity.
  - rewrite split_after_correspondence. apply split_accesses.
Qed.

Theorem split_preserved h u s xs i :
  represents h u s xs -> i64 i ->
  exists out, execute_graph split_before h u s i = Completed out /\
              execute_graph split_after h u s i = Completed out /\ contract xs i out.
Proof.
  intros Rep Signed. apply defined_equivalence.
  - now apply split_before_correct.
  - now apply split_after_correct.
Qed.

Theorem split_probe_bounds h u s i :
  Forall safe_probe (fst (replay split_before h u s i)).
Proof.
  rewrite split_before_correspondence. cbn [fst]. unfold split_trace.
  destruct (i <? 0)%Z eqn:Lo, (count s <=? i)%Z eqn:Hi;
    repeat constructor; unfold safe_probe, outside; now rewrite Lo, Hi.
Qed.

Corollary split_validated h u s xs i :
  represents h u s xs -> i64 i ->
  execute_graph split_after h u s i = Completed (run xs i read_at).
Proof.
  intros Rep Signed.
  eapply validated_preservation; [exact (proj1 split_pair)| |apply split_probe_bounds].
  exact (proj1 (split_before_correct _ _ _ _ _ Rep Signed)).
Qed.
