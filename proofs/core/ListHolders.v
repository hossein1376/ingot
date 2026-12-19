(* Distinct local names can designate the same shared tag. Parent
   locals need not survive as long as their delegated authority does. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep.
Import ListNotations.
Open Scope nat_scope.

Definition bindings := env list_ref.
Definition tracked b (r : bindings) :=
  forall a h, r a = Some h -> exists x, held b h x.
Definition unique_writers b (r : bindings) :=
  forall a d h x, r a = Some h -> r d = Some h -> held b h x ->
    access (region x) = Exclusive -> a = d.

Record ready {A} (l : vector A) b r : Prop := {
  valid_tree : tree_ok l b;
  all_tracked : tracked b r;
  writers_affine : unique_writers b r
}.

Definition roots (r : bindings) live :=
  flat_map (fun a => match r a with Some h => [ref_tag h] | None => [] end) live.
Definition forget_dead (r : bindings) live : bindings :=
  fun a => if in_dec Nat.eq_dec a live then r a else None.

Lemma root_exact r live u :
  In u (roots r live) <-> exists a h, In a live /\ r a = Some h /\ ref_tag h = u.
Proof.
  unfold roots. rewrite in_flat_map. split.
  - intros (a & I & E). destruct (r a) as [h|] eqn:R; [|contradiction].
    destruct E as [E|[]]. exists a,h. auto.
  - intros (a & h & I & R & <-). exists a. rewrite R. now split; [|left].
Qed.

Lemma forget_exact r live a h :
  forget_dead r live a = Some h <-> In a live /\ r a = Some h.
Proof.
  unfold forget_dead. destruct (in_dec _ _ _); intuition discriminate.
Qed.

Definition trim b r live :=
  let B := self_book b in
  option_map (fun C => ReceiverState (self_id b) C (projection_at b))
    (sweep (length (loans B)) B (mark B (roots r live))).

Record trimmed b r live c : Prop := {
  by_revocation : releases (self_book b) (self_book c);
  same_receiver : self_id c = self_id b;
  same_windows : projection_at c = projection_at b;
  remaining_tags : forall x, In x (loans (self_book c)) <->
    In x (loans (self_book b)) /\ mark (self_book b) (roots r live) (tag x) = true
}.

Theorem trim_total b r live : sound_book 0 1 (self_book b) ->
  exists c, trim b r live = Some c /\ trimmed b r live c.
Proof.
  intro S. unfold trim. destruct (sweep_exact _ _ _ S (mark_closed _ (roots r live) S)
    (Nat.le_refl _)) as (C & E & R & K). rewrite E.
  eexists. split; [reflexivity|]. constructor; auto.
Qed.

Section Cleanup.
Context {b : receiver_state} {r : bindings} {live : list local} {c : receiver_state}.
Hypothesis T : trimmed b r live c.

Lemma held_before h x : held c h x -> held b h x.
Proof.
  unfold held. rewrite (same_receiver _ _ _ _ T), (remaining_tags _ _ _ _ T). tauto.
Qed.

Theorem live_alias a h x :
  In a live -> r a = Some h -> held b h x ->
  forget_dead r live a = Some h /\ held c h x /\
  projection_at c (tag x) = projection_at b (tag x).
Proof.
  intros I E (Id & N & X & K). split; [now apply forget_exact|].
  split; [|now rewrite (same_windows _ _ _ _ T)].
  unfold held. rewrite (same_receiver _ _ _ _ T), (remaining_tags _ _ _ _ T).
  split; [exact Id|]. split; [exact N|]. split; [|exact K].
  split; [exact X|]. apply mark_exact. right. exists x. split; [exact X|].
  split; [apply root_exact; exists a,h; auto|now left].
Qed.

Theorem cleanup_ready {A} (l : vector A) :
  ready l b r -> ready l c (forget_dead r live).
Proof.
  intros [[S W] Tr Un]. constructor.
  - constructor; [exact (proj1 (releases_sound _ _ S (by_revocation _ _ _ _ T)))|].
    intros x X N. rewrite (same_windows _ _ _ _ T). apply W; [|exact N].
    exact (proj1 (proj1 (remaining_tags _ _ _ _ T x) X)).
  - intros a h H. apply forget_exact in H as [I E]. destruct (Tr _ _ E) as [x X].
    exists x. exact (proj1 (proj2 (live_alias _ _ _ I E X))).
  - intros a d h x E F X. apply forget_exact in E,F.
    exact (Un _ _ _ _ (proj2 E) (proj2 F) (held_before _ _ X)).
Qed.

Theorem trim_expires h x :
  sound_book 0 1 (self_book b) -> held b h x ->
  mark (self_book b) (roots r live) (tag x) = false -> stale c h.
Proof.
  intros S (I & N & X & K) F. unfold stale,expired.
  destruct (releases_sound _ _ S (by_revocation _ _ _ _ T)) as (_ & Counter & _).
  rewrite (same_receiver _ _ _ _ T), Counter, <- K.
  split; [exact I|]. split; [exact (issued _ _ _ S _ X)|].
  apply missing. intros y Y E. apply (remaining_tags _ _ _ _ T) in Y. rewrite E,F in Y. intuition discriminate.
Qed.

(* An exclusive loan resumes precisely when no live name denotes
   a proper descendant. This includes aliases of grandchildren. *)
Theorem busy_exact u :
  sound_book 0 1 (self_book b) ->
  (busy (self_book c) u = true <->
   exists x, In x (loans (self_book b)) /\ In (tag x) (roots r live) /\ In u (ancestors x)).
Proof.
  intro S. unfold busy. rewrite existsb_exists. split.
  - intros (x & X & U). apply below_spec in U.
    apply (remaining_tags _ _ _ _ T) in X as [X K]. apply mark_exact in K.
    destruct K as [Z|(y & Y & I & D)].
    + pose proof (older _ _ _ S _ _ X U). lia.
    + exists y. split; [exact Y|]. split; [exact I|]. destruct D as [E|E].
      * now rewrite (unique_tag _ _ _ S _ _ Y X E).
      * exact (path_prefix _ _ _ S Y X E u U).
  - intros (x & X & I & U). exists x. rewrite below_spec,(remaining_tags _ _ _ _ T), mark_exact.
    split; [|exact U]. split; [exact X|]. right. exists x. auto.
Qed.

Theorem parent_resumption a h x :
  sound_book 0 1 (self_book b) -> In a live -> r a = Some h ->
  held b h x -> access (region x) = Exclusive ->
  (resolve c h = Some (Exclusive,projection_at b (tag x)) <->
   ~ exists y, In y (loans (self_book b)) /\ In (tag y) (roots r live) /\ In (tag x) (ancestors y)).
Proof.
  intros S I E X M. destruct (live_alias _ _ _ I E X) as (_ & Y & W).
  rewrite (held_resolve _ _ _ (proj1 (releases_sound _ _ S (by_revocation _ _ _ _ T))) Y),
    W,M, <- (busy_exact _ S). destruct (busy _ _); cbn; intuition discriminate.
Qed.

Theorem owner_available :
  tracked b r -> (idle_receiver c = true <-> forall a, In a live -> r a = None).
Proof.
  intro Tr. unfold idle_receiver. rewrite unborrowed_spec. split.
  - intros H a I. destruct (r a) as [h|] eqn:E; [|reflexivity].
    destruct (Tr _ _ E) as [x X]. destruct (live_alias _ _ _ I E X) as (_ & (_ & N & Y & K) & _).
    specialize (H x Y). congruence.
  - intros H x X. apply (remaining_tags _ _ _ _ T) in X as [_ K].
    apply mark_exact in K as [Z|(y & _ & I & _)]; [exact Z|].
    apply root_exact in I as (a & h & U & E & _). rewrite H in E by assumption. discriminate.
Qed.
End Cleanup.
