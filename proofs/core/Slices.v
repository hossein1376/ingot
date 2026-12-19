(* A relation between an independent byte heap and the pure ReadAt input. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt Elision Bytes Storage.
Import ListNotations.
Open Scope Z_scope.

Record slice := Slice { data : pointer; count : Z }.
Definition element s j := offset (data s) (8 * j).

(* The slice need not start at the allocation base. A grant may cover more
   than this view. An empty slice may use a non-null aligned sentinel. *)
Record represents (h : heap) (u : principal) (s : slice) (xs : list Z) : Prop := {
  heap_ok : well_formed h;
  length_ok : count s = lengthZ xs;
  count_ok : count s <= 2^62;
  values_ok : Forall i64 xs;
  address_ok : 0 < address (data s) < limit;
  alignment_ok : address (data s) mod 8 = 0;
  backing : xs = [] \/
    exists b pre post g,
      lookup_ptr h (data s) = Some b /\
      storage b = pre ++ image xs ++ post /\
      address (data s) = start b + Z.of_nat (length pre) /\
      rights b u = Some g /\
      lo g <= address (data s) /\
      address (data s) + 8 * count s <= hi g
}.

(* No premise mentions execution, a successful load or its result. *)
Theorem element_address h u s xs j :
  represents h u s xs -> in_range xs j ->
  address (element s j) = address (data s) + 8 * j /\
  exists b pre post,
    lookup_ptr h (element s j) = Some b /\
    within64 b (address (element s j)) = true /\
    permits b u Shared (address (element s j)) 8 = true /\
    storage b = pre ++ image xs ++ post /\
    address (element s j) - start b = Z.of_nat (length pre) + 8 * j.
Proof.
  intros [[Hw _] Hlen Hcount Hvals Ha Halign Hback] [Hlo Hhi].
  destruct Hback as [-> | (b & pre & post & g & Hptr & Hbs & Hstart & Hg & Gl & Gh)].
  { change (j < 0) in Hhi. lia. }
  assert (Hblock : valid_block b).
  { unfold lookup_ptr in Hptr. destruct (provenance (data s)) as [k|];
      [exact (proj2 (Hw k b Hptr)) | discriminate]. }
  destruct Hblock as [Hpos [Hend _]].
  assert (Hsize : address (data s) + 8 * count s <= finish b).
  { unfold finish. rewrite Hbs, !length_app, image_size.
    unfold lengthZ in Hlen. lia. }
  assert (Hnowrap : address (element s j) = address (data s) + 8 * j).
  { unfold element, offset. cbn [address]. apply Z.mod_small. lia. }
  split; [exact Hnowrap | ].
  exists b, pre, post. rewrite Hnowrap.
  split.
  - exact Hptr.
  - split.
    + unfold within64. repeat rewrite andb_true_iff.
      rewrite !Z.leb_le, Z.ltb_lt, Z.eqb_eq.
      replace (8 * j) with (j * 8) by lia.
      rewrite Z.mod_add by lia. lia.
    + split.
      * unfold permits. rewrite Hg. repeat rewrite andb_true_iff.
        rewrite !Z.leb_le, Z.ltb_lt. intuition lia.
      * split; [exact Hbs | lia].
Qed.

(* The concrete load consults a pointer, the principal's grant and bytes.
   There is no logical sequence argument. *)
Definition element_load h u s j := load64 h u (element s j).

Theorem element_load_correct h u s xs j v :
  represents h u s xs -> at_position xs j v ->
  element_load h u s j = Some v.
Proof.
  intros Rep [k [Hk Hnth]]. subst j.
  assert (Hrange : in_range xs (Z.of_nat k)).
  { assert (Hk : (k < length xs)%nat).
    { apply (proj1 (nth_error_Some xs k)). rewrite Hnth. discriminate. }
    unfold in_range, lengthZ. lia. }
  destruct (element_address h u s xs _ Rep Hrange)
    as [_ (b & pre & post & Hb & Hwithin & Hperm & Hbs & Hoffset)].
  unfold element_load, load64.
  rewrite Hb, Hwithin, Hperm, Hbs, Hoffset. cbn [andb].
  replace (Z.to_nat (Z.of_nat (length pre) + 8 * Z.of_nat k))
    with (length pre + 8 * k)%nat by lia.
  rewrite skip_prefix. apply image_lookup; [exact Hnth | ].
  apply (proj1 (Forall_forall _ _) (values_ok _ _ _ _ Rep) v).
  exact (nth_error_In _ _ Hnth).
Qed.

(* None denotes an invalid access. Some (T01 ...) is a defined bounds trap.
   The second mode removes the slice check only, never the abstract machine's
   requirements for a valid memory access. *)
Inductive check_mode := KeepBounds | OmitBounds.
Definition load_slice mode h u s j : option outcome :=
  let read := fun _ : unit => option_map Returned (element_load h u s j) in
  match mode with
  | KeepBounds =>
      if (j <? 0) || (count s <=? j)
      then Some (T01 j (count s)) else read tt
  | OmitBounds => read tt
  end.

Theorem load_slice_in_range mode h u s xs j :
  represents h u s xs -> in_range xs j ->
  load_slice mode h u s j = Some (checked xs j).
Proof.
  intros Rep Hi.
  destruct (checked_in_range _ _ Hi) as [v [Hc Hv]].
  destruct Hi as [Hlo Hhi].
  unfold load_slice. rewrite Hc, (element_load_correct _ _ _ _ _ _ Rep Hv).
  destruct mode; [|reflexivity].
  rewrite (length_ok _ _ _ _ Rep), (proj2 (Z.ltb_ge j 0) Hlo),
          (proj2 (Z.leb_gt _ _) Hhi). reflexivity.
Qed.

Theorem checked_load_refines h u s xs j :
  represents h u s xs ->
  load_slice KeepBounds h u s j = Some (checked xs j).
Proof.
  intro Rep. pose proof (length_ok _ _ _ _ Rep) as Hlen.
  destruct (j <? 0) eqn:Hlo.
  - unfold load_slice, checked. rewrite Hlo, Hlen. reflexivity.
  - destruct (lengthZ xs <=? j) eqn:Hhi.
    + assert (Hnone : nth_error xs (Z.to_nat j) = None).
      { apply nth_error_None. apply Z.leb_le in Hhi. unfold lengthZ in Hhi. lia. }
      unfold load_slice, checked. rewrite Hlo, Hlen, Hhi, Hnone. reflexivity.
    + apply Z.ltb_ge in Hlo. apply Z.leb_gt in Hhi.
      apply load_slice_in_range; [assumption | split; assumption].
Qed.

(* This evaluator takes the length from the descriptor. In particular, xs
   is absent from its input even when evaluating the outer guard. *)
Definition mem_word s i x :=
  match x with Zero => 0 | Index => i | Length => count s end.
Definition mem_test s i c :=
  match c with
  | Lt x y => mem_word s i x <? mem_word s i y
  | Ge x y => mem_word s i y <=? mem_word s i x
  end.
Fixpoint mem_run mode h u s i p : option outcome :=
  match p with
  | FailOutside => Some Outside
  | ReturnAt x => load_slice mode h u s (mem_word s i x)
  | Branch c yes no =>
      if mem_test s i c then mem_run mode h u s i yes else mem_run mode h u s i no
  end.

Lemma test_agrees s xs i c :
  count s = lengthZ xs -> mem_test s i c = test xs i c.
Proof.
  intro H. destruct c as [x y|x y]; destruct x, y;
    cbn [mem_test mem_word test word]; now try rewrite H.
Qed.

Theorem execution_refines mode h u s xs i p :
  represents h u s xs ->
  (mode = OmitBounds -> loads_valid xs i p) ->
  mem_run mode h u s i p = Some (run xs i p).
Proof.
  intro Rep. pose proof (length_ok _ _ _ _ Rep) as Hlen.
  induction p as [|x|c yes IHy no IHn]; intro Safe.
  - reflexivity.
  - assert (E : mem_word s i x = word xs i x) by (destruct x; simpl; auto).
    cbn [mem_run run execute]. rewrite E. destruct mode.
    + exact (checked_load_refines _ _ _ _ _ Rep).
    + exact (load_slice_in_range _ _ _ _ _ _ Rep (Safe eq_refl)).
  - cbn [mem_run run execute]. rewrite (test_agrees s xs i c Hlen).
    cbn [loads_valid] in Safe. destruct (test xs i c).
    + exact (IHy Safe).
    + exact (IHn Safe).
Qed.

Theorem read_at_refines mode h u s xs i :
  represents h u s xs ->
  mem_run mode h u s i read_at = Some (run xs i read_at).
Proof.
  intro Rep. apply execution_refines; [exact Rep | ].
  intro. apply read_at_loads_valid.
Qed.

Corollary read_at_memory_contract mode h u s xs i :
  represents h u s xs -> i64 i ->
  exists out, mem_run mode h u s i read_at = Some out /\
    contract xs i out /\ (forall v, out = Returned v -> i64 v).
Proof.
  intros Rep Hi. exists (run xs i read_at). split.
  - now apply read_at_refines.
  - apply read_at_i64. unfold valid. split; [exact (values_ok _ _ _ _ Rep) | ].
    rewrite <- (length_ok _ _ _ _ Rep). exact (conj (count_ok _ _ _ _ Rep) Hi).
Qed.

(* In the allocate/retire fragment, unrelated lifetime changes do not
   invalidate a slice. An empty view needs no live storage at all. *)
Theorem represents_survives h h' u s xs :
  represents h u s xs -> future h h' ->
  (xs <> [] -> lookup_ptr h' (data s) <> None) ->
  represents h' u s xs.
Proof.
  intros [Hw Hlen Hmax Hv Ha Hal Hback] F Alive.
  constructor; [exact (future_wf h h' Hw F) | assumption .. | ].
  destruct (list_eq_dec Z.eq_dec xs []) as [E|NE]; [now left | right].
  destruct Hback as [E|(b & pre & post & g & Hb & Hrest)]; [contradiction | ].
  exists b, pre, post, g. split; [|exact Hrest].
  specialize (Alive NE). unfold lookup_ptr in *.
  destruct (provenance (data s)) as [k|]; [|discriminate].
  destruct (old_slot h h' k F (proj1 (proj1 Hw k b Hb))) as [_ [Hgone|Hsame]].
  - contradiction.
  - now rewrite Hsame.
Qed.

Corollary read_at_stable mode h h' u s xs i :
  represents h u s xs -> future h h' ->
  (xs <> [] -> lookup_ptr h' (data s) <> None) ->
  mem_run mode h' u s i read_at = mem_run mode h u s i read_at.
Proof.
  intros Rep F Alive. rewrite (read_at_refines mode h u s xs i Rep).
  apply read_at_refines. exact (represents_survives h h' u s xs Rep F Alive).
Qed.
