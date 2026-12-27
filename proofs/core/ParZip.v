(* Split is modeled by its remaining sequence. Each uncons is one
   underlying next call. A cut takes firstn and skipn of that sequence. *)
From Stdlib Require Import List Arith ZArith Lia Permutation.
Require Import Storage Loans.
Require KernelPool ParRange ParReduce ChunksMut SharedChunks.
Import ListNotations.
Open Scope nat_scope.

Inductive side := L | R.

Section Iterator.
Context {A B : Type}.
Definition remaining (xs : list A) (ys : list B) := Nat.min (length xs) (length ys).

Definition pull (xs : list A) (ys : list B) :=
  if remaining xs ys =? 0 then ([], None, xs, ys) else
  match xs with
  | [] => ([L], None, xs, ys)
  | x::xt =>
      match ys with
      | [] => ([L;R], None, xt, ys)
      | y::yt => ([L;R], Some (x,y), xt, yt)
      end
  end.

Theorem ordinal (xs : list A) (ys : list B) i x y :
  nth_error (combine xs ys) i = Some (x,y) <->
  nth_error xs i = Some x /\ nth_error ys i = Some y.
Proof.
  revert xs ys. induction i; intros [|u xs] [|v ys]; cbn;
    try (split; [discriminate|intros [? ?]; discriminate]); [|apply IHi].
  split; [intro E; injection E as -> ->; auto|intros [C D]; congruence].
Qed.

(* Counts and lengths suffice before pulling either side. Exhaustion
   preserves the longer remainder even after repeated unsuccessful polls. *)
Theorem next (xs : list A) (ys : list B) k :
  pull (skipn k xs) (skipn k ys) =
    match nth_error (combine xs ys) k with
    | Some p => ([L;R], Some p, skipn (S k) xs, skipn (S k) ys)
    | None => ([], None, skipn k xs, skipn k ys)
    end.
Proof.
  revert xs ys. induction k; intros [|x xs] [|y ys]; try reflexivity.
  - unfold pull, remaining. now rewrite Nat.min_0_r.
  - apply IHk.
Qed.

Theorem split_at (xs : list A) (ys : list B) m :
  m <= remaining xs ys ->
  let left := combine (firstn m xs) (firstn m ys) in
  let right := combine (skipn m xs) (skipn m ys) in
  length left = m /\ length right = remaining xs ys - m /\
  left = firstn m (combine xs ys) /\ right = skipn m (combine xs ys) /\
  left ++ right = combine xs ys.
Proof.
  intro M. cbv zeta.
  assert (E : combine (skipn m xs) (skipn m ys) = skipn m (combine xs ys)).
  { clear M. revert xs ys. induction m; intros [|x xs] [|y ys]; try reflexivity.
    - now rewrite combine_nil.
    - apply IHm. }
  rewrite <- combine_firstn, E, firstn_skipn, length_firstn, length_skipn, length_combine.
  unfold remaining in *. repeat split; lia.
Qed.
End Iterator.

(* The worker route counts pairs, independently of each source's width,
   element stride, access mode and final short chunk. *)
Record view := View { size : nat; width : nat; base : Z; stride : Z; kind : mode }.
Definition items v := ParReduce.chunks (size v) (width v).
Definition pairs a b := Nat.min (items a) (items b).
Definition addr v x := (base v + Z.of_nat x * stride v)%Z.
Definition extent v := Grant (base v) (addr v (size v)) (kind v).
Definition at_cut v j := addr v (ParReduce.cut (size v) (width v) j).
Definition piece v j := Grant (at_cut v j) (at_cut v (S j)) (kind v).

(* The common count cuts a prefix of each source. On the longer side,
   its end may be strictly before the end of the remaining slice. *)
Theorem prefix v c j x :
  0 < width v -> c <= items v ->
  (j < c /\ ChunksMut.contains (size v) (width v) j x <->
   x < ParReduce.cut (size v) (width v) c /\ j = x / width v).
Proof.
  intros W C.
  pose proof (ChunksMut.offset (size v) (width v) 0 c j x W ltac:(lia) C) as E.
  assert (Z : ParReduce.cut (size v) (width v) 0 = 0).
  { pose proof (ChunksMut.boundary (size v) (width v) 0 W ltac:(lia)). nia. }
  cbv zeta in E. rewrite Z, !Nat.sub_0_r, !Nat.add_0_l in E.
  rewrite <- E. apply ChunksMut.exact_item. exact W.
Qed.

Definition valid H v :=
  0 < width v /\ (0 < stride v)%Z /\ SharedChunks.authorized H (extent v).

