(* Integer arithmetic for a checked parallel kernel dispatch. All offsets
   are relative to lo. The per-lane index passed to the kernel is absolute. *)
From Stdlib Require Import List ZArith Lia Permutation.
Require KernelPool.
Import ListNotations.
Open Scope Z_scope.

Definition domain lo hi := 0 <= lo <= hi /\ hi <= 2147483647.
Definition width w := w = 2 \/ w = 4.
Definition grain n := 4 * ((Z.max 256 ((n + 1023) / 1024) + 3) / 4).
Definition chunks n := (n + grain n - 1) / grain n.
Definition start lo hi j := lo + j * grain (hi - lo).
Definition finish lo hi j := Z.min hi (start lo hi j + grain (hi - lo)).

Theorem grain_bits n :
  Z.land (Z.max 256 (Z.shiftr (n + 1023) 10) + 3) (-4) = grain n.
Proof.
  rewrite Z.shiftr_div_pow2 by lia. change (2^10) with 1024.
  change (-4) with (Z.lnot (Z.ones 2)).
  rewrite <- Z.sub_land_same_l, Z.land_ones by lia. change (2^2) with 4.
  unfold grain. pose proof (Z.div_mod (Z.max 256 ((n+1023)/1024)+3) 4 ltac:(lia)). lia.
Qed.

Lemma grain_bounds n :
  0 <= n <= 2147483647 ->
  256 <= grain n <= 2097152 /\ n <= 1024 * grain n /\
  forall w, width w -> (w | grain n).
Proof.
  intro N. unfold grain.
  pose proof (Z.div_mod (n+1023) 1024 ltac:(lia)).
  pose proof (Z.mod_pos_bound (n+1023) 1024 ltac:(lia)).
  set (m := Z.max 256 ((n+1023)/1024)).
  pose proof (Z.div_mod (m+3) 4 ltac:(lia)).
  pose proof (Z.mod_pos_bound (m+3) 4 ltac:(lia)).
  assert (B : 256 <= m <= 2097152 /\ n <= 1024*m) by (unfold m; lia).
  split; [lia|]. split; [lia|]. intros w [-> | ->].
  - exists (2*((m+3)/4)). ring.
  - exists ((m+3)/4). ring.
Qed.

Theorem plan n :
  0 <= n <= 2147483647 ->
  0 <= chunks n <= 1024 /\ (chunks n = 0 <-> n = 0) /\
  (chunks n - 1) * grain n < n <= chunks n * grain n /\
  n + grain n - 1 < 2^63.
Proof.
  intro N. destruct (grain_bounds _ N) as [G [B _]].
  unfold chunks. set (g := grain n) in *.
  pose proof (Z.div_mod (n+g-1) g ltac:(lia)) as D.
  pose proof (Z.mod_pos_bound (n+g-1) g ltac:(lia)) as M.
  set (k := (n+g-1)/g) in *. assert (R : (k-1)*g < n <= k*g) by nia.
  assert (K : 0 <= k <= 1024) by nia. split; [exact K|].
  split; [split; intro; nia|]. split; [exact R|lia].
Qed.

Theorem chunk_bounds lo hi j :
  domain lo hi -> 0 <= j < chunks (hi-lo) ->
  lo <= start lo hi j < finish lo hi j /\ finish lo hi j <= hi /\
  start lo hi j + grain (hi-lo) < 2^63 /\
  (j+1 < chunks (hi-lo) -> finish lo hi j = start lo hi (j+1)).
Proof.
  intros [L H] J. assert (N : 0 <= hi-lo <= 2147483647) by lia.
  destruct (grain_bounds _ N) as [G _]. destruct (plan _ N) as [_ [_ [[K _] _]]].
  unfold finish, start. repeat split; nia.
Qed.

Lemma quotient x d j :
  0 < d -> (j*d <= x < (j+1)*d <-> j = x/d).
Proof.
  intro P. split.
  - intro B. apply Z.div_unique with (r := x-j*d); [left|]; nia.
  - intros ->. pose proof (Z.div_mod x d ltac:(lia)).
    pose proof (Z.mod_pos_bound x d P). nia.
Qed.

