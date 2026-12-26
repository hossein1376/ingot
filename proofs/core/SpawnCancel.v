(* One nonparking worker invocation. Scope and task IDs distinguish
   lifetimes. The block containing the atomic flag can be recycled. *)
From Stdlib Require Import List Arith Bool.
Require Import SpawnPool.
Import ListNotations.

Section Cancel.
Context {R : Type}.
Variables (ids : list task) (parents : nat -> list nat).
Hypothesis distinct_ids : NoDup ids.

Record world := World {
  cpu : @state R;
  requested : nat -> bool;
  flag : nat -> bool;
  tls : nat -> option task
}.
Definition boot := World initial (fun _ => false) (fun _ => false) (fun _ => None).
Definition posted s i := pooled (at_job (cpu s) i) = true.
Definition valid s :=
  SpawnPool.valid ids 16 (cpu s) /\
  (forall i, posted s i -> flag s (block i) = requested s (home i)) /\
  (forall h i, tls s h = Some i -> at_job (cpu s) i = Executing Pool).

Definition affects scope h := existsb (Nat.eqb scope) (h :: parents h).
Definition store {A : Type} (m : nat -> A) h x j := if h =? j then x else m j.

(* A is the prefix already visited by a cancellation scan. The
   dispatcher cannot post or retire during this scan. Helpers can
   claim or publish, neither of which removes a posted invocation. *)
Definition scan s scope (A : list task) k :=
  flag s k || existsb (fun i =>
    pooled (at_job (cpu s) i) && affects scope (home i) && (block i =? k)) A.
Definition cancel s scope :=
  World (cpu s) (fun h => requested s h || affects scope h)
        (scan s scope ids) (tls s).

Lemma posted_live s i : posted s i -> live (at_job (cpu s) i).
Proof.
  unfold posted. destruct (at_job (cpu s) i); cbn [pooled live]; auto; discriminate.
Qed.

Theorem scan_exact s scope A i :
  valid s -> posted s i ->
  (scan s scope A (block i) = true <->
   flag s (block i) = true \/ (In i A /\ affects scope (home i) = true)).
Proof.
  intros [[_ [_ [S _]]] _] P. unfold scan. rewrite orb_true_iff, existsb_exists.
  split; intros [F|K]; try now left.
  - destruct K as (j & J & K). rewrite !andb_true_iff, Nat.eqb_eq in K.
    destruct K as [[Q H] B]. assert (E : j = i).
    { exact (proj2 (S j (posted_live _ _ Q)) i (posted_live _ _ P) B). }
    subst j. now right.
  - right. exists i. rewrite !andb_true_iff, Nat.eqb_eq. unfold posted in P. tauto.
Qed.

Lemma cancel_valid s scope : valid s -> valid (cancel s scope).
Proof.
  intros V. pose proof V as [S [F T]]. split; [exact S|]. split; [|exact T].
  intros i P. change (posted s i) in P. cbn [cancel flag requested].
  apply eq_true_iff_eq. rewrite (scan_exact _ _ _ _ V P), F by exact P.
  rewrite orb_true_iff. destruct S as [_ [_ [B _]]].
  pose proof (proj1 (B _ (posted_live _ _ P))). tauto.
Qed.

(* Reset on every successful post, including when the old bit is true.
   A claim binds a previously clear worker. Detach precedes Publish. *)
Definition prepare s i (e : @event R) :=
  match e with
  | Choose Pool => store (flag s) (block i) (requested s (home i))
  | _ => flag s
  end.
Definition after s i e u := World u (requested s) (prepare s i e) (tls s).
Definition bind s h x := World (cpu s) (requested s) (flag s) (store (tls s) h x).

Inductive change : world -> option (task * @event R) -> world -> Prop :=
| Advance s i e u :
    SpawnPool.step ids 16 (cpu s) i e u -> e <> Claim Pool ->
    (forall v h, e = Publish v -> tls s h <> Some i) ->
    change s (Some (i,e)) (after s i e u)
| Attach s i u h :
    SpawnPool.step ids 16 (cpu s) i (Claim Pool) u -> tls s h = None ->
    change s (Some (i,Claim Pool)) (bind (after s i (Claim Pool) u) h (Some i))