(* Two exclusive inputs must actually be distinct permissions. Two
   individual authorizations alone could simply repeat the same tag. *)
Definition independent a b :=
  kind a = Exclusive -> kind b = Exclusive ->
  (hi (extent a) <= lo (extent b) \/ hi (extent b) <= lo (extent a))%Z.

Example adjacent :
  let a := View 5 2 100 1 Exclusive in
  let b := View 6 3 105 1 Exclusive in
  let c := View 6 3 104 1 Exclusive in
  pairs a b = 2 /\ independent a b /\ independent b a /\
  ~ independent a a /\ ~ independent a c.
Proof.
  cbv zeta. split; [reflexivity|]. unfold independent, extent, addr.
  cbn [lo hi kind base size stride]. intuition lia.
Qed.

Lemma flip x y : compatible x y -> compatible y x.
Proof. unfold compatible. tauto. Qed.

Lemma distinct_views H a b :
  well_formed H -> valid H a -> valid H b -> independent a b ->
  compatible (extent a) (extent b).
Proof.
  intros F [_ [_ A]] [_ [_ B]] I. destruct (kind a) eqn:X, (kind b) eqn:Y.
  - right. right. now split.
  - apply flip. destruct (SharedChunks.separate _ _ _ F B A Y X); unfold compatible; auto.
  - destruct (SharedChunks.separate _ _ _ F A B X Y); unfold compatible; auto.
  - specialize (I X Y). unfold compatible. tauto.
Qed.

Lemma inside H v j :
  valid H v -> j < items v -> subset (piece v j) (extent v).
Proof.
  intros [W [T _]] J. pose proof (ChunksMut.item _ _ _ W J) as P.
  unfold subset, piece, extent, at_cut, addr. cbn [lo hi access].
  cbv zeta in P. repeat split; try trivial; nia.
Qed.

Lemma different_items H v i j :
  valid H v -> i < items v -> j < items v -> i <> j ->
  compatible (piece v i) (piece v j).
Proof.
  intros [W [T _]] I J D.
  assert (M : forall x y, x < y -> y < items v -> (at_cut v (S x) <= at_cut v y)%Z).
  { intros x y L B. unfold items in B.
    destruct (ChunksMut.interval (size v) (width v) (S x) y W L ltac:(lia)) as [P _].
    unfold at_cut, addr. nia. }
  unfold compatible. cbn [piece hi lo]. destruct (lt_dec i j).
  - left. now apply M.
  - right. left. apply M; lia.
Qed.

Theorem paired H a b i j :
  well_formed H -> valid H a -> valid H b -> independent a b ->
  i < items a -> j < items b -> compatible (piece a i) (piece b j).
Proof.
  intros F A B I X Y. apply flip. eapply compatible_narrow; [|exact (inside _ _ _ A X)].
  apply flip. eapply compatible_narrow; [|exact (inside _ _ _ B Y)].
  exact (distinct_views _ _ _ F A B I).
Qed.

Lemma capture H v i r :
  well_formed H -> valid H v -> i < items v ->
  SharedChunks.authorized H r -> access r = Shared -> compatible r (piece v i).
Proof.
  intros F V I R M. eapply compatible_narrow; [|exact (inside _ _ _ V I)].
  destruct (kind v) eqn:X.
  - right. right. now split.
  - destruct V as [_ [_ A]]. apply flip.
    destruct (SharedChunks.separate _ _ _ F A R X M); unfold compatible; auto.
Qed.

Section Batch.
Context (H : heap) (a b : view) (g : Z).
Definition count := Z.of_nat (pairs a b).
Lemma count_bound :
  0 < width a -> (Z.of_nat (size a) <= ParRange.limit)%Z ->
  (count <= ParRange.limit)%Z.
Proof.
  intros W N. unfold count, pairs, items. pose proof (ChunksMut.count (size a) _ W). lia.
Qed.

Definition jobs := Z.to_nat (ParRange.count count g).
Definition owns id j := ParRange.owns count g (Z.of_nat id) (Z.of_nat j).

Inductive touch (j : nat) : grant -> Prop :=
| First : touch j (piece a j)
| Second : touch j (piece b j)
| Read r : SharedChunks.authorized H r -> access r = Shared -> touch j r.

Definition active s p r :=
  exists id j, In (p,id) (KernelPool.running s) /\ owns id j /\ touch j r.

Theorem accesses i j r t :
  well_formed H -> valid H a -> valid H b -> independent a b ->
  i < pairs a b -> j < pairs a b -> i <> j ->
  touch i r -> touch j t -> compatible r t.
