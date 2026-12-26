(* Mutable chunks of the remaining slice. All offsets are logical
   element indices, including for a zero-sized element type. *)
From Stdlib Require Import List Arith ZArith Lia Permutation.
Require Import ParReduce.
Require SliceSplit ParRange KernelPool.
Import ListNotations.
Open Scope nat_scope.

Lemma count n w :
  0 < w -> chunks n w <= n /\ (chunks n w = 0 <-> n = 0).
Proof.
  intro W. unfold chunks. destruct (n =? 0) eqn:E.
  - apply Nat.eqb_eq in E. lia.
  - apply Nat.eqb_neq in E. pose proof (Nat.div_mod (n-1) w ltac:(lia)). nia.
Qed.

Lemma boundary n w i :
  0 < w -> i <= chunks n w ->
  cut n w i = Nat.min n (i*w) /\ (i < chunks n w -> i*w < n).
Proof.
  intros W I. pose proof (total n w W). unfold cut.
  destruct (i =? chunks n w) eqn:E;
    [apply Nat.eqb_eq in E|apply Nat.eqb_neq in E]; nia.
Qed.

(* The endpoint product can exceed MAX. Only the interior branch
   evaluates it. The subtraction and division require nonempty input. *)
Theorem bounds n w m :
  (Z.of_nat n <= ParRange.limit)%Z -> 0 < w -> m <= chunks n w ->
  (Z.of_nat (chunks n w) <= ParRange.limit)%Z /\
  (0 < n -> n-1 < n /\ (n-1)/w < n /\ chunks n w = 1 + (n-1)/w) /\
  (m = chunks n w -> cut n w m = n) /\
  (m < chunks n w -> cut n w m = m*w /\ m*w < n) /\
  cut n w m <= n /\ n-cut n w m <= n.
Proof.
  intros N W M. pose proof (count n w W). pose proof (boundary n w m W M) as [C P].
  repeat split; try lia.
  - pose proof (Nat.div_mod (n-1) w ltac:(lia)). nia.
  - unfold chunks. now rewrite (proj2 (Nat.eqb_neq n 0) ltac:(lia)).
  - intro E. subst m. unfold cut. now rewrite Nat.eqb_refl.
Qed.

(* An arbitrary subslice of complete items, including the empty ends.
   All of its relative cuts agree with the original absolute cuts. *)
Theorem interval n w a b :
  0 < w -> a <= b -> b <= chunks n w ->
  let lo := cut n w a in let hi := cut n w b in
  lo <= hi /\ hi <= n /\ chunks (hi-lo) w = b-a /\
  forall i, i <= b-a -> lo + cut (hi-lo) w i = cut n w (a+i).
Proof.
  intros W A B lo hi. destruct (Nat.eq_dec a b) as [->|L].
  - pose proof (boundary n w b W B). unfold lo,hi.
    rewrite !Nat.sub_diag. repeat split; try lia; try reflexivity.
    intros i I. assert (i = 0) by lia. subst i.
    change (cut n w b + 0 = cut n w (b+0)). now rewrite !Nat.add_0_r.
  - unfold lo,hi. assert (E : cut n w a = a*w).
    { unfold cut. now rewrite (proj2 (Nat.eqb_neq a (chunks n w)) ltac:(lia)). }
    rewrite E. destruct (reduce_chunks n w a b W ltac:(lia) B) as (P & Q & R & T).
    exact (conj (Nat.lt_le_incl _ _ P) (conj Q (conj R T))).
Qed.

Theorem split n w m :
  0 < w -> m <= chunks n w ->
  let p := cut n w m in
  p <= n /\ chunks p w = m /\ chunks (n-p) w = chunks n w-m /\
  forall i j, i < p -> j < n-p -> i < p+j < n.
Proof.
  intros W M p.
  assert (L : cut n w 0 = 0) by (pose proof (boundary n w 0 W ltac:(lia)); nia).
  assert (R : cut n w (chunks n w) = n) by (unfold cut; now rewrite Nat.eqb_refl).
  destruct (interval n w 0 m W ltac:(lia) M) as (_ & P & A & _).
  destruct (interval n w m (chunks n w) W M ltac:(lia)) as (_ & _ & B & _).
  rewrite L, !Nat.sub_0_r in A. rewrite R in B.
  split; [exact P|]. split; [exact A|]. split; [exact B|].
  intros i j I J.
  pose proof (proj2 (SliceSplit.split_indices (Z.of_nat n) (Z.of_nat p) ltac:(unfold p; lia))
    (Z.of_nat i) (Z.of_nat j) ltac:(lia) ltac:(lia)). lia.
Qed.

Theorem next n w :
  0 < w -> 0 < n ->
  let t := Nat.min w n in
  0 < t <= n /\ t = cut n w 1 /\ chunks t w = 1 /\
  chunks (n-t) w = chunks n w - 1.
Proof.
  intros W N t. pose proof (count n w W).
  destruct (split n w 1 W ltac:(lia)) as (P & L & R & _).
  assert (E : t = cut n w 1) by (pose proof (boundary n w 1 W ltac:(lia)); unfold t; nia).
  rewrite E. repeat split; lia.
Qed.

Definition contains n w j x :=
  j < chunks n w /\ cut n w j <= x < cut n w (S j).

Theorem item n w j :
  0 < w -> j < chunks n w ->
  let p := cut n w j in let q := cut n w (S j) in
  p = j*w /\ p < q <= n /\ q-p = Nat.min w (n-p) /\
  (S j < chunks n w -> q-p = w) /\ (S j = chunks n w -> q = n).
Proof.
  intros W J p q. pose proof (boundary n w j W ltac:(lia)).
  pose proof (boundary n w (S j) W J). pose proof (total n w W).
  unfold p,q. repeat split; nia.