(* Empty ranges bypass the division. For n > 0 the emitted count
   is one more than the ID of the last element's chunk. *)
Theorem submit_count n :
  0 < n <= 2147483647 ->
  0 <= n-1 /\ n+1023 < 2^63 /\
  (n-1)/grain n + 1 = chunks n /\ 1 <= chunks n <= 1024.
Proof.
  intro N. assert (B : 0 <= n <= 2147483647) by lia.
  destruct (grain_bounds _ B) as [G _]. destruct (plan _ B) as [K [E [R _]]].
  assert (L : chunks n - 1 = (n-1)/grain n) by (apply quotient; [lia|nia]).
  lia.
Qed.

Theorem full_interior lo hi w j b :
  domain lo hi -> width w -> 0 <= j -> j+1 < chunks (hi-lo) ->
  start lo hi j + b*w < finish lo hi j ->
  start lo hi j + (b+1)*w <= finish lo hi j.
Proof.
  intros D W J K. destruct (chunk_bounds _ _ j D ltac:(lia)) as [_ [_ [_ F]]].
  rewrite F by exact K. unfold start.
  pose proof D as [L H]. destruct (grain_bounds (hi-lo) ltac:(lia)) as [_ [_ G]].
  destruct (G w W) as [m Q].
  replace ((j+1)*grain (hi-lo)) with (j*grain (hi-lo)+grain (hi-lo)) by ring.
  destruct W; subst w; lia.
Qed.

Definition inside lo hi j i :=
  0 <= j < chunks (hi-lo) /\ start lo hi j <= i < finish lo hi j.

Theorem partition lo hi i :
  domain lo hi -> lo <= i < hi ->
  forall j, inside lo hi j i <-> j = (i-lo)/grain (hi-lo).
Proof.
  intros [L H] I j. assert (N : 0 <= hi-lo <= 2147483647) by lia.
  destruct (grain_bounds _ N) as [G _]. destruct (plan _ N) as [_ [_ [[_ K] _]]].
  rewrite <- quotient by lia. unfold inside, finish, start. split; intros; split; nia.
Qed.

Definition active lo hi w j b l i :=
  0 <= j < chunks (hi-lo) /\ 0 <= b /\ 0 <= l < w /\
  let base := start lo hi j + b*w in
  base < finish lo hi j /\ i = base+l /\ i < finish lo hi j.

Theorem lane lo hi w j b l i :
  width w ->
  (active lo hi w j b l i <->
   inside lo hi j i /\ b = (i-start lo hi j)/w /\ l = (i-start lo hi j) mod w).
Proof.
  intro W. assert (P : 0 < w) by (destruct W; lia).
  unfold active, inside. rewrite <- quotient by lia.
  split.
  - intros (J & B & R & A & E & M).
    assert (Q : b = (i-start lo hi j)/w) by (apply quotient; [lia|nia]).
    pose proof (Z.div_mod (i-start lo hi j) w ltac:(lia)) as D.
    rewrite <- Q in D. repeat split; nia.
  - intros [[J R] [Q ->]].
    apply quotient in Q; [|lia]. pose proof (Z.div_mod (i-start lo hi j) w ltac:(lia)).
    pose proof (Z.mod_pos_bound (i-start lo hi j) w P).
    pose proof (Z.div_pos (i-start lo hi j) w ltac:(lia) P). subst b. repeat split; nia.
Qed.

(* A tail lane can exceed i32::MAX. Test it in i64 before any access. *)
Theorem batch_bounds lo hi w j b l len :
  domain lo hi -> hi <= len -> width w -> 0 <= j < chunks (hi-lo) ->
  0 <= b -> 0 <= l < w ->
  let base := start lo hi j + b*w in
  base < finish lo hi j ->
  0 <= base+l < 2^63 /\ base+w < 2^63 /\
  (base+l < finish lo hi j -> lo <= base+l < hi /\ base+l < len /\ base+l < 2^31).
Proof.
  intros D Len W J B L base M. destruct (chunk_bounds _ _ _ D J) as [S [F _]].
  unfold base in *. destruct D, W; repeat split; nia.
Qed.

Definition ids lo hi := seq 0 (Z.to_nat (chunks (hi-lo))).
Definition coverage lo hi w done :=
  forall i, lo <= i < hi ->
  exists j b l, count_occ Nat.eq_dec done j = 1%nat /\ active lo hi w (Z.of_nat j) b l i /\
    forall j' b' l', active lo hi w (Z.of_nat j') b' l' i -> j' = j /\ b' = b /\ l' = l.

Theorem cover lo hi w done :
  domain lo hi -> width w -> Permutation done (ids lo hi) -> coverage lo hi w done.
