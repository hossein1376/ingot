(* Sequential storage transitions. A loan name is the pair (allocation, tag).
   Each operation presents the tag it uses. Only allocation creates an owner. *)
From Stdlib Require Import List ZArith Lia Bool.
Require Import ReadAt Bytes Storage Loans Mutation.
Import ListNotations.
Open Scope Z_scope.

Record world := World {
  fresh : alloc_id;
  slots : alloc_id -> option allocation
}.
Definition snapshot w :=
  Heap (fresh w) (fun k => option_map expose (slots w k)).
Definition safe w :=
  (forall k c, slots w k = Some c -> (k < fresh w)%nat /\ valid_alloc c) /\
  (forall k j c d, k <> j -> slots w k = Some c -> slots w j = Some d ->
     disjoint (expose c) (expose d)).
Definition vacant := World 0%nat (fun _ => None).
Lemma vacant_safe : safe vacant.
Proof. split; intros; discriminate. Qed.

Theorem snapshot_safe w : safe w -> well_formed (snapshot w).
Proof.
  intros [V D]. split; cbn [snapshot live next_id].
  - intros k b. destruct (slots w k) eqn:E; [|discriminate].
    intro H. injection H as <-. specialize (V _ _ E). split; [tauto|].
    apply expose_valid. tauto.
  - intros k j b d N. destruct (slots w k) eqn:K, (slots w j) eqn:J;
      intros E F; try discriminate.
    injection E as <-. injection F as <-. exact (D _ _ _ _ N K J).
Qed.

Definition replace_slot w k (d : option allocation) :=
  World (fresh w) (fun j => if Nat.eq_dec j k then d else slots w j).
Lemma slot_here w k d : slots (replace_slot w k d) k = d.
Proof. cbn [replace_slot slots]. destruct (Nat.eq_dec k k); congruence. Qed.
Lemma slot_elsewhere w k d j :
  j <> k -> slots (replace_slot w k d) j = slots w j.
Proof. intro H. cbn [replace_slot slots]. destruct (Nat.eq_dec j k); congruence. Qed.

(* New storage starts uninitialized. A successful placement must fit and
   be disjoint from all live allocations. *)
Definition blank a n := Alloc a (repeat None n) (initial a (a + Z.of_nat n)).
Definition space w a n :=
  0 < a /\ (0 < n)%nat /\ a + Z.of_nat n <= limit /\
  forall k c, slots w k = Some c -> disjoint (expose (blank a n)) (expose c).
Definition reserve w a n :=
  World (S (fresh w)) (slots (replace_slot w (fresh w) (Some (blank a n)))).

Lemma blank_valid a n :
  0 < a -> (0 < n)%nat -> a + Z.of_nat n <= limit -> valid_alloc (blank a n).
Proof.
  intros P N E. unfold valid_alloc, top, finish.
  cbn [blank base ledger expose start storage cells]. rewrite repeat_length.
  split; [assumption|]. split; [assumption|]. apply initial_sound. lia.
Qed.

Theorem reserve_safe w a n :
  safe w -> space w a n -> safe (reserve w a n).
Proof.
  intros [V D] [P [N [E F]]]. split; cbn [reserve replace_slot slots fresh].
  - intros k c. destruct (Nat.eq_dec k (fresh w)) as [->|H].
    + intro Q. injection Q as <-. split; [lia|now apply blank_valid].
    + intro Q. specialize (V _ _ Q). split; [lia|tauto].
  - intros k j c d M. destruct (Nat.eq_dec k (fresh w)) as [->|H],
      (Nat.eq_dec j (fresh w)) as [->|G]; intros K J.
    + contradiction.
    + injection K as <-. exact (F _ _ J).
    + injection J as <-. specialize (F _ _ K). unfold disjoint in *. tauto.
    + exact (D _ _ _ _ M K J).
Qed.

Inductive operation :=
| Lend (g : grant)
| EndLoan
| Store (a v : Z)
| Free (a : Z).
Inductive result := Denied | Changed (d : allocation) | Released.
Definition apply_book c B :=
  match B with Some b => Changed (rebook c b) | None => Denied end.
Definition edit c u op :=
  match op with
  | Lend g => apply_book c (delegate (ledger c) u g)
  | EndLoan => apply_book c (revoke (ledger c) u)
  | Store a v => if writable c u a v then Changed (write c a v) else Denied
  | Free a => if Nat.eqb u 0 && (a =? base c) && unborrowed (ledger c)
              then Released else Denied
  end.