Qed.

Theorem exact_item n w j x :
  0 < w -> (contains n w j x <-> x < n /\ j = x/w).
Proof.
  intro W. unfold contains.
  pose proof (Nat.div_mod x w ltac:(lia)).
  pose proof (Nat.mod_upper_bound x w ltac:(lia)).
  split.
  - intros [J [A B]]. pose proof (item _ _ _ W J).
    pose proof (boundary n w (S j) W J). cbv zeta in *. split; nia.
  - intros [N ->]. pose proof (total n w W).
    assert (J : x/w < chunks n w) by nia. pose proof (item _ _ _ W J).
    cbv zeta in *. repeat split; nia.
Qed.

(* A worker or iterator may start on either child or on the remainder
   after earlier yields. Translate both the ordinal and the element. *)
Theorem offset n w a b j x :
  0 < w -> a <= b -> b <= chunks n w ->
  let p := cut n w a in let q := cut n w b in
  contains (q-p) w j x <-> j < b-a /\ contains n w (a+j) (p+x).
Proof.
  intros W A B p q. destruct (interval _ _ _ _ W A B) as (_ & _ & C & E).
  fold p q in C,E. unfold contains. rewrite C.
  destruct (lt_dec j (b-a)) as [L|L]; [|lia].
  pose proof (E j ltac:(lia)). pose proof (E (S j) L) as R.
  rewrite Nat.add_succ_r in R. lia.
Qed.

(* A finite tree retains every yield alongside every remaining iterator.
   A consumed parent is replaced by its children. Exhaustion adds no yield.
   Operations on opposite sides of a split can occur in either order. *)
Record span := Span { base : nat; first : nat; len : nat }.
Inductive frontier w : nat -> nat -> nat -> list span -> Prop :=
| Rest a j n : frontier w a j n [Span a j n]
| Yield a j n xs : 0 < n ->
    let t := Nat.min w n in
    frontier w (a+t) (j+1) (n-t) xs ->
    frontier w a j n (Span a j t :: xs)
| Divide a j n m xs ys : m <= chunks n w ->
    let p := cut n w m in
    frontier w a j p xs -> frontier w (a+p) (j+m) (n-p) ys ->
    frontier w a j n (xs ++ ys).

Definition elements s := seq (base s) (len s).
Definition ordinals w s := seq (first s) (chunks (len s) w).

Lemma consecutive a n p :
  p <= n -> seq a p ++ seq (a+p) (n-p) = seq a n.
Proof. intro P. rewrite <- seq_app. f_equal. lia. Qed.

Theorem ordered w a j n xs :
  0 < w -> frontier w a j n xs ->
  flat_map elements xs = seq a n /\ flat_map (ordinals w) xs = seq j (chunks n w).
Proof.
  intros W F. induction F as [a j n|a j n xs N t _ [E O]|a j n m xs ys M p _ [E O] _ [D Q]].
  - unfold elements, ordinals. cbn [flat_map base first len]. now rewrite !app_nil_r.
  - destruct (next n w W N) as (T & _ & L & R). fold t in T,L,R.
    cbn [flat_map]. rewrite E,O. unfold elements,ordinals. cbn [base len first].
    rewrite L,R. pose proof (count n w W). split; apply consecutive; lia.
  - destruct (split n w m W M) as (P & L & R & _). fold p in P,L,R.
    rewrite !flat_map_app, E,D,O,Q,L,R. split; now apply consecutive.
Qed.

Corollary exclusive w a j n xs :
  0 < w -> frontier w a j n xs ->
  NoDup (flat_map elements xs) /\ NoDup (flat_map (ordinals w) xs).
Proof.
  intros W F. destruct (ordered _ _ _ _ _ W F) as [E O]. rewrite E,O. split; apply seq_NoDup.
Qed.

(* A pool job owns consecutive chunk ordinals. Each ordinal owns
   consecutive logical elements in the original remaining slice. *)
Definition work n w g id j x :=
  ParRange.owns (Z.of_nat (chunks n w)) g (Z.of_nat id) (Z.of_nat j) /\
  contains n w j x.
Definition jobs n w g := Z.to_nat (ParRange.count (Z.of_nat (chunks n w)) g).

Theorem workers n w g h s :
  (Z.of_nat n <= ParRange.limit)%Z -> 0 < w -> (g <= ParRange.limit)%Z ->
  KernelPool.reachable h (jobs n w g) s ->
  NoDup (KernelPool.issued s) /\
  (forall id j id' j' x, work n w g id j x -> work n w g id' j' x ->
    id = id' /\ j = j') /\
  (KernelPool.barrier s -> forall x, x < n ->
    exists id j, count_occ Nat.eq_dec (KernelPool.completed s) id = 1 /\ work n w g id j x).
Proof.
  intros N W G H. pose proof (count n w W).
  split; [exact (Permutation_NoDup (Permutation_sym (KernelPool.claims _ _ _ H))
                  (seq_NoDup _ _))|].
  split.
  - intros id j id' j' x [A I] [B J].
    assert (L : j = j') by (rewrite !exact_item in I,J by exact W; lia).
    subst j'. destruct I as [K _]. split; [|reflexivity].
    apply Nat2Z.inj. eapply ParRange.disjoint; [|exact G|exact A|exact B]. lia.
  - intros B x X.
    assert (I : contains n w (x/w) x) by (rewrite exact_item by exact W; auto).
    assert (P : (0 < Z.of_nat (chunks n w) <= ParRange.limit)%Z) by lia.
    destruct (ParRange.after_join _ _ _ _ P G H B) as [C _].
    destruct (C (Z.of_nat (x/w)) ltac:(destruct I; lia)) as (id & D & A & _).
    exists id,(x/w). exact (conj D (conj A I)).
Qed.
