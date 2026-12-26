(* Ordinary par for. Only item ordinals occur in this partition.
   A callback may mutate the items in its own half-open interval. *)
From Stdlib Require Import List ZArith Lia Permutation.
Require KernelPool.
Import ListNotations.
Open Scope Z_scope.

Definition limit := 9223372036854775807.
Definition grain g := Z.max 1 g.
Definition count n g :=
  if n =? 0 then 0 else Z.min 512 (Z.max 1 (n / grain g)).
Definition size n g := n / count n g.
Definition extra n g := n mod count n g.
Definition start n g j := j * size n g + Z.min j (extra n g).
Definition bonus n g j := if j <? extra n g then 1 else 0.
Definition finish n g j := start n g j + size n g + bonus n g j.
Definition owns n g j i := 0 <= j < count n g /\ start n g j <= i < finish n g j.
Definition ids n g := seq 0 (Z.to_nat (count n g)).

Theorem empty g : ids 0 g = [] /\ forall j i, ~ owns 0 g j i.
Proof.
  split; [reflexivity|]. intros j i [[A B] _]. change (j < 0) in B. lia.
Qed.

Theorem plan n g :
  0 < n <= limit -> g <= limit ->
  1 <= grain g <= limit /\ 0 <= n / grain g <= n /\
  1 <= count n g <= Z.min 512 n /\
  Z.min n (grain g) <= size n g <= n /\ 0 <= extra n g < count n g /\
  n = count n g * size n g + extra n g /\
  (n < grain g -> count n g = 1 /\ size n g = n /\ extra n g = 0).
Proof.
  intros N G. assert (P : 1 <= grain g <= limit) by (unfold grain; lia).
  assert (B : 0 <= n / grain g <= n).
  { split; [apply Z.div_pos; lia|apply Z.div_le_upper_bound; nia]. }
  assert (C : count n g = Z.min 512 (Z.max 1 (n / grain g))).
  { unfold count. now rewrite (proj2 (Z.eqb_neq n 0) ltac:(lia)). }
  assert (K : 1 <= count n g <= Z.min 512 n) by lia.
  assert (F : count n g * Z.min n (grain g) <= n).
  { pose proof (Z.div_mod n (grain g) ltac:(lia)).
    pose proof (Z.mod_pos_bound n (grain g) ltac:(lia)).
    destruct (Z.eq_dec (count n g) 1) as [->|Many]; [lia|].
    assert (count n g <= n / grain g) by lia. nia. }
  assert (S : Z.min n (grain g) <= size n g <= n).
  { unfold size. split; [apply Z.div_le_lower_bound; lia|apply Z.div_le_upper_bound; nia]. }
  pose proof (Z.div_mod n (count n g) ltac:(lia)) as E.
  pose proof (Z.mod_pos_bound n (count n g) ltac:(lia)) as R.
  fold (size n g) (extra n g) in E. fold (extra n g) in R.
  split; [exact P|]. split; [exact B|]. split; [exact K|].
  split; [exact S|]. split; [exact R|]. split; [exact E|].
  intro Short. rewrite Z.div_small in C by lia. lia.
Qed.

Lemma adjacent n g j : finish n g j = start n g (j+1).
Proof.
  unfold finish, start, bonus. destruct (j <? extra n g) eqn:B;
    [apply Z.ltb_lt in B|apply Z.ltb_ge in B]; nia.
Qed.

Lemma ordered n g :
  0 < n <= limit -> g <= limit ->
  start n g 0 = 0 /\ start n g (count n g) = n /\
  forall a b, a <= b -> start n g a <= start n g b.
Proof.
  intros N G. destruct (plan _ _ N G) as (P & _ & _ & S & R & E & _).
  unfold start. split; [lia|]. split; [lia|]. intros a b L. nia.
Qed.

(* Bound the product and each addition separately. In particular, do
   not evaluate q+1 unconditionally when a single chunk has size MAX. *)
