(* A single statement for clients of any of the four snapshots. *)
From Stdlib Require Import List ZArith Bool.
Require Import ReadAt Slices ExportSyntax ExportExec ExportProof ExportPair Imported
  ExportSplit ExportDeletion ExportCombined.
Import ListNotations.
Open Scope nat_scope.

Definition snapshots := [split_before; split_after; combined_before; combined_after].

Definition shape g :=
  length (locals g) = 16 /\ length (blocks g) = 7 /\ entry g = 0 /\
  params (interface g) = [(0,View); (1,Word)] /\
  filter (fun row => Nat.leb 6 (fst row) && Nat.leb (fst row) 9)
         (nth 6 (blocks g) []) =
    [(6, Assign 14 (Use (Copy 1)))] ++
    (match checks g with [] => [] | _ => [(7, Bounds 0 (Copy 14))] end) ++
    [(8, Start 15); (9, Assign 15 (Indexed 0 (Copy 14)))].

Theorem snapshots_valid : Forall (fun g => validate g = true /\ shape g) snapshots.
Proof. repeat constructor. Qed.

Theorem snapshots_correct h u s xs i :
  represents h u s xs -> i64 i -> Forall (fun g => implements g h u s xs i) snapshots.
Proof.
  intros Rep Signed. unfold snapshots.
  constructor; [now apply split_before_correct|].
  constructor; [now apply split_after_correct|].
  constructor; [now apply combined_before_correct|].
  constructor; [now apply combined_after_correct|constructor].
Qed.

Theorem snapshot_outcomes g h u s xs i :
  In g snapshots -> represents h u s xs -> i64 i ->
  (execute_graph g h u s i = Completed Outside <-> (i < 0 \/ lengthZ xs <= i)%Z) /\
  (forall v, execute_graph g h u s i = Completed (Returned v) <-> at_position xs i v).
Proof.
  intros InG Rep Signed. pose proof (snapshots_correct _ _ _ _ _ Rep Signed) as All.
  apply Forall_forall with (x := g) in All; [|exact InG].
  rewrite (proj1 All). split.
  - rewrite <- outside_iff. split; congruence.
  - intro v. rewrite <- returned_iff. split; congruence.
Qed.
