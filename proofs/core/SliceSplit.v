(* Abstract []mut T, with one logical slot per element irrespective of
   its byte width. The parent is exclusive and its storage remains live. *)
From Stdlib Require Import List ZArith Lia Bool Sorting.Permutation.
Require Import Bytes Storage Loans.
Import ListNotations.
Open Scope Z_scope.

Definition valid_view (p : pointer) n w align :=
  0 <= n <= 2^62 /\ 0 <= w /\ 0 < align /\ (align | w) /\
  (align | address p) /\ 0 < address p < limit /\ address p + n*w <= limit.

(* The one-past address may wrap to zero. Reuse p for the empty tail. *)
Definition tail_ptr p n w m :=
  if m =? n then p else offset p (m*w).
Definition extent p n w := Grant (address p) (address p + n*w) Exclusive.

Theorem split_storage p n w align m :
  valid_view p n w align -> 0 <= m <= n ->
  let r := tail_ptr p n w m in
  provenance r = provenance p /\
  (m = n -> r = p) /\
  (m < n -> address r = address p + m*w) /\
  valid_view p m w align /\ valid_view r (n-m) w align /\
  compatible (extent p m w) (extent r (n-m) w) /\
  (0 < m*w -> subset (extent p m w) (extent p n w)) /\
  (0 < (n-m)*w -> subset (extent r (n-m) w) (extent p n w)).
Proof.
  intros (N & W & A & D & P & B & E) M. cbv zeta.
  unfold tail_ptr. destruct (m =? n) eqn:F.
  - apply Z.eqb_eq in F. subst m.
    unfold valid_view, extent, subset. cbn [lo hi access].
    repeat split; try assumption; try reflexivity; try nia.
    right. left. cbn. nia.
  - apply Z.eqb_neq in F.
    assert (H : address (offset p (m*w)) = address p + m*w).
    { unfold offset. cbn [address]. apply Z.mod_small. nia. }
    split; [apply offset_keeps_identity|].
    unfold valid_view, extent, subset. rewrite H. cbn [lo hi access].
    assert (K : (align | address p + m*w)).
    { apply Z.divide_add_r; [exact P|now apply Z.divide_mul_r]. }
    repeat split; try assumption; try reflexivity; try nia.
    left. cbn. lia.
Qed.

(* The loan book represents nonempty byte regions. An interior cut of
   a positive-width slice admits two siblings under the same root.
   Ending just one still leaves the parent suspended. *)
Theorem sibling_loans a b c :
  a < b < c ->
  let l := Grant a b Exclusive in
  let r := Grant b c Exclusive in
  exists one both last done,
    delegate (initial a c) 0%nat l = Some one /\
    delegate one 0%nat r = Some both /\ sound_book a c both /\
    effective both 1%nat = Some l /\ effective both 2%nat = Some r /\
    effective both 0%nat = None /\
    revoke both 1%nat = Some last /\ effective last 0%nat = None /\
    revoke last 2%nat = Some done /\
    effective done 0%nat = Some (Grant a c Exclusive).
Proof.
  intros H l r.
  set (one := issue (initial a c) (owner a c) l).
  set (both := issue one (owner a c) r).
  assert (L : delegate (initial a c) 0%nat l = Some one).
  { unfold delegate, fits, subsetb, l. cbn.
    rewrite Z.leb_refl, (proj2 (Z.ltb_lt a b) ltac:(lia)),
      (proj2 (Z.leb_le b c) ltac:(lia)). reflexivity. }
  assert (R : delegate one 0%nat r = Some both).
  { unfold delegate, fits, subsetb, compatibleb, one, l, r. cbn.
    rewrite (proj2 (Z.leb_le a b) ltac:(lia)), (proj2 (Z.ltb_lt b c) ltac:(lia)),
      !Z.leb_refl. reflexivity. }
  exists one, both, (remove_loan both 1%nat),
    (remove_loan (remove_loan both 1%nat) 2%nat).
  split; [exact L|]. split; [exact R|]. split; [|repeat split].
  exact (delegate_sound _ _ _ _ _ _
    (delegate_sound _ _ _ _ _ _ (initial_sound a c ltac:(lia)) L) R).