| Detach s h i :
    tls s h = Some i -> change s None (bind s h None)
| Signal s scope : change s None (cancel s scope).

Lemma pool_change s i e u :
  SpawnPool.step ids 16 (cpu s) i e u ->
  (e = Choose Pool -> pooled (at_job u i) = true) /\
  (pooled (at_job u i) = true -> e = Choose Pool \/ posted s i).
Proof.
  intros M. inversion M; subst. rewrite here. unfold posted.
  remember (at_job (cpu s) i) as prev. destruct H0; try destruct (detached i);
    try destruct a; cbn [pooled]; try (split; [discriminate|intuition discriminate]).
  all: destruct (select ids 16 enabled (cpu s)); intuition discriminate.
Qed.

Lemma after_valid s i e u :
  valid s -> SpawnPool.step ids 16 (cpu s) i e u ->
  (forall v h, e = Publish v -> tls s h <> Some i) ->
  valid (after s i e u).
Proof.
  intros [S [F T]] M Free.
  pose proof (SpawnPool.preserves _ _ distinct_ids _ _ _ _ S M) as U.
  destruct (pool_change _ _ _ _ M) as [A B].
  split; [exact U|]. split.
  - intros j P. cbn [after flag requested]. change (pooled (at_job u j) = true) in P.
    destruct (same j i) as [->|D].
    + destruct (B P) as [->|Old]; [unfold prepare, store; now rewrite Nat.eqb_refl|].
      destruct e; try destruct via; try exact (F _ Old).
      unfold prepare, store. now rewrite Nat.eqb_refl.
    + assert (Old : posted s j).
      { inversion M; subst. now rewrite other in P by exact D. }
      destruct e; try destruct via; try exact (F _ Old).
      unfold prepare, store. destruct (block i =? block j) eqn:E; [|exact (F _ Old)].
      apply Nat.eqb_eq in E. destruct U as [_ [_ [L _]]].
      exfalso. apply D. set (t := after s i (Choose Pool) u).
      exact (proj2 (L j (posted_live t j P)) i (posted_live t i (A eq_refl)) (eq_sym E)).
  - intros h j J. specialize (T _ _ J). cbn [cpu after]. inversion M; subst.
    destruct (same j i) as [->|D]; [|now rewrite other by exact D].
    rewrite here. rewrite T in H0. inversion H0; subst; [|reflexivity].
    exfalso. exact (Free _ h eq_refl J).
Qed.

Definition unique s := forall h k i, tls s h = Some i -> tls s k = Some i -> h = k.
Definition safe s := valid s /\ unique s.

Lemma bind_valid s h x :
  safe s -> (forall i, x = Some i ->
    at_job (cpu s) i = Executing Pool /\ forall k, tls s k <> Some i) ->
  safe (bind s h x).
Proof.
  intros [[V [F T]] U] A. split; [split; [exact V|split; [exact F|]]|].
  - intros k i. cbn [bind tls cpu]. unfold store. destruct (h =? k).
    + intro X. exact (proj1 (A _ X)).
    + apply T.
  - intros j k i. cbn [bind tls]. unfold store.
    destruct (h =? j) eqn:J, (h =? k) eqn:K; intros B C.
    + apply Nat.eqb_eq in J,K. congruence.
    + exact (False_rect _ (proj2 (A _ B) k C)).
    + exact (False_rect _ (proj2 (A _ C) j B)).
    + exact (U _ _ _ B C).
Qed.

Lemma preserve s e u : safe s -> change s e u -> safe u.
Proof.
  intros [V U] M. destruct M as [s i e u T _ P|s i u h T Clear|s h i I|s a].
  - split; [exact (after_valid _ _ _ _ V T P)|exact U].
  - apply bind_valid.
    + split; [exact (after_valid _ _ _ _ V T ltac:(discriminate))|exact U].
    + intros j E. injection E as <-. cbn [after cpu tls]. inversion T; subst.
      inversion H0; subst. split; [apply here|].
      intros k A. pose proof (proj2 (proj2 V) _ _ A). congruence.
  - apply bind_valid; [now split|discriminate].
  - split; [now apply cancel_valid|exact U].
Qed.

