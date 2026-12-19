(* Ingot Core, an acyclic fragment for read_at.
   The inputs are a stable slice of initialized words and a signed index.
   The state has no writes, external requests, allocation or looping. *)
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

Definition i64 (z : Z) : Prop := -(2^63) <= z < 2^63.
Definition lengthZ (xs : list Z) : Z := Z.of_nat (length xs).
Definition valid (xs : list Z) (i : Z) : Prop :=
  Forall i64 xs /\ lengthZ xs <= 2^62 /\ i64 i.

(* Typed by construction. Operands denote words, comparisons denote
   booleans, and each branch ends in a load/return or typed failure. *)
Inductive operand := Zero | Index | Length.
Inductive comparison := Lt (x y : operand) | Ge (x y : operand).
Inductive code :=
| FailOutside
| ReturnAt (offset : operand)
| Branch (test : comparison) (yes no : code).

Inductive outcome :=
| Returned (value : Z)
| Outside
| T01 (index size : Z).

Definition word (xs : list Z) (i : Z) (e : operand) : Z :=
  match e with Zero => 0 | Index => i | Length => lengthZ xs end.

Definition test (xs : list Z) (i : Z) (c : comparison) : bool :=
  match c with
  | Lt x y => word xs i x <? word xs i y
  | Ge x y => word xs i y <=? word xs i x
  end.

(* Z.to_nat maps negative values to zero. Reject them before conversion. *)
Definition checked (xs : list Z) (j : Z) : outcome :=
  if j <? 0 then T01 j (lengthZ xs)
  else match nth_error xs (Z.to_nat j) with
       | Some v => Returned v
       | None => T01 j (lengthZ xs)
       end.

(* Parameterizing a load lets a second evaluator implement the same code.
   The normative semantics below always uses checked. *)
Fixpoint execute (load : list Z -> Z -> outcome)
    (xs : list Z) (i : Z) (p : code) : outcome :=
  match p with
  | FailOutside => Outside
  | ReturnAt x => load xs (word xs i x)
  | Branch c yes no =>
      if test xs i c then execute load xs i yes else execute load xs i no
  end.

Definition run := execute checked.

(* A separate expression grammar models short-circuiting in the guard.
   This is a hand translation of the two examples, not a source parser. *)
Inductive guard := Compare (c : comparison) | OrElse (l r : guard).

Fixpoint holds (xs : list Z) (i : Z) (g : guard) : bool :=
  match g with
  | Compare c => test xs i c
  | OrElse l r => if holds xs i l then true else holds xs i r
  end.

Fixpoint lower (g : guard) (yes no : code) : code :=
  match g with
  | Compare c => Branch c yes no
  | OrElse l r => lower l yes (lower r yes no)
  end.

Theorem lower_correct xs i g yes no :
  run xs i (lower g yes no) =
  if holds xs i g then run xs i yes else run xs i no.
Proof.
  revert yes no. induction g as [c | l IHl r IHr]; intros yes no.
  - reflexivity.
  - cbn [lower holds]. rewrite IHl, IHr.
    destruct (holds xs i l); reflexivity.
Qed.

Definition outside_guard :=
  OrElse (Compare (Lt Index Zero)) (Compare (Ge Index Length)).
Definition read_at := lower outside_guard FailOutside (ReturnAt Index).
Definition read_split :=
  Branch (Lt Index Zero) FailOutside
    (Branch (Ge Index Length) FailOutside (ReturnAt Index)).

Theorem same_core : read_at = read_split.
Proof. reflexivity. Qed.

(* Independent specification. A valid element at a signed index must have
   a natural position whose embedding equals that index. No truncating cast
   or executable guard appears in this definition. *)
Definition at_position (xs : list Z) (i v : Z) : Prop :=
  exists k : nat, Z.of_nat k = i /\ nth_error xs k = Some v.

Definition in_range (xs : list Z) (i : Z) : Prop := 0 <= i < lengthZ xs.

Definition contract (xs : list Z) (i : Z) (out : outcome) : Prop :=
  match out with
  | Returned v => in_range xs i /\ at_position xs i v
  | Outside => i < 0 \/ lengthZ xs <= i
  | T01 _ _ => False
  end.

Lemma index_exists xs i :
  in_range xs i -> exists v, nth_error xs (Z.to_nat i) = Some v.
Proof.
  unfold in_range, lengthZ. intros Hi.
  assert (Hpos : (Z.to_nat i < length xs)%nat) by lia.
  apply (proj2 (nth_error_Some _ _)) in Hpos.
  destruct (nth_error xs (Z.to_nat i)) as [v | ].
  - exists v. reflexivity.
  - contradiction.
Qed.

Lemma checked_in_range xs i :
  in_range xs i ->
  exists v, checked xs i = Returned v /\ at_position xs i v.
