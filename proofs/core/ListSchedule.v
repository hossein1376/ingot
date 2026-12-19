(* Each point gets a statically computed list of names. Interpret those
   names in the actual predecessor's bindings, including at a join. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand ListRegisters.
Import ListNotations.
Open Scope nat_scope.

Definition prepare_views b r live :=
  option_map (fun c => (c,forget_dead r live)) (trim b r live).

Lemma prepare_sound {A} (l : vector A) b r live c s :
  ready l b r -> prepare_views b r live = Some (c,s) ->
  trimmed b r live c /\ s = forget_dead r live /\ ready l c s /\
  (forall h, stale b h -> stale c h).
Proof.
  intros V. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as S.
  destruct (trim_total b r live S) as (t & E & T).
  unfold prepare_views. rewrite E. intro H. injection H as <- <-.
  split; [exact T|]. split; [reflexivity|]. split; [exact (cleanup_ready T l V)|].
  intros h [I Old]. split; [now rewrite (same_receiver _ _ _ _ T)|].
  exact (proj2 (proj2 (releases_sound _ _ S (by_revocation _ _ _ _ T))) _ Old).
Qed.

Definition future_origin p pc b r u :=
  exists a h x, view_use p pc a /\ r a = Some h /\ held b h x /\
                 (tag x = u \/ In u (ancestors x)).

Theorem future_marks p pc b r u :
  tracked b r ->
  (mark (self_book b) (roots r (at_pc (live_views p) pc)) u = true <->
   u = 0 \/ future_origin p pc b r u).
Proof.
  intro T. rewrite mark_exact. split.
  - intros [Z|(x & X & I & D)]; [now left|]. apply root_exact in I as (a & h & L & E & J).
    destruct (T _ _ E) as (y & Id & N & Y & K).
    right. exists a,h,x. split; [now apply demand_exact|]. split; [exact E|].
    split; [unfold held; intuition congruence|exact D].
  - intros [Z|(a & h & x & L & E & (_ & _ & X & K) & D)]; [now left|].
    right. exists x. split; [exact X|]. split; [|exact D].
    apply root_exact. exists a,h. rewrite demand_exact. auto.
Qed.

(* The result holds before checking the operation at pc. In particular
   even a conflicting operation cannot get permission by dropping a
   live alias or one of its ancestors. *)
Theorem automatic_endings {A} (l : vector A) p pc b r :
  ready l b r ->
  exists c s,
    prepare_views b r (at_pc (live_views p) pc) = Some (c,s) /\
    releases (self_book b) (self_book c) /\ ready l c s /\
    (forall a, view_use p pc a -> s a = r a) /\
    (forall x, In x (loans (self_book c)) <->
        In x (loans (self_book b)) /\ (tag x = 0 \/ future_origin p pc b r (tag x))) /\
    (forall h x, held b h x -> ~ future_origin p pc b r (tag x) -> stale c h) /\
    (idle_receiver c = true <-> forall a, view_use p pc a -> r a = None).
Proof.
  intro V. pose proof (all_tracked _ _ _ V) as Tr.
  pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  destruct (trim_total b r (at_pc (live_views p) pc) B) as (c & E & T).
  exists c,(forget_dead r (at_pc (live_views p) pc)).
  split; [unfold prepare_views; now rewrite E|]. split; [exact (by_revocation _ _ _ _ T)|].
  split; [exact (cleanup_ready T l V)|]. split.
  - intros a F. apply demand_exact in F. unfold forget_dead. destruct (in_dec _ _ _); tauto.
  - split.
    + intro x. now rewrite (remaining_tags _ _ _ _ T), (future_marks _ _ _ _ _ Tr).
    + split.
      * intros h x X N. apply (trim_expires T h x B X).
        rewrite <- not_true_iff_false, (future_marks _ _ _ _ _ Tr).
        destruct X as (_ & K & _ & J). intuition congruence.
      * rewrite (owner_available T Tr). split; intros H a I; apply H; now apply demand_exact.
Qed.

Theorem future_suspends {A} (l : vector A) p pc b r c s a h x :
  ready l b r -> prepare_views b r (at_pc (live_views p) pc) = Some (c,s) ->
  view_use p pc a -> r a = Some h -> held b h x -> access (region x) = Exclusive ->
  (resolve c h = Some (Exclusive,projection_at b (tag x)) <->
   ~ exists d k y, view_use p pc d /\ r d = Some k /\ held b k y /\ In (tag x) (ancestors y)).
Proof.
  intros V P U E X M. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  destruct (prepare_sound _ _ _ _ _ _ V P) as [T _].
  apply demand_exact in U. rewrite (parent_resumption T a h x B U E X M).
  apply not_iff_compat. split.
  - intros (y & Y & I & D). apply root_exact in I as (d & k & J & F & K).
    destruct (all_tracked _ _ _ V _ _ F) as (z & Id & N & _).
    exists d,k,y. rewrite <- demand_exact. unfold held. intuition congruence.
  - intros (d & k & y & I & F & (_ & _ & Y & K) & D).
    exists y. split; [exact Y|]. split; [apply root_exact|exact D].
    exists d,k. rewrite demand_exact. auto.
Qed.

Theorem future_access {A} (l : vector A) p pc b r c s a h m q :
  ready l b r -> prepare_views b r (at_pc (live_views p) pc) = Some (c,s) ->
  view_use p pc a -> r a = Some h -> resolve b h = Some (m,q) ->
  s a = Some h /\ resolve c h = Some (m,q).
Proof.
  intros V P U E R. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  destruct (prepare_sound _ _ _ _ _ _ V P) as (T & -> & W & _).
  apply demand_exact in U. destruct (all_tracked _ _ _ V _ _ E) as [x X].
  destruct (live_alias T _ _ _ U E X) as (K & Y & Q). split; [exact K|].
  rewrite (held_resolve _ _ _ B X) in R.
  rewrite (held_resolve _ _ _ (book_ok _ _ (valid_tree _ _ _ W)) Y), Q.
  destruct (sharedb _) eqn:M; [exact R|].
  destruct (busy (self_book b) _) eqn:I; [discriminate|].
  assert (J : busy (self_book c) (tag x) = false).
  { apply idle_spec. intros y H. apply (remaining_tags _ _ _ _ T) in H.
    exact (proj1 (idle_spec _ _) I y (proj1 H)). }
  rewrite J. exact R.
Qed.

Theorem scheduled_owner {A X} (l : vector A) p pc b r c s (run : unit -> option X) y :
  ready l b r -> prepare_views b r (at_pc (live_views p) pc) = Some (c,s) ->
  (with_owner c run = Some y <->
    (forall a, view_use p pc a -> r a = None) /\ run tt = Some y).
Proof.
  intros V E. destruct (automatic_endings _ p pc _ _ V)
    as (d & t & P & _ & _ & _ & _ & _ & I).
  rewrite E in P. injection P as <- <-. rewrite <- I.
  unfold with_owner. destruct (idle_receiver c); intuition discriminate.
Qed.
