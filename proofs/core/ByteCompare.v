(* Built-in Eq and Ord on []u8. Lengths are unsigned, whereas the
   external return value is interpreted as a signed integer. *)
From Stdlib Require Import List ZArith Bool Lia.
Require Import Bytes Storage.
Import ListNotations.
Open Scope nat_scope.

Definition bytes := list Z.
Definition unsigned (xs : bytes) := Forall (fun x => (0 <= x < 256)%Z) xs.

Fixpoint lex (xs ys : bytes) : comparison :=
  match xs,ys with
  | [],[] => Eq
  | [],_ => Lt
  | _,[] => Gt
  | x::xs',y::ys' =>
      if Z.eqb x y then lex xs' ys' else Z.compare x y
  end.

(* The contract fixes only the sign of the first unequal unsigned
   bytes' difference. No promise at all about a zero-length call. *)
Fixpoint difference (n : nat) (xs ys : bytes) : Z :=
  match n,xs,ys with
  | S k,x::xs',y::ys' =>
      if Z.eqb x y then difference k xs' ys' else (x-y)%Z
  | _,_,_ => 0%Z
  end.
Definition allowed (xs ys : bytes) n :=
  0 < n /\ n <= length xs /\ n <= length ys.
Definition contract (f : nat -> Z) xs ys :=
  forall n, allowed xs ys n ->
    Z.compare (f n) 0 = Z.compare (difference n xs ys) 0.

Definition common (xs ys : bytes) := Nat.min (length xs) (length ys).
Definition eq_count (xs ys : bytes) :=
  if length xs =? length ys then length xs else 0.
Definition guarded (f : nat -> Z) n :=
  match n with O => 0%Z | S _ => f n end.
Definition tie (xs ys : bytes) c :=
  match c with Eq => Nat.compare (length xs) (length ys) | _ => c end.
Definition native_ord f xs ys :=
  tie xs ys (Z.compare (guarded f (common xs ys)) 0).
Definition native_eq f xs ys :=
  (length xs =? length ys) && Z.eqb (guarded f (eq_count xs ys)) 0.

Theorem guards xs ys n :
  n = common xs ys \/ n = eq_count xs ys ->
  n = 0 \/ allowed xs ys n.
Proof.
  unfold common, eq_count, allowed. destruct (length xs =? length ys) eqn:E.
  - apply Nat.eqb_eq in E. lia.
  - lia.
Qed.

(* A readable grant over a nonempty slice also permits the exact
   prefix. Empty inputs need no grant and trigger no external read. *)
Theorem prefix_access b u p len n :
  valid_block b -> 0 < n <= len -> (Z.of_nat len <= 2^62)%Z ->
  permits b u Shared (address p) (Z.of_nat len) = true ->
  permits b u Shared (address p) (Z.of_nat n) = true /\
  (0 < Z.of_nat n <= 2^62)%Z /\
  (forall i, i < n ->
    address (offset p (Z.of_nat i)) = (address p + Z.of_nat i)%Z /\
    provenance (offset p (Z.of_nat i)) = provenance p).
Proof.
  intros (Lo & Hi & _ & Grants) N Max P.
  unfold permits in *. destruct (rights b u) as [g|] eqn:G; [|discriminate].
  specialize (Grants u g G).
  rewrite !andb_true_iff, !Z.leb_le, Z.ltb_lt in P.
  split.
  - rewrite !andb_true_iff, !Z.leb_le, Z.ltb_lt. intuition lia.
  - split; [lia|]. intros i I. split; [|apply offset_keeps_identity].
    unfold offset. cbn [address]. apply Z.mod_small. lia.
Qed.

Lemma prefix_order xs ys :
  tie xs ys (Z.compare (difference (common xs ys) xs ys) 0) = lex xs ys.
Proof.
  revert ys. induction xs as [|x xs IH]; intros [|y ys]; try reflexivity.
  unfold common in *. cbn [lex length Nat.min difference].
  destruct (Z.eqb x y) eqn:E.
  - exact (IH ys).
  - apply Z.eqb_neq in E. unfold tie.
    destruct (Z.compare (x-y) 0) eqn:D.
    + rewrite Z.compare_eq_iff in D. lia.
    + rewrite Z.compare_lt_iff in D. symmetry. apply Z.compare_lt_iff. lia.
    + rewrite Z.compare_gt_iff in D. symmetry. apply Z.compare_gt_iff. lia.
Qed.

Lemma lex_equal xs ys : lex xs ys = Eq <-> xs = ys.
Proof.
  revert ys. induction xs as [|x xs IH]; intros [|y ys]; cbn; try easy.
  destruct (Z.eqb x y) eqn:E.
  - apply Z.eqb_eq in E. subst. rewrite IH. split; congruence.
  - apply Z.eqb_neq in E. rewrite Z.compare_eq_iff. split; congruence.
Qed.

Theorem ord_correct f xs ys :
  contract f xs ys ->
  native_ord f xs ys = lex xs ys.
Proof.
  intro C. unfold native_ord. rewrite <- prefix_order.
  destruct (guards xs ys (common xs ys) (or_introl eq_refl)) as [E|A].
  - rewrite E. reflexivity.
  - destruct (common xs ys) as [|n] eqn:E; [reflexivity|].
    cbn [guarded]. now rewrite (C _ A).
Qed.

Theorem eq_correct f xs ys :
  contract f xs ys ->
  native_eq f xs ys = true <-> xs = ys.
Proof.
  intro C. unfold native_eq, eq_count.
  destruct (length xs =? length ys) eqn:E.
  - apply Nat.eqb_eq in E. cbn [andb].
    rewrite Z.eqb_eq, <- Z.compare_eq_iff, <- lex_equal, <- (ord_correct _ _ _ C).
    unfold native_ord, common, tie. rewrite <- E, Nat.min_id, Nat.compare_refl.
    destruct (Z.compare _ _); easy.
  - apply Nat.eqb_neq in E. cbn. split; congruence.
Qed.

(* The input slice names initialized bytes in a live block. An empty
   slice may use a non-null sentinel with no allocation or grant. *)
Definition readable h u p (xs : bytes) :=
  exists k b, provenance p = Some k /\ live h k = Some b /\
    permits b u Shared (address p) (Z.of_nat (length xs)) = true /\
    firstn (length xs) (skipn (Z.to_nat (address p - start b)) (storage b))
      = map (@Some Z) xs.
Definition represents h u p xs :=
  unsigned xs /\ (Z.of_nat (length xs) <= 2^62)%Z /\
  (0 < address p < limit)%Z /\ (xs = [] \/ readable h u p xs).

Theorem prefix_readable h u p xs n :
  well_formed h -> represents h u p xs -> 0 < n <= length xs ->
  readable h u p (firstn n xs) /\ unsigned (firstn n xs).
Proof.
  intros [W _] (U & Max & _ & [->|(k & b & K & B & P & E)]) N.
  - cbn in N. lia.
  - split.
    + exists k,b. rewrite length_firstn, Nat.min_l by lia.
      split; [exact K|]. split; [exact B|]. split.
      * exact (proj1 (prefix_access _ _ _ _ _ (proj2 (W k b B)) N Max P)).
      * apply (f_equal (firstn n)) in E.
        rewrite firstn_firstn, Nat.min_l, firstn_map in E by lia. exact E.
    + unfold unsigned in *. rewrite <- (firstn_skipn n xs) in U.
      now apply Forall_app in U as [U _].
Qed.

(* Assumption about the external call on this heap. Its result has
   signed i32 meaning. The magnitude is immaterial. *)
Definition memcmp_contract h u v (f : pointer -> pointer -> nat -> Z) :=
  forall p q n xs ys, 0 < n -> length xs = n -> length ys = n ->
    unsigned xs -> unsigned ys -> readable h u p xs -> readable h v q ys ->
    Z.compare (f p q n) 0 = Z.compare (difference n xs ys) 0.

Lemma bounded_difference n xs ys :
  difference n (firstn n xs) (firstn n ys) = difference n xs ys.
Proof.
  revert xs ys. induction n as [|n IH]; intros [|x xs] [|y ys]; try reflexivity.
  cbn. now rewrite IH.
Qed.

Theorem compare_slices h u v p q xs ys f :
  well_formed h -> represents h u p xs -> represents h v q ys ->
  memcmp_contract h u v f ->
  native_ord (f p q) xs ys = lex xs ys /\
  (native_eq (f p q) xs ys = true <-> xs = ys).
Proof.
  intros W X Y C.
  assert (H : contract (f p q) xs ys).
  { intros n (Pos & L & R).
    destruct (prefix_readable _ _ _ _ n W X (conj Pos L)) as [A U].
    destruct (prefix_readable _ _ _ _ n W Y (conj Pos R)) as [B V].
    rewrite <- bounded_difference.
    apply (C _ _ _ _ _ Pos); try assumption; rewrite length_firstn; lia. }
  split; [apply ord_correct|apply eq_correct]; exact H.
Qed.

(* A byte-swapped little-endian load interpreted as an unsigned word.
   radix k = 256^k, so the first byte is most significant. *)
Fixpoint big (xs : bytes) : Z :=
  match xs with
  | [] => 0%Z
  | x::tail => (x * radix (length tail) + big tail)%Z
  end.

Lemma big_range xs : unsigned xs -> (0 <= big xs < radix (length xs))%Z.
Proof.
  induction 1; [cbn; lia|]. cbn [big length radix]. nia.
Qed.

Lemma big_order xs ys :
  unsigned xs -> unsigned ys -> length xs = length ys ->
  Z.compare (big xs) (big ys) = lex xs ys.
Proof.
  intros X. revert ys. induction X as [|x xs X U IH]; intros [|y ys] Y L;
    try discriminate; [reflexivity|].
  inversion Y as [|? ? B V]; subst. injection L as L.
  pose proof (big_range _ U) as H. pose proof (big_range _ V) as K.
  cbn [big lex]. rewrite <- L in K |- *.
  destruct (Z.eqb x y) eqn:E.
  - apply Z.eqb_eq in E. subst. rewrite Z.add_compare_mono_l. now apply IH.
  - apply Z.eqb_neq in E. destruct (Z.compare x y) eqn:C.
    + rewrite Z.compare_eq_iff in C. contradiction.
    + rewrite Z.compare_lt_iff in C. apply Z.compare_lt_iff. nia.
    + rewrite Z.compare_gt_iff in C. apply Z.compare_gt_iff. nia.
Qed.

Lemma high_byte bs x u :
  (0 <= x < 256)%Z -> unpack (length bs) bs = Some u ->
  unpack (S (length bs)) (bs ++ [Some x]) = Some (u + x * radix (length bs))%Z.
Proof.
  intros X. revert u. induction bs as [|[b|] bs IH]; intros u H; try discriminate.
  - injection H as <-. cbn [length app unpack option_map radix].
    rewrite (proj2 (Z.leb_le 0 x) (proj1 X)), (proj2 (Z.ltb_lt x 256) (proj2 X)).
    cbn [andb option_map]. f_equal. ring.
  - cbn [length app unpack radix] in *.
    destruct ((_ && _)%bool); [|discriminate].
    destruct (unpack (length bs) bs) as [v|] eqn:E; [|discriminate].
    replace u with (b + 256*v)%Z by now injection H.
    rewrite (IH _ eq_refl). cbn [option_map]. f_equal. ring.
Qed.

Lemma swapped_load xs :
  unsigned xs -> unpack (length xs) (rev (map (@Some Z) xs)) = Some (big xs).
Proof.
  induction 1 as [|x xs X U IH]; [reflexivity|].
  cbn [map rev length big].
  pose proof (high_byte (rev (map (@Some Z) xs)) x (big xs)) as H.
  rewrite length_rev, length_map in H.
  rewrite Z.add_comm. exact (H X IH).
Qed.

Lemma decisive n xs ys :
  lex (firstn n xs) (firstn n ys) <> Eq ->
  lex (firstn n xs) (firstn n ys) = lex xs ys.
Proof.
  revert xs ys. induction n as [|n IH]; intros [|x xs] [|y ys];
    cbn [firstn lex]; try contradiction; try reflexivity.
  destruct (Z.eqb x y); [apply IH|reflexivity].
Qed.

(* Align 1: neither the pointer nor the start of the slice must be a
   multiple of four. Reverse the four cells before little-endian decode. *)
Definition load_key h u p :=
  match lookup_ptr h p with
  | Some b =>
      if permits b u Shared (address p) 4 then
        unpack 4 (rev (firstn 4 (skipn (Z.to_nat (address p - start b)) (storage b))))
      else None
  | None => None
  end.

Definition fast_ord h u v p q f xs ys :=
  if 4 <=? common xs ys then
    match load_key h u p, load_key h v q with
    | Some a, Some b =>
      Some (match Z.compare a b with Eq => native_ord f xs ys | c => c end)
    | _,_ => None
    end
  else Some (native_ord f xs ys).

Theorem first_word h u p xs :
  well_formed h -> represents h u p xs -> 4 <= length xs ->
  let word := firstn 4 xs in
  load_key h u p = Some (big word) /\
  (0 <= big word < 2^32)%Z.
Proof.
  intros W X L word. destruct (prefix_readable _ _ _ _ 4 W X ltac:(lia)) as [R U].
  assert (N : length word = 4) by (unfold word; rewrite length_firstn; lia).
  pose proof (swapped_load word U) as S. pose proof (big_range word U) as B.
  rewrite N in S, B. split; [|exact B].
  change (readable h u p word) in R.
  destruct R as (k & b & K & Live & P & Data).
  rewrite N in P, Data. change (permits b u Shared (address p) 4 = true) in P.
  unfold load_key, lookup_ptr.
  rewrite K, Live, P, Data. exact S.
Qed.

Theorem fast_correct h u v p q xs ys f :
  well_formed h -> represents h u p xs -> represents h v q ys ->
  memcmp_contract h u v f ->
  fast_ord h u v p q (f p q) xs ys = Some (lex xs ys).
Proof.
  intros W X Y C. pose proof (proj1 (compare_slices _ _ _ _ _ _ _ _ W X Y C)) as Slow.
  unfold fast_ord. destruct (4 <=? common xs ys) eqn:E; [|now rewrite Slow].
  apply Nat.leb_le in E. unfold common in E.
  destruct (prefix_readable _ _ _ _ 4 W X ltac:(lia)) as [_ U].
  destruct (prefix_readable _ _ _ _ 4 W Y ltac:(lia)) as [_ V].
  rewrite (proj1 (first_word _ _ _ _ W X ltac:(lia))),
          (proj1 (first_word _ _ _ _ W Y ltac:(lia))).
  f_equal. rewrite (big_order _ _ U V) by (rewrite !length_firstn; lia).
  pose proof (decisive 4 xs ys) as D.
  destruct (lex (firstn 4 xs) (firstn 4 ys)); [exact Slow|apply D|apply D]; discriminate.
Qed.