Proof.
  intros H. destruct (index_exists xs i H) as [v Hv].
  destruct H as [Hlo Hhi]. exists v. split.
  - unfold checked. rewrite (proj2 (Z.ltb_ge i 0) Hlo), Hv. reflexivity.
  - exists (Z.to_nat i). split; [apply Z2Nat.id | ]; assumption.
Qed.

(* The mathematical result is stronger than needed. It also holds when
   the integer inputs are outside the representable machine range. *)
Theorem read_at_correct xs i : contract xs i (run xs i read_at).
Proof.
  rewrite same_core. cbn [read_split run execute test word].
  destruct (i <? 0) eqn:Hlo.
  - apply Z.ltb_lt in Hlo. left. exact Hlo.
  - apply Z.ltb_ge in Hlo. destruct (lengthZ xs <=? i) eqn:Hhi.
    + apply Z.leb_le in Hhi. right. exact Hhi.
    + apply Z.leb_gt in Hhi.
      assert (H : in_range xs i) by (split; assumption).
      destruct (checked_in_range xs i H) as [v [Hret Hv]].
      rewrite Hret. split; assumption.
Qed.

Corollary outside_iff xs i :
  run xs i read_at = Outside <-> i < 0 \/ lengthZ xs <= i.
Proof.
  pose proof (read_at_correct xs i) as H.
  destruct (run xs i read_at); cbn [contract in_range] in H.
  - destruct H as [[Hlo Hhi] _]. split; [discriminate | lia].
  - split; [intros _; exact H | intros _; reflexivity].
  - contradiction.
Qed.

Corollary returned_iff xs i v :
  run xs i read_at = Returned v <-> at_position xs i v.
Proof.
  split.
  - intro E. pose proof (read_at_correct xs i) as H.
    rewrite E in H. exact (proj2 H).
  - intros [k [Hk Hnth]]. subst i.
    assert (Hk : (k < length xs)%nat).
    { apply (proj1 (nth_error_Some xs k)). rewrite Hnth. discriminate. }
    rewrite same_core. cbn [read_split run execute test word].
    assert (Hlo : (Z.of_nat k <? 0) = false) by (apply Z.ltb_ge; lia).
    assert (Hhi : (lengthZ xs <=? Z.of_nat k) = false).
    { apply Z.leb_gt. unfold lengthZ. lia. }
    unfold checked. rewrite Hlo, Hhi, Nat2Z.id, Hnth. reflexivity.
Qed.

Corollary no_trap xs i j n : run xs i read_at <> T01 j n.
Proof.
  pose proof (read_at_correct xs i) as H.
  intro E. rewrite E in H. exact H.
Qed.

(* The element returned by a valid Ingot call is an i64. *)
Theorem read_at_i64 xs i :
  valid xs i ->
  contract xs i (run xs i read_at) /\
  (forall v, run xs i read_at = Returned v -> i64 v).
Proof.
  intros [Hwords _]. split; [apply read_at_correct | ].
  intros v Hret. pose proof (read_at_correct xs i) as H.
  rewrite Hret in H. destruct H as [_ [k [_ Hnth]]].
  apply (proj1 (Forall_forall _ _) Hwords v).
  exact (nth_error_In _ _ Hnth).
Qed.

(* Concrete controls. Each mutation allows a real T01 trap. *)
Definition missing_lower :=
  Branch (Ge Index Length) FailOutside (ReturnAt Index).
Definition strict_upper :=
  Branch (Lt Index Zero) FailOutside
    (Branch (Lt Length Index) FailOutside (ReturnAt Index)).

Example negative_index : run [24; 42] (-1) read_at = Outside.
Proof. reflexivity. Qed.
Example empty_slice : run [] 0 read_at = Outside.
Proof. reflexivity. Qed.
Example last_index : run [24; 42] 1 read_at = Returned 42.
Proof. reflexivity. Qed.
Example past_end : run [24; 42] 2 read_at = Outside.
Proof. reflexivity. Qed.
Example missing_lower_traps : run [24; 42] (-1) missing_lower = T01 (-1) 2.
Proof. reflexivity. Qed.
Example strict_upper_traps : run [24; 42] 2 strict_upper = T01 2 2.
Proof. reflexivity. Qed.

(* Returning the first element may be safe yet violate the contract. *)
Example wrong_value_rejected :
  ~ contract [24; 42] 1
    (run [24; 42] 1 (lower outside_guard FailOutside (ReturnAt Zero))).
Proof.
  intros [_ [k [Hk Hnth]]].
  assert (k = 1%nat) by lia. subst k. discriminate.
Qed.

Print Assumptions lower_correct.
Print Assumptions same_core.
Print Assumptions read_at_correct.
Print Assumptions outside_iff.
Print Assumptions returned_iff.
Print Assumptions no_trap.
Print Assumptions read_at_i64.