Theorem chunk_bounds n g j :
  0 < n <= limit -> g <= limit -> 0 <= j < count n g ->
  0 <= j * size n g <= start n g j /\
  0 <= Z.min j (extra n g) <= j /\
  start n g j < start n g j + size n g <= finish n g j /\
  finish n g j <= n /\
  Z.min n (grain g) <= size n g + bonus n g j <= n.
Proof.
  intros N G J. destruct (plan _ _ N G) as (P & _ & _ & S & R & _).
  destruct (ordered _ _ N G) as [A [Z M]].
  assert (B : finish n g j <= n).
  { rewrite adjacent. etransitivity; [apply M|rewrite Z; reflexivity]. lia. }
  unfold finish in B |- *. unfold start in B |- *. unfold bonus in B |- *.
  destruct (j <? extra n g); repeat split; nia.
Qed.

Theorem item_bound n g j i :
  0 < n <= limit -> g <= limit -> owns n g j i ->
  0 <= i < n /\ i+1 <= limit.
Proof.
  intros N G [J I]. destruct (chunk_bounds _ _ _ N G J) as (A & _ & _ & B & _). lia.
Qed.

Theorem disjoint n g i a b :
  0 < n <= limit -> g <= limit -> owns n g a i -> owns n g b i -> a = b.
Proof.
  intros N G [A [X Y]] [B [U V]].
  rewrite adjacent in Y,V. destruct (ordered _ _ N G) as [_ [_ M]].
  destruct (Z.lt_trichotomy a b) as [L|[E|R]]; [|exact E|].
  - specialize (M (a+1) b ltac:(lia)). lia.
  - specialize (M (b+1) a ltac:(lia)). lia.
Qed.

(* Grow the covered prefix by one adjacent interval. *)
Lemma prefix n g i (k : nat) :
  0 <= i < start n g (Z.of_nat k) ->
  exists j, (j < k)%nat /\ start n g (Z.of_nat j) <= i < finish n g (Z.of_nat j).
Proof.
  induction k as [|k IH]; intros [L H].
  - unfold start in H. rewrite Nat2Z.inj_0 in H. lia.
  - destruct (Z_lt_ge_dec i (start n g (Z.of_nat k))) as [B|B].
    + destruct (IH (conj L B)) as [j [J R]]. exists j. split; [lia|exact R].
    + exists k. rewrite adjacent. rewrite Nat2Z.inj_succ in H. unfold Z.succ in H. lia.
Qed.

Definition coverage n g done :=
  forall i, 0 <= i < n ->
  exists j, count_occ Nat.eq_dec done j = 1%nat /\ owns n g (Z.of_nat j) i /\
    forall other, owns n g (Z.of_nat other) i -> other = j.

Theorem cover n g done :
  0 < n <= limit -> g <= limit -> Permutation done (ids n g) -> coverage n g done.
Proof.
  intros N G P i I. destruct (ordered _ _ N G) as [_ [End _]].
  pose proof (plan _ _ N G) as (_ & _ & K & _).
  destruct (prefix n g i (Z.to_nat (count n g)) ltac:(rewrite Z2Nat.id, End by lia; lia))
    as [j [B R]].
  assert (O : owns n g (Z.of_nat j) i) by (split; [lia|exact R]).
  exists j. split.
  - rewrite (proj1 (Permutation_count_occ Nat.eq_dec _ _) P).
    apply (proj1 (NoDup_count_occ' _ _) (seq_NoDup _ _)). rewrite in_seq. lia.
  - split; [exact O|]. intros other Other. apply Nat2Z.inj. exact (disjoint _ _ _ _ _ N G Other O).
Qed.

Theorem after_join n g h s :
  0 < n <= limit -> g <= limit ->
  KernelPool.reachable h (Z.to_nat (count n g)) s -> KernelPool.barrier s ->
  coverage n g (KernelPool.completed s) /\ KernelPool.live s = [] /\
  forall t, ~ KernelPool.step (Z.to_nat (count n g)) s t.
Proof.
  intros N G H J. destruct (KernelPool.joined _ _ _ H J) as (r & d & E & _ & P).
  split; [apply cover; [exact N|exact G|now rewrite E]|].
  split; [now rewrite E|exact (KernelPool.quiescent _ _ _ H J)].
Qed.
