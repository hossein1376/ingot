(* A binding can name a suspended loan. Resolution additionally requires
   permission to use it now. Windows still live in the receiver table. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard.
Import ListNotations.
Open Scope nat_scope.

Definition held b h x :=
  self_id b = list_id h /\ ref_tag h <> 0 /\
  In x (loans (self_book b)) /\ tag x = ref_tag h.

Record tree_ok {A} (l : vector A) b : Prop := {
  book_ok : sound_book 0 1 (self_book b);
  range_ok : forall x, In x (loans (self_book b)) -> tag x <> 0 ->
    in_list l (projection_at b (tag x))
}.

Lemma direct_tree {A} (l : vector A) b : receiver_ok l b -> tree_ok l b.
Proof.
  intros [S W]. constructor; [exact S|].
  intros x X N. exact (proj2 (proj2 (W x X N))).
Qed.

Lemma held_unique {A} (l : vector A) b h x y :
  tree_ok l b -> held b h x -> held b h y -> x = y.
Proof.
  intros [B _] (_ & _ & X & E) (_ & _ & Y & F).
  exact (unique_tag _ _ _ B _ _ X Y (eq_trans E (eq_sym F))).
Qed.

Lemma held_resolve b h x :
  sound_book 0 1 (self_book b) -> held b h x ->
  resolve b h = if sharedb (access (region x)) || negb (busy (self_book b) (tag x))
                then Some (access (region x),projection_at b (tag x)) else None.
Proof.
  intros B (I & N & X & T). unfold resolve, effective.
  rewrite I, Nat.eqb_refl, (proj2 (Nat.eqb_neq _ _) N), <- T, (get_exact _ _ _ _ B X).
  destruct (access (region x)) eqn:M, (busy _ _); cbn; now rewrite ?M.
Qed.

Lemma resolve_held b h m q :
  sound_book 0 1 (self_book b) -> resolve b h = Some (m,q) ->
  exists x, held b h x /\ access (region x) = m /\ projection_at b (tag x) = q /\
    effective (self_book b) (tag x) = Some (region x).
Proof.
  intro B. unfold resolve. destruct (_ && _) eqn:E; [|discriminate].
  rewrite andb_true_iff, negb_true_iff, Nat.eqb_eq, Nat.eqb_neq in E.
  destruct (effective _ _) as [g|] eqn:G; [|discriminate].
  intro H. injection H as <- <-. pose proof G as F.
  apply (effective_spec _ _ _ _ _ B) in F as (x & X & T & <- & _).
  exists x. unfold held. rewrite T. intuition.
Qed.

Lemma receiver_region B x :
  sound_book 0 1 B -> In x (loans B) -> region x = self_grant (access (region x)).
Proof.
  intros S X. pose proof (contained _ _ _ S x X) as H.
  unfold self_grant. destruct (region x) as [a z m]. cbn in *.
  f_equal; lia.
Qed.

Theorem nested_exclusion {A} (l : vector A) b h q r m p :
  tree_ok l b -> resolve b h = Some (Exclusive,q) ->
  resolve b r = Some (m,p) -> h = r.
Proof.
  intros [B _] R S.
  destruct (resolve_held _ _ _ _ B R) as (x & (I & _ & X & T) & M & _ & G).
  destruct (resolve_held _ _ _ _ B S) as (y & (J & _ & Y & U) & _ & _ & F).
  assert (E : tag x = tag y).
  { destruct (Nat.eq_dec (tag x) (tag y)) as [E|N]; [exact E|].
    pose proof (effective_coherent _ _ _ 0 [] B _ _ _ _ N G F M) as D.
    rewrite (receiver_region _ _ B X), (receiver_region _ _ B Y) in D.
    destruct D; cbn in *; lia. }
  destruct h,r. cbn in *. congruence.
Qed.

Definition descend b u m q :=
  option_map (add_window b q) (delegate (self_book b) u (self_grant m)).

Definition extension b c m q :=
  self_id c = self_id b /\
  (forall h x, held b h x -> held c h x /\ projection_at c (tag x) = projection_at b (tag x)) /\
  (forall h, stale b h -> stale c h) /\
  (forall x, In x (loans (self_book b)) -> tag x < ref_tag (next_ref b)) /\
  resolve c (next_ref b) = Some (m,q).

Theorem descend_sound {A} (l : vector A) b u m q c :
  tree_ok l b -> in_list l q -> descend b u m q = Some c ->
  tree_ok l c /\ extension b c m q /\
  exists p, In p (loans (self_book b)) /\ tag p = u /\
    held c (next_ref b) (child (self_book b) p (self_grant m)).
Proof.
  intros [B W] Q. unfold descend.
  destruct (delegate _ _ _) as [C|] eqn:D; [|discriminate].
  intro E. injection E as <-.
  pose proof (delegate_sound _ _ _ _ _ _ B D) as Sound.
  pose proof (issued_grant _ _ _ _ _ _ B D) as Fresh.
  destruct (delegate_inv _ _ _ _ D) as (p & P & F & _ & _ & ->).
  set (t := add_window b q (issue (self_book b) p (self_grant m))).
  assert (N : next_loan (self_book b) <> 0).
  { pose proof (issued _ _ _ B _ (has_owner _ _ _ B)). cbn in *. lia. }
  assert (K : forall x, In x (loans (self_book b)) ->
              projection_at t (tag x) = projection_at b (tag x)).
  { intros x X. unfold t. cbn [add_window projection_at].
    rewrite (proj2 (Nat.eqb_neq _ _) (Nat.lt_neq _ _ (issued _ _ _ B x X))). reflexivity. }
  split.
  - constructor; [exact Sound|]. intros x [<-|X] J.
    + unfold t. cbn [add_window projection_at tag child]. now rewrite Nat.eqb_refl.
    + rewrite K by exact X. exact (W x X J).
  - split.
    + split; [reflexivity|]. split.
      * intros h x (I & A1 & X & T). split; [|now apply K].
        split; [exact I|]. split; [exact A1|]. split; [now right|exact T].
      * split.
        -- intros h [I Old]. split; [exact I|exact (delegate_keeps_expired _ _ _ _ _ Old D)].
        -- split; [exact (issued _ _ _ B)|].
           unfold resolve,t. cbn [add_window self_id next_ref list_id ref_tag self_book projection_at].
           rewrite Nat.eqb_refl, (proj2 (Nat.eqb_neq _ _) N), Fresh, Nat.eqb_refl. reflexivity.
    + exists p. split; [exact P|]. split; [exact F|]. split; [reflexivity|].
      split; [exact N|]. split; [now left|reflexivity].
Qed.

Theorem tree_borrow {A} (l : vector A) b op c h :
  tree_ok l b -> borrow_list b l op = Some (BorrowedRef c h) ->
  h = next_ref b /\ tree_ok l c /\ extension b c (method_mode op) (method_window l op).
Proof.
  intros V E. destruct (borrow_inv _ _ _ _ _ E) as (-> & D & Q & _).
  destruct (descend_sound l b 0 (method_mode op) _ c V Q D) as [T [F _]]. auto.
Qed.

(* Half-open bounds relative to the parent's projection, including
   empty slices. A narrowed shared projection gets its own ghost tag. *)
Definition subwindow q (i j : Z) :=
  Window (origin_block q) (first_slot q + Z.to_nat i) (Z.to_nat (j-i)).
Definition fits_window q i j := ((0 <=? i) && (i <=? j) && (j <=? Z.of_nat (slot_count q)))%Z.
Definition reborrow b h m i j :=
  match resolve b h with
  | Some (_,q) => if fits_window q i j then descend b (ref_tag h) m (subwindow q i j) else None
  | None => None
  end.

Lemma fits_window_spec q i j :
  fits_window q i j = true <-> (0 <= i /\ i <= j <= Z.of_nat (slot_count q))%Z.
Proof. unfold fits_window. rewrite !andb_true_iff, !Z.leb_le. tauto. Qed.

Theorem reborrow_iff {A} (l : vector A) b h m i j :
  tree_ok l b ->
  ((exists c, reborrow b h m i j = Some c) <->
   exists k q, resolve b h = Some (k,q) /\ (0 <= i /\ i <= j <= Z.of_nat (slot_count q))%Z /\
               (m = Exclusive -> k = Exclusive)).
Proof.
  intros [B W]. unfold reborrow, descend. split.
  - destruct (resolve _ _) as [[k q]|] eqn:R; [|intros [? H]; discriminate].
    destruct (fits_window _ _ _) eqn:F; [|intros [? H]; discriminate].
    destruct (delegate _ _ _) eqn:D; [|intros [? H]; discriminate].
    intros _. exists k,q. split; [reflexivity|]. split; [now apply fits_window_spec|].
    destruct (resolve_held _ _ _ _ B R) as (x & (_ & _ & X & T) & <- & _).
    destruct (delegate_inv _ _ _ _ D) as (p & P & E & (_ & _ & _ & M) & _).
    rewrite (unique_tag _ _ _ B _ _ X P ltac:(congruence)). exact M.
  - intros (k & q & R & J & M). rewrite R, (proj2 (fits_window_spec _ _ _) J).
    destruct (resolve_held _ _ _ _ B R) as (x & (_ & _ & X & T) & <- & _ & G).
    assert (H : subset (self_grant m) (region x)).
    { rewrite (receiver_region _ _ B X). unfold subset,self_grant. cbn. intuition lia. }
    destruct (can_delegate _ _ _ _ _ _ B G H) as [C D]. rewrite <- T,D. eexists. reflexivity.
Qed.

Theorem reborrow_sound {A} (l : vector A) b h m i j c :
  tree_ok l b -> reborrow b h m i j = Some c ->
  tree_ok l c /\ exists x q,
    held b h x /\ resolve b h = Some (access (region x),q) /\
    (0 <= i /\ i <= j <= Z.of_nat (slot_count q))%Z /\
    extension b c m (subwindow q i j) /\
    held c (next_ref b) (child (self_book b) x (self_grant m)) /\
    resolve c h = match access (region x) with
                  | Exclusive => None | Shared => Some (Shared,q) end.
Proof.
  intros V. pose proof (book_ok _ _ V) as B. unfold reborrow.
  destruct (resolve _ _) as [[k q]|] eqn:R; [|discriminate].
  destruct (fits_window _ _ _) eqn:F; [|discriminate]. apply fits_window_spec in F.
  intro D. destruct (resolve_held _ _ _ _ B R) as (x & H & <- & Q & _).
  pose proof H as (I & N & X & T).
  assert (L : in_list l (subwindow q i j)).
  { destruct (range_ok _ _ V x X ltac:(congruence)) as [O J]. rewrite Q in O,J.
    unfold in_list,subwindow. cbn. split; [exact O|lia]. }
  destruct (descend_sound _ _ _ _ _ _ V L D) as (U & Ext & p & P & E & G).
  rewrite (unique_tag _ _ _ B _ _ P X ltac:(congruence)) in G.
  split; [exact U|]. exists x,q. split; [exact H|]. split; [reflexivity|]. split; [exact F|].
  split; [exact Ext|]. split; [exact G|].
  destruct (proj1 (proj2 Ext) _ _ H) as [Y W]. rewrite (held_resolve _ _ _ (book_ok _ _ U) Y),W,Q.
  assert (K : busy (self_book c) (tag x) = true).
  { apply existsb_exists. exists (child (self_book b) x (self_grant m)).
    split; [exact (proj1 (proj2 (proj2 G)))|apply below_spec; now left]. }
  rewrite K. now destruct (access (region x)).
Qed.