Definition perform w k u op :=
  match slots w k with
  | None => None
  | Some c =>
      match edit c u op with
      | Denied => None
      | Changed d => Some (replace_slot w k (Some d))
      | Released => Some (replace_slot w k None)
      end
  end.

Lemma change_safe c u op d :
  valid_alloc c -> edit c u op = Changed d -> valid_alloc d /\ same_extent c d.
Proof.
  intros V. destruct op; cbn [edit].
  - destruct (delegate _ _ _) eqn:E; [|discriminate].
    intro H. injection H as <-. destruct V as [P [T B]].
    split; [|split; reflexivity]. split; [exact P|]. split; [exact T|].
    exact (delegate_sound _ _ _ _ _ _ B E).
  - destruct (revoke _ _) eqn:E; [|discriminate].
    intro H. injection H as <-. destruct V as [P [T B]].
    split; [|split; reflexivity]. split; [exact P|]. split; [exact T|].
    exact (revoke_sound _ _ _ _ _ B E).
  - destruct (writable _ _ _ _) eqn:E; [|discriminate].
    intro H. injection H as <-. exact (conj (write_valid _ _ _ _ V E)
                                             (write_extent _ _ _ _ E)).
  - destruct (_ && _); discriminate.
Qed.

Theorem free_requires_owner c u a :
  edit c u (Free a) = Released <->
  u = 0%nat /\ a = base c /\
  forall x, In x (loans (ledger c)) -> tag x = 0%nat.
Proof.
  cbn [edit]. rewrite <- unborrowed_spec.
  destruct (Nat.eqb u 0 && (a =? base c) && unborrowed (ledger c)) eqn:E.
  - rewrite !andb_true_iff, Nat.eqb_eq, Z.eqb_eq in E. intuition.
  - rewrite <- not_true_iff_false, !andb_true_iff, Nat.eqb_eq, Z.eqb_eq in E.
    intuition congruence.
Qed.

Lemma replace_safe w k c next :
  safe w -> slots w k = Some c ->
  (forall d, next = Some d -> valid_alloc d /\ same_extent c d) ->
  safe (replace_slot w k next).
Proof.
  intros [V D] K H. split; cbn [replace_slot slots fresh].
  - intros i x. destruct (Nat.eq_dec i k) as [->|N]; [|apply V].
    intro X. exact (conj (proj1 (V _ _ K)) (proj1 (H _ X))).
  - intros i j x y N. destruct (Nat.eq_dec i k) as [->|I],
      (Nat.eq_dec j k) as [->|J]; intros X Y.
    + contradiction.
    + specialize (D _ _ _ _ N K Y). destruct (H _ X) as [_ [A T]].
      change (top x <= base y \/ top y <= base x). now rewrite <- A, <- T.
    + specialize (D _ _ _ _ N X K). destruct (H _ Y) as [_ [A T]].
      change (top x <= base y \/ top y <= base x). now rewrite <- A, <- T.
    + exact (D _ _ _ _ N X Y).
Qed.

Theorem perform_safe w k u op w' :
  safe w -> perform w k u op = Some w' -> safe w'.
Proof.
  intros S. unfold perform. destruct (slots w k) as [c|] eqn:K; [|discriminate].
  destruct (edit c u op) eqn:E; [discriminate| |]; intro H; injection H as <-;
    apply (replace_safe _ _ _ _ S K); intros d' Q; [|discriminate].
  injection Q as <-. exact (change_safe _ _ _ _ (proj2 (proj1 S _ _ K)) E).
Qed.

(* Extend a reservation without changing its identity. The byte layer
   must still be blank and have the initial owner-only ledger. Clients
   with typed slots above this layer must preserve those slots separately. *)
Definition can_extend w k a old n :=
  slots w k = Some (blank a old) /\ (old < n)%nat /\
  space (replace_slot w k None) a n.
Definition extend_block w k a n := replace_slot w k (Some (blank a n)).

Theorem extend_safe w k a old n :
  safe w -> can_extend w k a old n -> safe (extend_block w k a n).
