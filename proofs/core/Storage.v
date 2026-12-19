(* Storage lifetimes, numeric addresses and access authority are separate.
   All intervals use an exclusive upper endpoint. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import Bytes.
Open Scope Z_scope.

Definition alloc_id := nat.
Definition principal := nat.

Record pointer := Ptr {
  provenance : option alloc_id;
  address : Z
}.
Definition from_integer (a : Z) := Ptr None (a mod limit).
Definition offset (p : pointer) (delta : Z) :=
  Ptr (provenance p) ((address p + delta) mod limit).

Theorem offset_keeps_identity p delta :
  provenance (offset p delta) = provenance p.
Proof. reflexivity. Qed.

Inductive mode := Shared | Exclusive.
Record grant := Grant { lo : Z; hi : Z; access : mode }.
Record block := Block {
  start : Z;
  storage : list cell;
  rights : principal -> option grant
}.
Definition finish b := start b + Z.of_nat (length (storage b)).
Definition disjoint (b c : block) :=
  finish b <= start c \/ finish c <= start b.

(* Read rights may overlap. Write authority excludes every other
   principal's rights on the same bytes. *)
Definition coherent (b : block) :=
  forall u v g h, u <> v ->
    rights b u = Some g -> rights b v = Some h ->
    access g = Exclusive -> hi g <= lo h \/ hi h <= lo g.

Definition valid_block b :=
  0 < start b /\ finish b <= limit /\ coherent b /\
  (forall u g, rights b u = Some g ->
     start b <= lo g /\ lo g <= hi g /\ hi g <= finish b).

Definition permits (b : block) (u : principal) (need : mode) (a n : Z) : bool :=
  match rights b u with
  | None => false
  | Some g =>
      (lo g <=? a) && (a + n <=? hi g) && (0 <? n) &&
      match need, access g with Exclusive, Shared => false | _, _ => true end
  end.

Theorem no_conflicting_reader b u v a n x m :
  coherent b -> u <> v ->
  permits b u Exclusive a n = true -> permits b v Shared x m = true ->
  a + n <= x \/ x + m <= a.
Proof.
  intros HC Huv. unfold permits.
  destruct (rights b u) as [g|] eqn:Hu; [|discriminate].
  destruct (rights b v) as [h|] eqn:Hv; [|intros; discriminate].
  intros W R.
  repeat rewrite andb_true_iff in W, R.
  repeat rewrite Z.leb_le in W, R.
  destruct (access g) eqn:Hg; [intuition discriminate|].
  specialize (HC u v g h Huv Hu Hv Hg). lia.
Qed.

Record heap := Heap {
  next_id : alloc_id;
  live : alloc_id -> option block
}.
Definition well_formed h :=
  (forall k b, live h k = Some b -> (k < next_id h)%nat /\ valid_block b) /\
  (forall k l b c, k <> l -> live h k = Some b -> live h l = Some c ->
     disjoint b c).

Definition empty := Heap 0%nat (fun _ => None).
Definition placeable h b :=
  valid_block b /\ (forall k c, live h k = Some c -> disjoint b c).

(* Abstract metadata updates. A client must justify allocating or freeing.
   The fresh counter is logical and never wraps or goes backwards. *)
Definition allocate h b :=
  Heap (S (next_id h))
    (fun k => if Nat.eq_dec k (next_id h) then Some b else live h k).
Definition retire h (id : alloc_id) :=
  Heap (next_id h)
    (fun k => if Nat.eq_dec k id then None else live h k).

Lemma empty_wf : well_formed empty.
Proof. split; intros; discriminate. Qed.

Lemma allocated h b : live (allocate h b) (next_id h) = Some b.
Proof.
  cbn [allocate live]. destruct (Nat.eq_dec _ _); congruence.
Qed.

Lemma fresh_unused h :
  well_formed h -> live h (next_id h) = None.
Proof.
  intros [Hw _]. destruct (live h (next_id h)) as [b|] eqn:H; [|reflexivity].
  specialize (Hw _ _ H). lia.
Qed.

Theorem allocate_wf h b :
  well_formed h -> placeable h b -> well_formed (allocate h b).
Proof.
  intros [Hid Hd] [Hb Hfit]. split; cbn [allocate live next_id].
  - intros k c. destruct (Nat.eq_dec k (next_id h)) as [->|Hne].
    + intro H. injection H as <-. split; [lia | assumption].
    + intro H. specialize (Hid _ _ H). intuition lia.
  - intros k l c d Hkl.
    destruct (Nat.eq_dec k (next_id h)) as [->|Hk];
    destruct (Nat.eq_dec l (next_id h)) as [->|Hl]; intros Hc Hdx.
    + contradiction.
    + injection Hc as <-. exact (Hfit _ _ Hdx).
    + injection Hdx as <-. specialize (Hfit _ _ Hc).
      unfold disjoint in *. tauto.
    + exact (Hd _ _ _ _ Hkl Hc Hdx).
Qed.

Theorem retire_wf h id : well_formed h -> well_formed (retire h id).
Proof.
  intros [Hid Hd]. split; cbn [retire live next_id].
  - intros k b. destruct (Nat.eq_dec k id); [discriminate | apply Hid].
  - intros k l b c Hkl. destruct (Nat.eq_dec k id), (Nat.eq_dec l id);
      intros; try discriminate. now apply (Hd k l).
Qed.

Definition dead h k := (k < next_id h)%nat /\ live h k = None.

Lemma retired_dead h k b :
  well_formed h -> live h k = Some b -> dead (retire h k) k.
Proof.
  intros [Hw _] H. split.
  - exact (proj1 (Hw _ _ H)).
  - cbn [retire live]. destruct (Nat.eq_dec k k); congruence.
Qed.

Inductive future (h : heap) : heap -> Prop :=
| now : future h h
| more_alloc h' b : future h h' -> placeable h' b -> future h (allocate h' b)
| more_retire h' k : future h h' -> future h (retire h' k).

Lemma future_wf h h' :
  well_formed h -> future h h' -> well_formed h'.
Proof.
  intros Hw F. induction F; auto using allocate_wf, retire_wf.
Qed.

(* An issued identity either retains the exact same block or becomes dead.
   This lemma relies on having no store or grant-update transition yet. *)
Lemma old_slot h h' k :
  future h h' -> (k < next_id h)%nat ->
  (k < next_id h')%nat /\ (live h' k = None \/ live h' k = live h k).
Proof.
  intros F Hlt. induction F as [|m b F IH _|m id F IH].
  - auto.
  - destruct IH as [Hk Hslot]. cbn [allocate live next_id].
    destruct (Nat.eq_dec k (next_id m)); [lia | split; [lia | assumption]].
  - destruct IH as [Hk Hslot]. cbn [retire live next_id].
    split; [exact Hk | ]. destruct (Nat.eq_dec k id); auto.
Qed.

Theorem dead_stays_dead h h' k :
  dead h k -> future h h' -> dead h' k.
Proof.
  intros [Hlt Hnone] F. destruct (old_slot h h' k F Hlt) as [Hk Hslot].
  split; [assumption | ]. rewrite Hnone in Hslot. tauto.
Qed.

(* The heap is immutable during the load. None is a semantic fault, not an
   Ingot error return or a bounds trap. *)
Definition lookup_ptr h p : option block :=
  match provenance p with
  | None => None
  | Some k => live h k
  end.

Definition within64 (b : block) (a : Z) : bool :=
  (start b <=? a) && (a + 8 <=? finish b) &&
  (a mod 8 =? 0) && (0 <? a) && (a + 8 <=? limit).

Definition load64 h u p : option Z :=
  match lookup_ptr h p with
  | None => None
  | Some b =>
      if within64 b (address p) && permits b u Shared (address p) 8
      then decode64 (skipn (Z.to_nat (address p - start b)) (storage b))
      else None
  end.

Theorem load_needs_authority h u p v :
  load64 h u p = Some v ->
  exists k b, provenance p = Some k /\ live h k = Some b /\
    within64 b (address p) = true /\ permits b u Shared (address p) 8 = true.
Proof.
  unfold load64, lookup_ptr.
  destruct (provenance p) as [k|]; [|discriminate].
  destruct (live h k) as [b|] eqn:Hl; [|discriminate].
  destruct (within64 b (address p) && permits b u Shared (address p) 8)
    eqn:H; [|discriminate].
  intro. exists k, b. apply andb_true_iff in H.
  split; [reflexivity | split; [exact Hl | exact H]].
Qed.

Theorem integer_cannot_read h u a d :
  load64 h u (offset (from_integer a) d) = None.
Proof. reflexivity. Qed.

Theorem stale_cannot_read h k b p h' u d :
  well_formed h -> live h k = Some b -> provenance p = Some k ->
  future (retire h k) h' -> load64 h' u (offset p d) = None.
Proof.
  intros Hwf Hlive Hp F.
  pose proof (dead_stays_dead _ _ _ (retired_dead _ _ _ Hwf Hlive) F) as [_ H].
  unfold load64, lookup_ptr. rewrite offset_keeps_identity, Hp, H. reflexivity.
Qed.

Theorem no_grant_no_read h u p b :
  lookup_ptr h p = Some b -> rights b u = None -> load64 h u p = None.
Proof.
  intros H R. unfold load64. rewrite H. unfold permits. rewrite R, andb_false_r.
  reflexivity.
Qed.