Proof.
  intros D W P i I. set (x := (i-lo)/grain (hi-lo)).
  pose proof (proj2 (partition _ _ _ D I x) eq_refl) as M.
  destruct M as [J B]. set (j := Z.to_nat x).
  assert (E : Z.of_nat j = x) by (unfold j; rewrite Z2Nat.id; lia).
  exists j, ((i-start lo hi x)/w), ((i-start lo hi x) mod w).
  split.
  - rewrite (proj1 (Permutation_count_occ Nat.eq_dec _ _) P).
    apply (proj1 (NoDup_count_occ' _ _) (seq_NoDup _ _)). rewrite in_seq. lia.
  - rewrite E. split.
    + apply lane; [exact W|]. exact (conj (conj J B) (conj eq_refl eq_refl)).
    + intros j' b' l' A. apply (proj1 (lane _ _ _ _ _ _ _ W)) in A as [R [Q U]].
      apply (proj1 (partition _ _ _ D I _)) in R. change (Z.of_nat j' = x) in R.
      assert (j' = j) by lia. rewrite R in Q, U. auto.
Qed.

Theorem empty lo :
  ids lo lo = [] /\ forall w j b l i, ~ active lo lo w j b l i.
Proof.
  unfold ids, active. rewrite Z.sub_diag. change (chunks 0) with 0.
  split; [reflexivity|]. intros w j b l i [[A B] _]. lia.
Qed.

(* The same completion premise holds for a serial callback loop in ID
   order. The parallel implementation obtains it from the barrier. *)
Theorem after_join lo hi h s :
  domain lo hi -> KernelPool.reachable h (Z.to_nat (chunks (hi-lo))) s ->
  KernelPool.barrier s ->
  let done := KernelPool.completed s in
  Permutation done (ids lo hi) /\ NoDup done /\
  (forall j, In j done -> (j < 1024)%nat) /\
  forall w, width w -> coverage lo hi w done.
Proof.
  intros D H J done.
  destruct (KernelPool.joined _ _ _ H J) as (r & d & E & _ & P).
  assert (Order : Permutation done (ids lo hi)) by (unfold done; rewrite E; exact P).
  split; [exact Order|]. split.
  - apply (Permutation_NoDup (Permutation_sym Order)), seq_NoDup.
  - split; [|intros w W; now apply cover].
    intros j I. apply (Permutation_in _ Order) in I. apply in_seq in I.
    destruct D. pose proof (proj1 (plan (hi-lo) ltac:(lia))). lia.
Qed.

(* Scratch reserves capacity bytes per possible chunk. A given dispatch
   addresses its partials at its own storage stride, including padding.
   Taking i = j bounds a single slot, including the last (j = 1023). *)
Theorem partial_storage_capacity stride capacity i j :
  1 <= stride <= capacity -> capacity <= 32 -> 0 <= i <= j -> j < 1024 ->
  0 <= i*stride /\ (i < j -> i*stride+stride <= j*stride) /\
  j*stride+stride <= 1024*capacity <= 32768.
Proof. intros. repeat split; nia. Qed.

Corollary partial_storage stride i j :
  1 <= stride <= 8 -> 0 <= i <= j -> j < 1024 ->
  0 <= i*stride /\ (i < j -> i*stride+stride <= j*stride) /\
  j*stride+stride <= 8192.
Proof.
  intros S I J.
  destruct (partial_storage_capacity stride 8 i j S ltac:(lia) I J)
    as [L [D [B _]]].
  exact (conj L (conj D B)).
Qed.

Section Partials.
Context {A : Type} (partial : nat -> A).

(* Completed IDs are newest first. Each callback writes only its slot. *)
Fixpoint slot done j :=
  match done with
  | [] => None
  | x::rest => if Nat.eqb j x then Some (partial x) else slot rest j
  end.

Lemma written done j : In j done -> slot done j = Some (partial j).
Proof.
  induction done as [|x rest IH]; cbn [In slot]; [tauto|].
  destruct (Nat.eqb j x) eqn:E.
  - apply Nat.eqb_eq in E. congruence.
  - apply Nat.eqb_neq in E. intros [->|I]; [contradiction|now apply IH].
Qed.

Definition combine (op : A -> A -> A) (identity : A) xs :=
  match xs with [] => identity | x::rest => fold_left op rest x end.

(* The fold is over IDs, independent of callback completion order.
   Neither associativity nor a floating-point identity law is needed. *)
Theorem ordered k done op identity :
  Permutation done (seq 0 k) ->
  (forall j, (j < k)%nat -> slot done j = Some (partial j)) /\
  let read := fun j => match slot done j with Some x => x | None => identity end in
  combine op identity (map read (seq 0 k)) =
  match k with
  | O => identity
  | S n => fold_left op (map partial (seq 1 n)) (partial 0%nat)
  end.
Proof.
  intro P. assert (W : forall j, (j < k)%nat -> slot done j = Some (partial j)).
  { intros j B. apply written, (Permutation_in _ (Permutation_sym P)). rewrite in_seq. lia. }
  split; [exact W|]. intro read.
  assert (E : map read (seq 0 k) = map partial (seq 0 k)).
  { apply map_ext_in. intros j J. apply in_seq in J. unfold read. now rewrite W by lia. }
  rewrite E. destruct k; reflexivity.
Qed.
End Partials.