Proof.
  intros [V D] [K [_ [P [N [B Room]]]]].
  assert (F : forall j c, j <> k -> slots w j = Some c ->
      disjoint (expose (blank a n)) (expose c)).
  { intros j c J C. apply (Room j c). now rewrite slot_elsewhere. }
  unfold extend_block. split.
  - intros j c C. destruct (Nat.eq_dec j k) as [->|J].
    + rewrite slot_here in C. injection C as <-. split.
      * exact (proj1 (V _ _ K)).
      * now apply blank_valid.
    + rewrite slot_elsewhere in C by assumption. exact (V _ _ C).
  - intros i j c d M C E. destruct (Nat.eq_dec i k) as [->|I].
    + rewrite slot_here in C. injection C as <-. rewrite slot_elsewhere in E by congruence.
      exact (F _ _ (not_eq_sym M) E).
    + rewrite slot_elsewhere in C by assumption. destruct (Nat.eq_dec j k) as [->|J].
      * rewrite slot_here in E. injection E as <-. specialize (F _ _ I C).
        unfold disjoint in *. tauto.
      * rewrite slot_elsewhere in E by assumption. exact (D _ _ _ _ M C E).
Qed.

Inductive steps (w : world) : world -> Prop :=
| unchanged : steps w w
| new_step m a n : steps w m -> space m a n -> steps w (reserve m a n)
| op_step m k u op m' : steps w m -> perform m k u op = Some m' -> steps w m'
| extend_step m k a old n : steps w m -> can_extend m k a old n ->
    steps w (extend_block m k a n).

Theorem steps_safe w w' : safe w -> steps w w' -> safe w'.
Proof. intros H R. induction R; eauto using reserve_safe, perform_safe, extend_safe. Qed.

Corollary reachable_well_formed w :
  steps vacant w -> well_formed (snapshot w).
Proof. intro H. apply snapshot_safe. exact (steps_safe _ _ vacant_safe H). Qed.

(* A later live slot under an old ID must descend from the same live slot.
   The relation also transports every expired loan through the transition. *)