(* Erasing requests and local detach steps recovers a SpawnPool trace. *)
Inductive run : world -> list (task * @event R) -> world -> Prop :=
| Stop s : run s [] s
| Go s e u es t : change s e u -> run u es t ->
    run s (match e with Some x => x::es | None => es end) t.

Theorem project s es u : run s es u -> trace ids 16 (cpu s) es (cpu u).
Proof.
  induction 1 as [s|s e u es t A T IH]; [constructor|].
  destruct A; try exact IH; eapply Next; eassumption.
Qed.

Theorem sound s es u : safe s -> run s es u -> safe u.
Proof. intros V T. induction T; eauto using preserve. Qed.

Theorem initial_safe : safe boot.
Proof.
  split; [split; [apply empty|split]|]; intros; try discriminate.
Qed.

Definition poll s h :=
  match tls s h with Some i => Some (flag s (block i)) | None => None end.

Theorem polling s h i :
  safe s -> tls s h = Some i ->
  at_job (cpu s) i = Executing Pool /\ poll s h = Some (requested s (home i)) /\
  forall k, tls s k = Some i -> h = k.
Proof.
  intros [[_ [F T]] U] I. pose proof (T _ _ I) as E. split; [exact E|].
  split; [|intro k; exact (U h k i I)].
  unfold poll. rewrite I,F; [reflexivity|unfold posted; now rewrite E].
Qed.

Theorem reset s i u :
  safe s -> change s (Some (i,Choose Pool)) u ->
  flag u (block i) = requested s (home i) /\
  forall h j, tls s h = Some j -> block j <> block i.
Proof.
  intros [[[_ [_ [L _]]] [_ T]] _] M. inversion M; subst. split.
  - cbn [after prepare flag]. unfold store. now rewrite Nat.eqb_refl.
  - intros h j B E. specialize (T _ _ B). inversion H1; subst. inversion H0; subst.
    assert (Li : live (at_job (cpu s) i)) by (rewrite <- H4; exact I).
    assert (J : live (at_job (cpu s) j)) by (rewrite T; exact I).
    pose proof (proj2 (L j J) i Li E). congruence.
Qed.

(* No guard on the requested bit. A helper can claim a job even if
   the scope was canceled before its submission. *)
Theorem claim_ready s i h :
  safe s -> at_job (cpu s) i = Queued Pool -> tls s h = None ->
  exists u, change s (Some (i,Claim Pool)) u /\ tls u h = Some i /\
    poll u h = Some (requested s (home i)).
Proof.
  intros S Q H. pose proof S as [[[_ [_ [L _]]] [F _]] _].
  assert (A : In i ids) by (apply (proj1 (L i ltac:(rewrite Q; exact I)))).
  set (u := update (cpu s) i (Claim Pool) (Executing Pool)).
  exists (bind (after s i (Claim Pool) u) h (Some i)).
  split; [apply Attach; [unfold u; apply Act; [exact A|rewrite Q; apply Start]|exact H]|].
  unfold poll. cbn [bind after tls flag prepare]. unfold store. rewrite Nat.eqb_refl.
  split; [reflexivity|]. rewrite F; [reflexivity|unfold posted; now rewrite Q].
Qed.

Theorem signal_exact s h i scope :
  safe s -> tls s h = Some i ->
  poll (cancel s scope) h = Some (requested s (home i) || affects scope (home i)).
Proof.
  intros V I. pose proof (preserve _ _ _ V (Signal s scope)) as U.
  exact (proj1 (proj2 (polling _ h i U I))).
Qed.

Corollary ancestor s h i scope :
  safe s -> tls s h = Some i -> In scope (home i :: parents (home i)) ->
  poll (cancel s scope) h = Some true.
Proof.
  intros V B I. rewrite (signal_exact _ _ _ _ V B). f_equal. apply orb_true_iff.
  right. apply existsb_exists. exists scope. split; [exact I|apply Nat.eqb_refl].
Qed.

Theorem isolated s h i scope :
  safe s -> tls s h = Some i -> ~ In scope (home i :: parents (home i)) ->
  poll (cancel s scope) h = poll s h.
