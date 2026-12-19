(* The list interpreter does not see the loan machinery. Its representation
   predicate is now derived from reachable operations on the world. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt Bytes Storage Slices Loans Mutation Machine.
Import ListNotations.
Open Scope Z_scope.

Lemma lookup_slot w p k c :
  provenance p = Some k -> slots w k = Some c ->
  lookup_ptr (snapshot w) p = Some (expose c).
Proof.
  intros E K. unfold lookup_ptr. rewrite E. cbn [live snapshot]. now rewrite K.
Qed.

Definition view_start s prefix := address (data s) + 8 * lengthZ prefix.
Definition subview k s prefix xs :=
  Slice (Ptr (Some k) (view_start s prefix)) (lengthZ xs).
Definition subgrant s prefix xs :=
  Grant (view_start s prefix) (view_start s prefix + 8 * lengthZ xs) Shared.

(* Every nonempty contiguous part of a represented live view can actually
   be lent shared. The child can read exactly the selected byte range. *)
Theorem borrow_subslice w k c u s prefix xs suffix :
  safe w -> slots w k = Some c -> provenance (data s) = Some k ->
  represents (snapshot w) u s (prefix ++ xs ++ suffix) -> xs <> [] ->
  exists t, perform w k u (Lend (subgrant s prefix xs)) = Some t /\
    represents (snapshot t) (next_loan (ledger c)) (subview k s prefix xs) xs.
Proof.
  intros S K P [Hw N M V A Align Back] NE.
  assert (Pos : (0 < length xs)%nat) by (destruct xs; cbn; congruence || lia).
  unfold lengthZ in N. rewrite !length_app in N.
  destruct Back as [E|(b & pre & post & h & R & B & Start & H & L & U)].
  { apply (f_equal (@length Z)) in E. rewrite !length_app in E. cbn in E. lia. }
  rewrite (lookup_slot _ _ _ _ P K) in R. injection R as <-.
  destruct (proj1 S _ _ K) as [_ [_ [Bound Sound]]].
  pose proof (expose_valid c (proj2 (proj1 S _ _ K))) as [_ [_ [_ Limits]]].
  pose proof (Limits u h H) as [_ [_ End]].
  change (hi h <= top c) in End.
  assert (Sub : subset (subgrant s prefix xs) h).
  { unfold subset, subgrant, view_start, lengthZ. cbn [lo hi access]. repeat split; try lia. discriminate. }
  destruct (can_delegate _ _ _ _ _ _ Sound H Sub) as [C D].
  set (t := replace_slot w k (Some (rebook c C))).
  assert (E : perform w k u (Lend (subgrant s prefix xs)) = Some t).
  { unfold perform. rewrite K. cbn [edit]. now rewrite D. }
  exists t. split; [exact E|]. constructor.
  - exact (snapshot_safe _ (perform_safe _ _ _ _ _ S E)).
  - reflexivity.
  - unfold subview, lengthZ. cbn [count]. lia.
  - rewrite !Forall_app in V. tauto.
  - unfold subview, view_start, lengthZ. cbn [address data]. unfold limit in *. lia.
  - change ((address (data s) + 8 * lengthZ prefix) mod 8 = 0).
    rewrite Z.mul_comm, Z.mod_add by lia. exact Align.
  - right. exists (expose (rebook c C)), (pre ++ image prefix), (image suffix ++ post),
      (subgrant s prefix xs).
    split; [apply (lookup_slot _ _ k); [reflexivity | apply slot_here]|].
    split.
    + change (storage (expose (rebook c C))) with (storage (expose c)). rewrite B. unfold image.
      now rewrite !flat_map_app, !app_assoc.
    + split.
      * change (address (data s) + 8 * lengthZ prefix =
                start (expose c) + Z.of_nat (length (pre ++ image prefix))).
        rewrite length_app, image_size. unfold lengthZ. lia.
      * split; [exact (issued_grant _ _ _ _ _ _ Sound D)|].
        cbn [subgrant lo hi address subview data count]. lia.
Qed.

(* A store cannot change a represented view held under another loan.
   The same loan may also keep a view of a disjoint interval. *)
Definition apart k (u : principal) a r s :=
  provenance (data s) <> Some k \/ u <> r \/
  a + 8 <= address (data s) \/ address (data s) + 8 * count s <= a.

Theorem store_preserves_view w k u a v t r s xs :
  safe w -> perform w k u (Store a v) = Some t ->
  represents (snapshot w) r s xs -> apart k u a r s ->
  represents (snapshot t) r s xs.
Proof.
  intros S E [Hw N M V A Align Back] Sep.
  constructor; [exact (snapshot_safe _ (perform_safe _ _ _ _ _ S E)) | assumption .. | ].
  destruct (list_eq_dec Z.eq_dec xs []) as [Q|NE]; [now left|right].
  destruct Back as [Q|(b & pre & post & g & R & B & Start & G & L & U)]; [contradiction|].
  destruct (store_inv _ _ _ _ _ _ E) as (c & K & W & ->).
  destruct (provenance (data s)) as [j|] eqn:P.
  2: { unfold lookup_ptr in R. rewrite P in R. discriminate. }
  destruct (Nat.eq_dec j k) as [->|Diff].
  2: { exists b, pre, post, g. split; [|tauto].
       unfold lookup_ptr in *. rewrite P in *. cbn [snapshot live] in *.
       now rewrite slot_elsewhere by assumption. }
  rewrite (lookup_slot _ _ _ _ P K) in R. injection R as <-.
  destruct (write_facts _ _ _ _ W) as (_ & Write & _ & Low & _).
  assert (Pos : 0 < 8 * count s).
  { unfold lengthZ in N. destruct xs; cbn [length] in N; [contradiction | lia]. }
  assert (Read : permits (expose c) r Shared (address (data s)) (8 * count s) = true).
  { unfold permits. rewrite G, !andb_true_iff, !Z.leb_le, Z.ltb_lt. auto. }
  assert (Gap : a + 8 <= address (data s) \/ address (data s) + 8 * count s <= a).
  { unfold apart in Sep. rewrite P in Sep. destruct Sep as [F|[D|Q]]; [contradiction | |exact Q].
    destruct (expose_valid c (proj2 (proj1 S _ _ K))) as [_ [_ [Co _]]].
    exact (no_conflicting_reader _ _ _ _ _ _ _ Co D Write Read). }
  assert (Offsets : (position c a + 8 <= length pre \/
                     length pre + length (image xs) <= position c a)%nat).
  { rewrite image_size. unfold position, lengthZ in *. cbn [start expose] in Start. lia. }
  destruct (overwrite_frame pre (image xs) post _ v Offsets) as (p & q & Hp & F).
  exists (expose (write c a v)), p, q, g.
  split; [apply (lookup_slot _ _ k); [exact P|apply slot_here]|].
  split.
  - cbn [expose write storage cells] in B |- *. now rewrite B.
  - rewrite Hp. split; [exact Start|]. split; [exact G|auto].
Qed.

Corollary read_at_after_store mode w k u a v t r s xs i :
  safe w -> perform w k u (Store a v) = Some t ->
  represents (snapshot w) r s xs -> apart k u a r s ->
  mem_run mode (snapshot t) r s i read_at = mem_run mode (snapshot w) r s i read_at.
Proof.
  intros S E R D. rewrite (read_at_refines mode _ _ _ _ _ R).
  apply read_at_refines. exact (store_preserves_view _ _ _ _ _ _ _ _ _ S E R D).
Qed.

Lemma overwrite_word pre post old v :
  overwrite (pre ++ encode64 old ++ post) (length pre) v =
  pre ++ encode64 v ++ post.
Proof.
  unfold overwrite. rewrite firstn_app, firstn_all, Nat.sub_diag, skip_prefix.
  cbn [firstn]. rewrite app_nil_r. reflexivity.
Qed.

(* A successful write through the same view changes precisely one logical
   element. The old contents may still be observed outside that position. *)
Theorem store_updates_view w k u s prefix old suffix v t :
  safe w -> provenance (data s) = Some k ->
  represents (snapshot w) u s (prefix ++ old :: suffix) ->
  perform w k u (Store (view_start s prefix) v) = Some t ->
  represents (snapshot t) u s (prefix ++ v :: suffix).
Proof.
  intros S P [Hw N M V A Align Back] E.
  pose proof (snapshot_safe _ (perform_safe _ _ _ _ _ S E)) as Safe.
  destruct (store_inv _ _ _ _ _ _ E) as (c & K & W & ->).
  destruct (write_facts _ _ _ _ W) as (_ & _ & Word & _).
  constructor; [exact Safe | |exact M| |exact A|exact Align|].
  - unfold lengthZ in *. rewrite !length_app in *. exact N.
  - rewrite Forall_app in V |- *. destruct V as [L R]. inversion R; subst. auto.
  - right. destruct Back as [Q|(b & pre & post & g & R & B & Start & G & L & U)].
    { apply (f_equal (@length Z)) in Q. rewrite length_app in Q. cbn [length] in Q. lia. }
    rewrite (lookup_slot _ _ _ _ P K) in R. injection R as <-.
    exists (expose (write c (view_start s prefix) v)), pre, post, g.
    split; [apply (lookup_slot _ _ k); [exact P|apply slot_here]|].
    split; [|split; [exact Start|split; [exact G|auto]]].
    assert (Offset : position c (view_start s prefix) = length (pre ++ image prefix)).
    { unfold position, view_start, lengthZ. rewrite length_app, image_size.
      cbn [expose start] in Start. lia. }
    cbn [expose write storage cells] in B |- *. rewrite Offset, B.
    unfold image. rewrite !flat_map_app. cbn [flat_map].
    rewrite <- !app_assoc.
    rewrite (app_assoc pre (flat_map encode64 prefix) _), overwrite_word.
    now rewrite <- !app_assoc.
Qed.