Qed.

(* Logical offsets also cover empty halves and zero-sized elements. *)
Theorem split_indices n m :
  0 <= m <= n ->
  (forall k, 0 <= k < n <-> 0 <= k < m \/ 0 <= k-m < n-m) /\
  (forall i j, 0 <= i < m -> 0 <= j < n-m -> i < m+j < n).
Proof. intros M. split; intros; lia. Qed.

Section Swap.
Context {A : Type}.
Open Scope nat_scope.

(* The lower slot belongs to the left half. The higher slot is the
   head of the right half. Keep the middle and both ends unchanged. *)
Definition exchange (xs : list A) i j :=
  let left := firstn j xs in
  match skipn i left, skipn j xs with
  | x::mid, y::post => Some (firstn i left ++ y::mid ++ x::post)
  | _,_ => None
  end.

Lemma exchange_exact xs i j :
  i < j < length xs ->
  exists pre x mid y post,
    length pre = i /\ length (pre ++ x::mid) = j /\
    xs = pre ++ x::mid ++ y::post /\
    exchange xs i j = Some (pre ++ y::mid ++ x::post) /\
    Permutation xs (pre ++ y::mid ++ x::post).
Proof.
  intro I.
  pose proof (firstn_skipn j xs) as J.
  pose proof (firstn_skipn i (firstn j xs)) as K.
  assert (Len : length (firstn j xs) = j) by (rewrite length_firstn; lia).
  unfold exchange.
  destruct (skipn j xs) as [|y post] eqn:R.
  { apply (f_equal (@length A)) in R. rewrite length_skipn in R. cbn in R. lia. }
  destruct (skipn i (firstn j xs)) as [|x mid] eqn:L.
  { apply (f_equal (@length A)) in L. rewrite length_skipn in L. cbn in L. lia. }
  set (pre := firstn i (firstn j xs)) in *.
  assert (E : xs = pre ++ x::mid ++ y::post).
  { rewrite <- K in J. rewrite <- app_assoc in J. exact (eq_sym J). }
  exists pre,x,mid,y,post. split; [unfold pre; rewrite length_firstn; lia|].
  split; [now rewrite K|]. split; [exact E|]. split; [reflexivity|].
  rewrite E. apply Permutation_app_head.
  transitivity (x::y::mid ++ post); [apply perm_skip, Permutation_sym, Permutation_middle|].
  transitivity (y::x::mid ++ post); [apply perm_swap|apply perm_skip, Permutation_middle].
Qed.

Definition inside (xs : list A) k := (0 <=? k)%Z && (k <? Z.of_nat (length xs))%Z.
Definition swap (xs : list A) (i j : Z) :=
  if inside xs i && inside xs j then
    if (i =? j)%Z then Some xs else exchange xs (Z.to_nat (Z.min i j)) (Z.to_nat (Z.max i j))
  else None.

Theorem swap_checked xs i j :
  if inside xs i && inside xs j
  then exists ys, swap xs i j = Some ys /\ Permutation xs ys
  else swap xs i j = None.
Proof.
  unfold swap. destruct (inside xs i && inside xs j) eqn:B; [|reflexivity].
  unfold inside in B.
  rewrite !andb_true_iff, !Z.leb_le, !Z.ltb_lt in B.
  destruct (i =? j)%Z eqn:E; [exists xs; auto|].
  apply Z.eqb_neq in E.
  destruct (exchange_exact xs (Z.to_nat (Z.min i j)) (Z.to_nat (Z.max i j)) ltac:(lia))
    as (pre & x & mid & y & post & _ & _ & _ & S & P).
  eauto.
Qed.

Corollary swap_preserves_owners {K : Type} (owner_id : A -> K) xs i j ys :
  swap xs i j = Some ys -> NoDup (map owner_id xs) -> NoDup (map owner_id ys).
Proof.
  intro H. pose proof (swap_checked xs i j) as E.
  destruct (inside xs i && inside xs j); [|congruence].
  destruct E as [zs [Z P]]. rewrite H in Z. injection Z as <-.
  exact (Permutation_NoDup (Permutation_map owner_id P)).
Qed.
End Swap.
