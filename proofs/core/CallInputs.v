(* The calling convention consumes an ordered list of distinct, live,
   unborrowed owners. The real next-loan counter can exceed one. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Loans Mutation Machine Frames CoreValues JoinFacts JoinFlow LoopFacts
  Obligations LinearExit Isolation.
Import ListNotations.
Open Scope nat_scope.

Definition ids := map resource.
Definition owned w ps := Forall (deliverable w) ps /\ NoDup (ids ps).

Lemma packet_older w p : deliverable w p -> resource p < fresh w.
Proof.
  intros [n [S _ [z [_ K]]]]. exact (proj1 (proj1 S _ _ K)).
Qed.

Lemma owner_older w ps k :
  Forall (deliverable w) ps -> In k (ids ps) -> k < fresh w.
Proof.
  intros F I. unfold ids in I. apply in_map_iff in I as (p & <- & I).
  rewrite Forall_forall in F. exact (packet_older _ _ (F _ I)).
Qed.

Definition arguments (ps : list packet) : registers := fun i =>
  option_map (fun p => Handle (resource p) (location p) 0) (nth_error ps i).

Lemma arguments_hidden ps j : ~ In j (ids ps) -> hidden j (arguments ps).
Proof.
  intros N i k a u. unfold arguments. destruct (nth_error ps i) eqn:E; [|discriminate].
  intro H. injection H as <- _ _. intros ->. apply N. unfold ids. apply in_map.
  now apply nth_error_In in E.
Qed.

Lemma arguments_inventory ps :
  inventory (arguments ps) (seq 0 (length ps)) = ids ps.
Proof.
  induction ps as [|p ps IH]; [reflexivity|].
  cbn [length seq]. unfold inventory, ids in *. cbn [flat_map map].
  rewrite <- seq_shift. change (resource p :: flat_map (owned_id (arguments (p::ps)))
    (map S (seq 0 (length ps))) = resource p :: map resource ps). f_equal.
  rewrite <- IH. generalize (seq 0 (length ps)). intro xs. induction xs; [reflexivity|].
  cbn [map flat_map]. now rewrite IHxs.
Qed.

Definition arg_slot w ps i :=
  match nth_error ps i with Some p => resource p | None => fresh w + i end.
Definition arg_addr ps i :=
  match nth_error ps i with Some p => location p | None => 0%Z end.

Lemma arg_distinct w ps :
  owned w ps -> forall i j, arg_slot w ps i = arg_slot w ps j -> i = j.
Proof.
  intros [D N] i j. unfold arg_slot. rewrite Forall_forall in D.
  destruct (nth_error ps i) as [p|] eqn:I, (nth_error ps j) as [q|] eqn:J; intro E.
  - apply (proj1 (NoDup_nth_error _) N).
    + unfold ids. rewrite length_map. apply nth_error_Some. congruence.
    + unfold ids. rewrite !nth_error_map, I, J. cbn [option_map]. now rewrite E.
  - pose proof (packet_older _ _ (D _ (nth_error_In _ _ I))). lia.
  - pose proof (packet_older _ _ (D _ (nth_error_In _ _ J))). lia.
  - lia.
Qed.

Definition arg_facts w ps : summary := fun i =>
  match nth_error ps i with
  | Some p =>
      let n := match slots w (resource p) with
               | Some c => next_loan (ledger c)
               | None => 0
               end in [Points i [] n []]
  | None => [Unavailable]
  end.

Theorem arguments_ready w ps :
  safe w -> owned w ps ->
  exists D, rank_models D (inputs (length ps)) w (arguments ps).
Proof.
  intros S Own. exists (Layout (arg_slot w ps) (arg_addr ps) (arg_distinct _ _ Own)).
  pose proof (proj1 Own) as D. rewrite Forall_forall in D. apply represent with (G:=arg_facts w ps).
  - split; [exact S|]. intro i. unfold arg_facts, arguments.
    destruct (nth_error ps i) as [p|] eqn:E.
    + destruct (D _ (nth_error_In _ _ E)) as [n F].
      destruct (content _ _ _ _ _ F) as (z & _ & K). rewrite K.
      eexists. split; [now left|].
      cbn [realizes slot addr]. unfold arg_slot, arg_addr. rewrite E.
      split; [reflexivity|]. split; [now exists []|exact F].
    + exists Unavailable. split; [now left|exact I].
  - intros i f. unfold arg_facts, inputs.
    destruct (nth_error ps i) eqn:E; intros [<-|[]].
    + assert (B : i < length ps) by (apply nth_error_Some; congruence).
      rewrite (proj2 (Nat.ltb_lt _ _) B). now left.
    + apply nth_error_None in E. rewrite (proj2 (Nat.ltb_ge _ _) E). now left.
Qed.