Definition history w w' :=
  forall k, (k < fresh w)%nat ->
    (k < fresh w')%nat /\
    forall d, slots w' k = Some d -> exists c, slots w k = Some c /\
      forall u, expired (ledger c) u -> expired (ledger d) u.

Lemma change_preserves_expiry c u op d :
  edit c u op = Changed d -> forall i, expired (ledger c) i -> expired (ledger d) i.
Proof.
  destruct op; cbn [edit].
  - destruct (delegate _ _ _) eqn:E; [|discriminate].
    intro H. injection H as <-. intros i I. exact (delegate_keeps_expired _ _ _ _ _ I E).
  - destruct (revoke _ _) eqn:E; [|discriminate].
    intro H. injection H as <-. intros i I. exact (revoke_keeps_expired _ _ _ _ I E).
  - destruct (writable _ _ _ _); [|discriminate]. intro H. injection H as <-. auto.
  - destruct (_ && _); discriminate.
Qed.

Theorem steps_history w w' : steps w w' -> history w w'.
Proof.
  intro R. induction R as [|m a n R IH Space|m j u op t R IH E|m j a old n R IH [J _]];
    intros k I.
  - split; [exact I|]. intros d D. exists d. auto.
  - destruct (IH k I) as [K Q]. split; [cbn [reserve fresh]; lia|].
    intros d D. apply Q. change (slots (replace_slot m (fresh m)
      (Some (blank a n))) k = Some d) in D.
    now rewrite slot_elsewhere in D by lia.
  - destruct (IH k I) as [K Q].
    unfold perform in E. destruct (slots m j) as [b|] eqn:J; [|discriminate].
    destruct (edit b u op) eqn:F; [discriminate| |]; injection E as <-;
      split; try exact K; intros d' D; destruct (Nat.eq_dec k j) as [->|N];
      try (rewrite slot_elsewhere in D by assumption; now apply Q);
      rewrite slot_here in D; try discriminate.
    injection D as <-. destruct (Q b J) as (c & C & Keep). exists c.
    split; [exact C|]. intros i H. apply (change_preserves_expiry _ _ _ _ F).
    now apply Keep.
  - destruct (IH k I) as [K Q]. split; [exact K|]. intros d D.
    unfold extend_block in D. destruct (Nat.eq_dec k j) as [->|M].
    + destruct (Q _ J) as (c & C & Keep). exists c. split; [exact C|].
      intros i H. destruct (Keep i H) as [L G].
      change (i < 1)%nat in L. assert (i = 0%nat) by lia. subst i. discriminate.
    + apply Q. now rewrite slot_elsewhere in D by assumption.
Qed.

Definition invalid w k u :=
  (k < fresh w)%nat /\
  forall c, slots w k = Some c -> expired (ledger c) u.

Theorem revoked_forever w k u m t :
  safe w -> perform w k u EndLoan = Some m -> steps m t -> invalid t k u.
Proof.
  intros S E R. unfold perform in E.
  destruct (slots w k) as [c|] eqn:C; [|discriminate].
  cbn [edit] in E. destruct (revoke _ _) eqn:F; [|discriminate].
  injection E as <-. destruct (proj1 S _ _ C) as [K [_ [_ B]]].
  destruct (steps_history _ _ R k K) as [T Q]. split; [exact T|].
  intros d D. destruct (Q d D) as (b' & L & Keep). rewrite slot_here in L.
  injection L as <-. apply Keep. exact (revoked_expires _ _ _ _ _ B F).
Qed.

Theorem free_forever w k u a m t :
  safe w -> perform w k u (Free a) = Some m -> steps m t ->
  (k < fresh t)%nat /\ slots t k = None.
Proof.
  intros S E R. unfold perform in E.
  destruct (slots w k) as [c|] eqn:C; [|discriminate].
  cbn [edit] in E. destruct (_ && _) eqn:F; [|discriminate].
  injection E as <-. destruct (steps_history _ _ R k (proj1 (proj1 S _ _ C))) as [T Q].
  split; [exact T|]. destruct (slots t k) eqn:D; [|reflexivity].
  destruct (Q _ eq_refl) as (b & L & _). rewrite slot_here in L. discriminate.
Qed.

Definition read_word w k u a := load64 (snapshot w) u (Ptr (Some k) a).
Theorem invalid_no_read w k u a : invalid w k u -> read_word w k u a = None.
Proof.
  intros [_ I]. unfold read_word, load64. cbn [snapshot live lookup_ptr provenance].
  destruct (slots w k) as [c|] eqn:C; [|reflexivity].
  specialize (I c eq_refl). destruct I as [_ E].
  cbn [option_map]. unfold permits. cbn [expose rights]. unfold effective. now rewrite E, andb_false_r.
Qed.

Theorem invalid_no_operation w k u op :
  safe w -> invalid w k u -> perform w k u op = None.
Proof.
  intros S [_ I]. unfold perform. destruct (slots w k) as [c|] eqn:C; [|reflexivity].
  destruct (I _ eq_refl) as [_ E].
  destruct op; cbn [edit].
  - unfold delegate. now rewrite E.
  - unfold revoke. now rewrite E.
  - unfold writable, permits. cbn [expose rights]. unfold effective. now rewrite E, andb_false_r.
  - destruct (Nat.eqb u 0) eqn:U; [|reflexivity]. apply Nat.eqb_eq in U. subst.
    destruct (proj1 S _ _ C) as [_ [_ [_ B]]].
    exfalso. apply (proj1 (missing _ _) E _ (has_owner _ _ _ B)). reflexivity.
Qed.

Lemma store_inv w k u a v w' :
  perform w k u (Store a v) = Some w' ->
  exists c, slots w k = Some c /\ writable c u a v = true /\
            w' = replace_slot w k (Some (write c a v)).
Proof.
  unfold perform. destruct (slots w k) as [c|]; [|discriminate].
  cbn [edit]. destruct (writable c u a v) eqn:W; [|discriminate].
  intro E. injection E as <-. exists c. auto.
Qed.

Theorem store_authority w k u a v w' :
  safe w -> perform w k u (Store a v) = Some w' ->
  exists c l, slots w k = Some c /\ In l (loans (ledger c)) /\ tag l = u /\
    access (region l) = Exclusive /\ busy (ledger c) u = false /\
    lo (region l) <= a /\ a + 8 <= hi (region l) /\ a mod 8 = 0 /\ i64 v.
Proof.
  intros S E. destruct (store_inv _ _ _ _ _ _ E) as (c & C & W & _).
  destruct (write_facts _ _ _ _ W) as (_ & P & V & _ & _ & A).
  unfold permits in P. cbn [expose rights] in P.
  destruct (effective _ _) as [g|] eqn:F; [|discriminate].
  rewrite !andb_true_iff, !Z.leb_le in P.
  assert (M : access g = Exclusive) by (destruct (access g); intuition discriminate).
  destruct (proj1 S _ _ C) as [_ [_ [_ B]]].
  apply (effective_spec _ _ _ _ _ B) in F. destruct F as (l & L & T & <- & H).
  exists c, l. intuition.
Qed.

Theorem store_reads_back w k u a v w' :
  perform w k u (Store a v) = Some w' -> read_word w' k u a = Some v.
Proof.
  intro E. destruct (store_inv _ _ _ _ _ _ E) as (c & C & W & ->).
  destruct (write_facts _ _ _ _ W) as (A & P & V & _).
  assert (A' : within64 (expose (write c a v)) a = true).
  { unfold within64. change (finish (expose (write c a v))) with (top (write c a v)).
    rewrite <- (proj2 (write_extent _ _ _ _ W)). exact A. }
  assert (P' : permits (expose (write c a v)) u Shared a 8 = true)
    by exact (write_readable _ _ _ P).
  unfold read_word, load64. cbn [lookup_ptr provenance live snapshot address].
  rewrite slot_here. cbn [option_map]. rewrite A', P'.
  exact (overwrite_reads _ _ _ (write_fits _ _ _ _ W) V).
Qed.

Definition initialized (b : cell) := exists v, b = Some v /\ 0 <= v < 256.
Lemma unpack_initialized n bs x :
  unpack n bs = Some x ->
  0 <= x < radix n /\ length (firstn n bs) = n /\ Forall initialized (firstn n bs).
Proof.
  revert bs x. induction n as [|n IH]; intros bs x E.
  - cbn in E. injection E as <-. cbn. repeat split; auto; try lia.
  - destruct bs as [|[b|] tail]; try discriminate.
    cbn [unpack] in E. destruct ((0 <=? b) && (b <? 256)) eqn:B; [|discriminate].
    destruct (unpack n tail) eqn:U; [|discriminate]. injection E as <-.
    rewrite andb_true_iff, Z.leb_le, Z.ltb_lt in B.
    destruct (IH _ _ U) as [R [L F]]. cbn [radix firstn length].
    split; [change (0 <= b + 256*z < 256 * radix n); lia|].
    split; [now rewrite L|]. constructor; [exists b; auto|exact F].
Qed.

Lemma decode_initialized bs v :
  decode64 bs = Some v ->
  i64 v /\ length (firstn 8 bs) = 8%nat /\ Forall initialized (firstn 8 bs).
Proof.
  unfold decode64. destruct (unpack 8 bs) eqn:E; [|discriminate].
  intro H. injection H as <-. destruct (unpack_initialized _ _ _ E) as [R F].
  split; [|exact F]. change (0 <= z < 2 * sign_bit) in R.
  change (-sign_bit <= signed z < sign_bit).
  unfold signed. change limit with (2 * sign_bit).
  destruct (z <? sign_bit) eqn:M; [apply Z.ltb_lt in M | apply Z.ltb_ge in M]; lia.
Qed.

Theorem read_authority w k u a v :
  safe w -> read_word w k u a = Some v ->
  exists c l, slots w k = Some c /\ In l (loans (ledger c)) /\ tag l = u /\
    (access (region l) = Exclusive -> busy (ledger c) u = false) /\
    lo (region l) <= a /\ a + 8 <= hi (region l) /\ a mod 8 = 0 /\ i64 v /\
    let bytes := firstn 8 (skipn (position c a) (cells c)) in
    length bytes = 8%nat /\ Forall initialized bytes.
Proof.
  intros S. unfold read_word, load64. cbn [lookup_ptr provenance live snapshot address].
  destruct (slots w k) as [c|] eqn:C; [|discriminate]. cbn [option_map].
  destruct (within64 _ _ && permits _ _ _ _ _) eqn:F; [|discriminate].
  intro E. apply decode_initialized in E.
  apply andb_true_iff in F as [A P]. unfold within64 in A.
  rewrite !andb_true_iff, Z.eqb_eq in A.
  unfold permits in P. cbn [expose rights] in P.
  destruct (effective _ _) as [g|] eqn:G; [|discriminate].
  rewrite !andb_true_iff, !Z.leb_le in P.
  destruct (proj1 S _ _ C) as [_ [_ [_ B]]].
  apply (effective_spec _ _ _ _ _ B) in G.
  destruct G as (l & L & T & <- & I). exists c, l.
  split; [reflexivity|]. split; [exact L|]. split; [exact T|]. split; [exact I|].
  split; [tauto|]. split; [tauto|]. split; [tauto|exact E].
Qed.