Proof.
  intros V I N. rewrite (signal_exact _ _ _ _ V I), (proj1 (proj2 (polling _ _ _ V I))).
  unfold affects. destruct (existsb _ _) eqn:E; [|now rewrite orb_false_r].
  apply existsb_exists in E as (j & J & B). apply Nat.eqb_eq in B. congruence.
Qed.

Theorem monotone s es u i :
  safe s -> run s es u -> posted s i -> posted u i ->
  flag s (block i) = true -> flag u (block i) = true.
Proof.
  intros S T B A. pose proof (sound _ _ _ S T) as U.
  rewrite (proj1 (proj2 (proj1 S)) _ B), (proj1 (proj2 (proj1 U)) _ A).
  clear S B A U. induction T as [s|s e u es t C T IH]; [auto|].
  intro H. apply IH. destruct C; try exact H. cbn [cancel requested]. now rewrite H.
Qed.

(* The helper detaches before publishing. Read access cannot carry
   over to a later invocation reusing the same block. *)
Theorem detach_first s i v u :
  change s (Some (i,Publish v)) u -> forall h, tls s h <> Some i.
Proof. intros C h. inversion C; subst. eauto. Qed.

Theorem detach_publish s h i v :
  safe s -> tls s h = Some i ->
  exists d u, change s None d /\ tls d h = None /\
    change d (Some (i,Publish v)) u /\ at_job (cpu u) i = Durable Pool v.
Proof.
  intros S B. destruct (polling _ _ _ S B) as [P [_ Unique]].
  destruct S as [[[_ [_ [L _]]] _] _].
  assert (A : In i ids) by (apply (proj1 (L i ltac:(rewrite P; exact I)))).
  set (d := bind s h None).
  exists d, (after d i (Publish v) (update (cpu s) i (Publish v) (Durable Pool v))).
  split; [exact (Detach s h i B)|]. split.
  - unfold d,bind. cbn [tls]. unfold store. now rewrite Nat.eqb_refl.
  - split; [|apply here]. apply Advance; [|discriminate|].
    + apply Act; [exact A|]. cbn [d bind cpu]. rewrite P. apply Finish.
    + intros _ k _. cbn [d bind tls]. unfold store.
      destruct (h =? k) eqn:E; [discriminate|].
      apply Nat.eqb_neq in E. intro I. exact (E (Unique k I)).
Qed.

Theorem release_safe s i u :
  safe s -> change s (Some (i,Retire)) u ->
  (forall h, tls s h <> Some i /\ tls u h <> Some i) /\
  exists a v, at_job (cpu s) i = Durable a v /\
    at_job (cpu u) i = if detached i then Gone a v Detached else Held a v.
Proof.
  intros [[V [_ T]] _] C. inversion C; subst.
  destruct (retirement ids 16 _ _ _ V H1) as (a & v & B & _ & E).
  split; [|exists a,v; auto]. intros h. assert (K : tls s h <> Some i).
  { intro I. specialize (T _ _ I). congruence. }
  now split.
Qed.

Theorem cancellation_preserves_result s scope i a v :
  safe s -> at_job (cpu s) i = Durable a v ->
  exists u, change (cancel s scope) (Some (i,Retire)) u /\
    at_job (cpu u) i = if detached i then Gone a v Detached else Held a v.
Proof.
  intros [[[_ [_ [L _]]] _] _] D.
  assert (A : In i ids) by (apply (proj1 (L i ltac:(rewrite D; exact I)))).
  set (q := if detached i then Gone a v Detached else Held a v).
  exists (after (cancel s scope) i Retire (update (cpu s) i Retire q)).
  split; [|apply here]. apply Advance; try discriminate.
  apply Act; [exact A|]. cbn [cancel cpu]. rewrite D. apply Dispatch.
Qed.

Theorem lifetime s es u i :
  safe s -> run s es u -> posted s i -> ~ In Retire (log i es) ->
  active (cpu u) (home i) > 0 /\ live (at_job (cpu u) i) /\
  forall j, live (at_job (cpu u) j) -> block i = block j -> i = j.
Proof.
  intros [[V _] _] T P N. exact (pinned ids 16 distinct_ids _ _ _ i V (project _ _ _ T) P N).
Qed.

End Cancel.
