(* A shared capture beside a mutable chunks loop. The caller supplies one
   live heap at a time, with effective grants covering the actual ranges. *)
From Stdlib Require Import List ZArith Lia.
Require Import Storage Loans.
Require KernelPool ParRange ChunksMut.
Import ListNotations.
Open Scope Z_scope.

(* A shared capture has shared authority. A mere read through an
   exclusive tag would not justify sharing the tag between workers. *)
Definition authorized H r :=
  exists k b u p, live H k = Some b /\ rights b u = Some p /\
                 access p = access r /\ subset r p.

Theorem separate H out src :
  well_formed H -> authorized H out -> authorized H src ->
  access out = Exclusive -> access src = Shared ->
  hi out <= lo src \/ hi src <= lo out.
Proof.
  intros [V D] (k & b & u & p & B & P & M & L)
    (j & c & v & q & C & Q & N & R) W S.
  destruct (V _ _ B) as [_ [_ [_ [F X]]]]. unfold subset in L,R.
  destruct (Nat.eq_dec k j) as [->|J].
  - rewrite B in C. injection C as <-.
    assert (Ne : u <> v) by congruence. specialize (F _ _ _ _ Ne P Q ltac:(congruence)). lia.
  - destruct (V _ _ C) as [_ [_ [_ [_ Y]]]].
    specialize (X _ _ P). specialize (Y _ _ Q). specialize (D _ _ _ _ J B C).
    unfold disjoint in D. lia.
Qed.

Lemma one_job s i j id :
  NoDup (KernelPool.issued s) -> In (i,id) (KernelPool.running s) ->
  In (j,id) (KernelPool.running s) -> i = j.
Proof.
  intros D A B. unfold KernelPool.issued in D. apply NoDup_app_remove_r in D.
  destruct (in_split _ _ A) as (xs & ys & E). rewrite E, map_app in D.
  apply NoDup_remove_2 in D. rewrite E, in_app_iff in B.
  destruct B as [L|[M|R]]; [|congruence|]; exfalso; apply D;
    rewrite <- map_app; apply in_map_iff; exists (j,id); rewrite in_app_iff; auto.
Qed.

Section Loop.
Context (H : heap) (n w : nat) (g base stride : Z).
Definition cell x := Grant (base + Z.of_nat x * stride)
                           (base + Z.of_nat (S x) * stride) Exclusive.
Definition output := Grant base (base + Z.of_nat n * stride) Exclusive.

(* An element footprint conservatively includes all its bytes. *)
Inductive touch id : grant -> Prop :=
| Read r : authorized H r -> access r = Shared -> touch id r
| Update j x : ChunksMut.work n w g id j x -> touch id (cell x).

Definition active s i r :=
  exists id, In (i,id) (KernelPool.running s) /\ touch id r.

Theorem same_read s i j a b r :
  In (i,a) (KernelPool.running s) -> In (j,b) (KernelPool.running s) ->
  authorized H r -> access r = Shared ->
  active s i r /\ active s j r /\ compatible r r.
Proof.
  intros A B R M. split; [exists a; split; auto using Read|].
  split; [exists b; split; auto using Read|]. unfold compatible. auto.
Qed.

Lemma read_write r id j x :
  well_formed H -> authorized H output -> 0 < stride -> (0 < w)%nat ->
  authorized H r -> access r = Shared -> ChunksMut.work n w g id j x ->
  hi r <= lo (cell x) \/ hi (cell x) <= lo r.
Proof.
  intros V O T W R M [_ I]. apply ChunksMut.exact_item in I; [|exact W].
  pose proof (separate _ _ _ V O R eq_refl M) as A.
  unfold output in A. cbn [hi lo cell] in A |- *. nia.
Qed.

Theorem concurrent h s i j r t :
  well_formed H -> authorized H output -> 0 < stride ->
  Z.of_nat n <= ParRange.limit -> (0 < w)%nat -> g <= ParRange.limit ->
  KernelPool.reachable h (ChunksMut.jobs n w g) s ->
  i <> j -> active s i r -> active s j t -> compatible r t.
Proof.
  intros V O T N W G A D (a & I & R) (b & J & U).
  destruct (ChunksMut.workers _ _ _ _ _ N W G A) as [P [F _]].
  destruct R as [r B M | k x X], U as [t C L | l y Y]; unfold compatible.
  - auto.
  - pose proof (read_write _ _ _ _ V O T W B M Y). tauto.
  - pose proof (read_write _ _ _ _ V O T W C L X). tauto.
  - assert (x <> y).
    { intros E. subst y. destruct (F _ _ _ _ _ X Y) as [E _]. subst b.
      exact (D (one_job _ _ _ _ P I J)). }
    cbn [hi lo cell]. destruct (Nat.lt_ge_cases x y); [left|right]; nia.
Qed.

Theorem released h s :
  KernelPool.reachable h (ChunksMut.jobs n w g) s -> KernelPool.barrier s ->
  (forall i r, ~active s i r) /\ (forall t, ~KernelPool.step (ChunksMut.jobs n w g) s t).
Proof.
  intros A B. split; [|exact (KernelPool.quiescent _ _ _ A B)].
  destruct (KernelPool.joined _ _ _ A B) as (xs & ys & -> & _).
  intros i r [id [[] _]].
Qed.
End Loop.

(* Optional caller action for a dedicated shared leaf. Quiescence alone
   does not end a preexisting borrow or remove any live descendants. *)
Theorem end_leaf a z B u p :
  sound_book a z B -> effective B u = Some p -> access p = Shared ->
  busy B u = false ->
  exists C, revoke B u = Some C /\ sound_book a z C /\ expired C u.
Proof.
  intros S E R F. apply (effective_spec _ _ _ _ _ S) in E.
  destruct E as (l & L & <- & <- & _).
  assert (N : tag l <> 0%nat).
  { intro T. rewrite (unique_tag _ _ _ S l (owner a z) L (has_owner _ _ _ S) T) in R.
    discriminate. }
  assert (D : revoke B (tag l) = Some (remove_loan B (tag l))).
  { unfold revoke. now rewrite (get_exact _ _ _ _ S L), (proj2 (Nat.eqb_neq _ _) N), F. }
  eexists. exact (conj D (conj (revoke_sound _ _ _ _ _ S D) (revoked_expires _ _ _ _ _ S D))).
Qed.
