From Stdlib Require Import List ZArith.
Require Import ReadAt Storage Slices Witness Examples ExportSyntax ExportExec
  ExportPair Imported.
Import ListNotations.
Open Scope nat_scope.

Definition change g p o := edit g p (Some o).
Definition full_view := Slice base_ptr 2%Z.
Definition run_old g view i := execute_graph g old_heap alice view i.
Definition split_candidate g :=
  validate_pair split_before g split_before_claim split_after_claim.

(* Force a guard to fall through, leaving all operand evaluation intact. *)
Definition no_lower g := change g (0,8) (Cond (BoolLit false) 1 2).
Definition no_upper g := change g (3,13) (Cond (BoolLit false) 4 5).

Example negative :
  run_old (no_lower split_before) full_view (-1)%Z = Trapped (6,7) (-1)%Z 2%Z /\
  run_old (no_lower split_after) full_view (-1)%Z = Stuck.
Proof. split; reflexivity. Qed.

(* Even a perfectly aligned pair can fail the semantic premise. This edit
   also invalidates both file fingerprints, tested independently in Python. *)
Example weakened_pair :
  validate_pair (no_upper split_before) (no_upper split_after)
    split_before_claim split_after_claim = true /\
  ~ Forall safe_probe (fst (replay (no_upper split_before) old_heap alice short_view 1%Z)).
Proof.
  split; [reflexivity|]. intro Safe.
  apply Forall_forall with (x := Checking (6,7) short_view 1%Z) in Safe.
  - discriminate.
  - vm_compute. intuition congruence.
Qed.

Example same_backing :
  data full_view = data short_view /\
  run_old split_after full_view 1%Z = Completed (Returned 42) /\
  run_old split_after short_view 1%Z = Completed Outside /\
  load_slice OmitBounds old_heap alice short_view 1 = Some (Returned 42) /\
  run_old (no_upper split_before) short_view 1%Z = Trapped (6,7) 1%Z 1%Z /\
  run_old (no_upper split_after) short_view 1%Z = Stuck.
Proof. repeat split; reflexivity. Qed.

Example substituted_load :
  let wrong := change split_after (6,9) (Assign 15 (Indexed 0 (Int 0))) in
  validate wrong = true /\ split_candidate wrong = false /\
  run_old wrong full_view 1%Z = Completed (Returned 24).
Proof. repeat split; reflexivity. Qed.

Example substituted_check :
  let wrong := change split_before (6,7) (Bounds 0 (Int 0)) in
  let stale := Claim (6,7) (Bounds 0 (Int 0)) (6,9) Removed in
  validate wrong = true /\ aligned wrong split_before_claim = false /\
  validate_pair wrong split_after stale stale = false.
Proof. repeat split; reflexivity. Qed.

(* The interface supplies only one descriptor. Introduce a second view
   slot in block 6, even giving it a valid copy of the same descriptor.
   Re-number the modified original and point the load at this alias. *)
Definition alias_block (code : rows) :=
  numbered ([Start 16; Assign 16 (Use (Copy 0))] ++
            firstn 13 (map snd code) ++ [End 16] ++ skipn 13 (map snd code)).
Definition alias_graph :=
  let g := split_before in
  let bs := firstn 6 (blocks g) ++ [alias_block (nth 6 (blocks g) [])] in
  change (Graph (interface g) (entry g) (locals g ++ [(Temp,View)]) bs)
         (6,11) (Assign 15 (Indexed 16 (Copy 14))).
Example substituted_descriptor :
  let evidence := Claim (6,9) (Bounds 0 (Copy 14)) (6,11) Removed in
  validate alias_graph = true /\ validate (unchecked alias_graph) = true /\
  run_old alias_graph full_view 1%Z = Completed (Returned 42) /\
  aligned alias_graph evidence = false /\
  validate_pair alias_graph (unchecked alias_graph) evidence evidence = false.
Proof. repeat split; reflexivity. Qed.

Example redirected :
  let wrong := change split_after (0,8) (Cond (Copy 4) 2 2) in
  split_candidate wrong = false /\ run_old wrong full_view (-1)%Z = Stuck.
Proof. split; reflexivity. Qed.

Example false_success :
  let wrong := change split_after (1,10) (Success (Int 0) 6) in
  validate wrong = true /\ split_candidate wrong = false /\
  run_old wrong full_view (-1)%Z = Completed (Returned 0).
Proof. repeat split; reflexivity. Qed.

Example early_end :
  let wrong := change split_after (6,12) (End 15) in
  validate wrong = false /\ run_old wrong full_view 0%Z = Stuck.
Proof. split; reflexivity. Qed.

Example unrelated_deletion :
  split_candidate (edit split_after (6,8) None) = false.
Proof. reflexivity. Qed.

(* A structurally valid redundant copy from the original index also
   violates exact correspondence, even though this input still works. *)
Example same_site_edit :
  let other := change split_after (0,5) (Assign 3 (Less (Copy 1) (Int 0))) in
  validate other = true /\ split_candidate other = false /\
  run_old other full_view 1%Z = Completed (Returned 42).
Proof. repeat split; reflexivity. Qed.

Example cycle :
  let loop := change split_after (2,0) (Jump 2) in
  validate loop = false /\ run_old loop full_view 0%Z = Timeout.
Proof. split; reflexivity. Qed.

Example denied : execute_graph split_after old_heap bob full_view 0%Z = Stuck.
Proof. reflexivity. Qed.

Definition boundaries g :=
  [run_old g full_view (-(2^63))%Z; run_old g full_view (2^63-1)%Z;
   run_old g full_view (-1)%Z; run_old g full_view 0%Z; run_old g full_view 1%Z;
   run_old g full_view 2%Z; run_old g full_view 3%Z; run_old g short_view 1%Z;
   execute_graph g subheap alice subview 1%Z; execute_graph g empty alice sentinel 0%Z].
Definition expected := map Completed
  [Outside; Outside; Outside; Returned 24; Returned 42; Outside; Outside; Outside;
   Returned (-37); Outside].
Example split_boundaries :
  boundaries split_before = expected /\ boundaries split_after = expected.
Proof. split; reflexivity. Qed.