Proof.
  unfold pairs. intros F A B D I J N X Y.
  destruct X as [| |r R M], Y as [| |t T P].
  - exact (different_items _ _ i j A ltac:(lia) ltac:(lia) N).
  - exact (paired H a b i j F A B D ltac:(lia) ltac:(lia)).
  - apply flip. exact (capture H a i t F A ltac:(lia) T P).
  - apply flip. exact (paired H a b j i F A B D ltac:(lia) ltac:(lia)).
  - exact (different_items _ _ i j B ltac:(lia) ltac:(lia) N).
  - apply flip. exact (capture H b i t F B ltac:(lia) T P).
  - exact (capture H a j r F A ltac:(lia) R M).
  - exact (capture H b j r F B ltac:(lia) R M).
  - right. right. auto.
Qed.

Theorem ordinal_bound id j :
  (count <= ParRange.limit)%Z -> (g <= ParRange.limit)%Z ->
  owns id j -> j < pairs a b.
Proof.
  intros N G O. unfold owns, count in O. unfold count in N.
  destruct (Nat.eq_dec (pairs a b) 0) as [E|E].
  - rewrite E in O. exfalso. exact (proj2 (ParRange.empty g) _ _ O).
  - pose proof (ParRange.item_bound (Z.of_nat (pairs a b)) _ _ _ ltac:(lia) G O). lia.
Qed.

Theorem concurrent h s p q r t :
  well_formed H -> valid H a -> valid H b -> independent a b ->
  (count <= ParRange.limit)%Z -> (g <= ParRange.limit)%Z ->
  KernelPool.reachable h jobs s -> p <> q ->
  active s p r -> active s q t -> compatible r t.
Proof.
  intros F A B D N G K U (x & i & X & I & R) (y & j & Y & J & T).
  pose proof (ordinal_bound _ _ N G I) as L.
  refine (accesses _ _ _ _ F A B D L (ordinal_bound _ _ N G J) _ R T).
  intro E. subst j. assert (P : (0 < count <= ParRange.limit)%Z) by (unfold count in *; lia).
  assert (M : x = y) by (apply Nat2Z.inj; exact (ParRange.disjoint _ _ _ _ _ P G I J)).
  subst y. apply U. apply (SharedChunks.one_job s p q x); [|exact X|exact Y].
  exact (Permutation_NoDup (Permutation_sym (KernelPool.claims _ _ _ K)) (seq_NoDup _ _)).
Qed.

Theorem joined h s :
  (count <= ParRange.limit)%Z -> (g <= ParRange.limit)%Z ->
  KernelPool.reachable h jobs s -> KernelPool.barrier s ->
  ParRange.coverage count g (KernelPool.completed s) /\
  (forall p r, ~ active s p r) /\ (forall t, ~ KernelPool.step jobs s t).
Proof.
  intros N G K B. split.
  - destruct (Z_lt_ge_dec 0 count) as [P|P].
    + exact (proj1 (ParRange.after_join _ _ _ _ (conj P N) G K B)).
    + intros i I. lia.
  - split; [|exact (KernelPool.quiescent _ _ _ K B)].
    destruct (KernelPool.joined _ _ _ K B) as (xs & ys & -> & _).
    intros p r [id [j [[] _]]].
Qed.

(* The schedule sees exactly the pairs visible to the generic iterator.
   No job owns an unmatched ordinal, even on the longer input. *)
Theorem scheduled {A B : Type} (xs : list A) (ys : list B) j done :
  length xs = items a -> length ys = items b ->
  (count <= ParRange.limit)%Z -> (g <= ParRange.limit)%Z ->
  ParRange.coverage count g done ->
  match nth_error (combine xs ys) j with
  | None => forall id, ~ owns id j
  | Some (x,y) =>
      nth_error xs j = Some x /\ nth_error ys j = Some y /\
      exists id, count_occ Nat.eq_dec done id = 1 /\ owns id j /\
        forall other, owns other j -> other = id
  end.
Proof.
  intros X Y N G C.
  assert (S : length (combine xs ys) = pairs a b) by (now rewrite length_combine, X,Y).
  destruct (nth_error (combine xs ys) j) as [[x y]|] eqn:E.
  - assert (L : j < pairs a b) by (rewrite <- S, <- nth_error_Some; congruence).
    apply ordinal in E as [P Q]. split; [exact P|]. split; [exact Q|].
    apply (C (Z.of_nat j)). unfold count. lia.
  - apply nth_error_None in E. intros id O. pose proof (ordinal_bound _ _ N G O). lia.
Qed.
End Batch.
