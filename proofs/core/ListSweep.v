(* Keep each demanded tag and its entire path to the owner. Compute
   the set once, before any revocations. Work is bounded by the number
   of active entries, independent of the lifetime issue counter. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow.
Import ListNotations.
Open Scope nat_scope.

Lemma path_prefix B x y :
  sound_book 0 1 B -> In x (loans B) -> In y (loans B) ->
  In (tag y) (ancestors x) -> incl (ancestors y) (ancestors x).
Proof.
  intros S X Y. remember (ancestors x) as path eqn:P.
  revert x X P. induction path as [|i path IH]; intros x X P D; [contradiction|].
  pose proof (connected _ _ _ S x X) as L. unfold linked in L. rewrite <- P in L.
  destruct L as (p & Hp & E & A & _). intros u U. right.
  destruct D as [Eq|D].
  - rewrite (unique_tag _ _ _ S _ _ Hp Y ltac:(congruence)) in A. now rewrite <- A.
  - exact (IH p Hp (eq_sym A) D u U).
Qed.

Definition demanded (ds : list principal) x := existsb (Nat.eqb (tag x)) ds.
Definition mark B ds u :=
  (u =? 0) || existsb (fun x => demanded ds x && ((tag x =? u) || below u x)) (loans B).

Theorem mark_exact B ds u :
  mark B ds u = true <->
  u = 0 \/ exists x, In x (loans B) /\ In (tag x) ds /\ (tag x = u \/ In u (ancestors x)).
Proof.
  unfold mark,demanded. rewrite orb_true_iff, Nat.eqb_eq, existsb_exists.
  apply or_iff_compat_l. assert (H : forall x, existsb (Nat.eqb (tag x)) ds = true <-> In (tag x) ds).
  { intro x. rewrite existsb_exists. split.
    - intros [y [I E]]. apply Nat.eqb_eq in E. now subst.
    - intro I. exists (tag x). now rewrite Nat.eqb_refl. }
  split; intros [x X]; exists x.
  - now rewrite andb_true_iff, orb_true_iff, below_spec, Nat.eqb_eq, H in X.
  - now rewrite andb_true_iff, orb_true_iff, below_spec, Nat.eqb_eq, H.
Qed.

Definition closed_marks B (keep : principal -> bool) :=
  keep 0 = true /\ forall x, In x (loans B) -> keep (tag x) = true ->
                         forall u, In u (ancestors x) -> keep u = true.

Lemma mark_closed B ds : sound_book 0 1 B -> closed_marks B (mark B ds).
Proof.
  intro S. split; [reflexivity|]. intros x X M u U. apply mark_exact in M. apply mark_exact.
  destruct M as [Z|(y & Y & I & D)].
  - pose proof (older _ _ _ S _ _ X U). lia.
  - right. exists y. split; [exact Y|]. split; [exact I|]. right.
    destruct D as [E|E].
    + now rewrite (unique_tag _ _ _ S _ _ Y X E).
    + exact (path_prefix _ _ _ S Y X E u U).
Qed.

Definition dead_tags B keep := map tag (filter (fun x => negb (keep (tag x))) (loans B)).
Definition newest_dead B keep := list_max (dead_tags B keep).

Lemma dead_tags_spec B keep u :
  In u (dead_tags B keep) <-> exists x, In x (loans B) /\ tag x = u /\ keep u = false.
Proof.
  unfold dead_tags. rewrite in_map_iff. split.
  - intros (x & <- & I). rewrite filter_In,negb_true_iff in I. exists x. tauto.
  - intros (x & X & <- & K). exists x. rewrite filter_In,negb_true_iff. auto.
Qed.

Lemma dead_bound B keep x :
  In x (loans B) -> keep (tag x) = false -> tag x <= newest_dead B keep.
Proof.
  intros X K. pose proof (proj1 (list_max_le (dead_tags B keep) _) (Nat.le_refl _)) as H.
  rewrite Forall_forall in H. apply H. apply dead_tags_spec. exists x. auto.
Qed.

Lemma max_member xs : list_max xs <> 0 -> In (list_max xs) xs.
Proof.
  induction xs as [|x xs IH]; [contradiction|].
  change (Nat.max x (list_max xs) <> 0 -> In (Nat.max x (list_max xs)) (x::xs)). cbn [In].
  destruct (Nat.le_ge_cases x (list_max xs)) as [L|L].
  - rewrite Nat.max_r by assumption. auto.
  - rewrite Nat.max_l by assumption. auto.
Qed.

Lemma revoke_shortens B u C : revoke B u = Some C -> length (loans C) < length (loans B).
Proof.
  intro R. destruct (revoke_inv _ _ _ R) as [_ [_ ->]].
  unfold revoke in R. destruct (get B u) as [p|] eqn:G; [|discriminate].
  apply get_some in G as [P <-]. cbn [loans remove_loan]. clear R.
  induction (loans B) as [|x xs IH]; [contradiction|]. cbn [filter].
  destruct P as [<-|I].
  - rewrite Nat.eqb_refl. cbn. apply Nat.lt_succ_r.
    apply filter_length_le.
  - specialize (IH I). destruct (negb _); cbn; lia.
Qed.

Lemma newest_leaf B keep :
  sound_book 0 1 B -> closed_marks B keep -> newest_dead B keep <> 0 ->
  keep (newest_dead B keep) = false /\ exists C, revoke B (newest_dead B keep) = Some C.
Proof.
  intros S [O Closed] N. pose proof (max_member _ N) as I.
  apply dead_tags_spec in I as (x & X & T & K). fold (newest_dead B keep) in T,K. split; [exact K|].
  assert (L : busy B (newest_dead B keep) = false).
  { apply idle_spec. intros y Y U. destruct (keep (tag y)) eqn:J.
    - rewrite (Closed y Y J _ U) in K. discriminate.
    - pose proof (older _ _ _ S _ _ Y U). pose proof (dead_bound _ _ _ Y J). lia. }
  unfold revoke. rewrite L,(proj2 (Nat.eqb_neq _ _) N),<- T,(get_exact _ _ _ _ S X).
  eexists. reflexivity.
Qed.

Inductive releases : book -> book -> Prop :=
| release_done B : releases B B
| release_next B C D u : revoke B u = Some C -> releases C D -> releases B D.

Fixpoint sweep fuel B keep :=
  let u := newest_dead B keep in
  if u =? 0 then Some B else
  match fuel with
  | 0 => None
  | S n => match revoke B u with Some C => sweep n C keep | None => None end
  end.

Theorem sweep_exact fuel B keep :
  sound_book 0 1 B -> closed_marks B keep -> length (loans B) <= fuel ->
  exists C, sweep fuel B keep = Some C /\ releases B C /\
    (forall x, In x (loans C) <-> In x (loans B) /\ keep (tag x) = true).
Proof.
  revert B. induction fuel as [|n IH]; intros B S K L.
  - destruct (loans B) eqn:E; [|cbn in L; lia].
    pose proof (has_owner _ _ _ S) as X. rewrite E in X. contradiction.
  - cbn [sweep]. destruct (newest_dead B keep =? 0) eqn:N.
    + apply Nat.eqb_eq in N. exists B. split; [reflexivity|]. split; [constructor|].
      intro x. split; [intro X; split; [exact X|]|tauto].
      destruct (keep (tag x)) eqn:F; [reflexivity|].
      pose proof (dead_bound _ _ _ X F) as H. assert (tag x = 0) by lia.
      rewrite H0,(proj1 K) in F. discriminate.
    + apply Nat.eqb_neq in N. destruct (newest_leaf _ _ S K N) as (F & C & E). rewrite E.
      assert (J : closed_marks C keep).
      { split; [exact (proj1 K)|]. intros x X. destruct (revoke_inv _ _ _ E) as [_ [_ ->]].
        apply remains in X. exact (proj2 K x (proj1 X)). }
      pose proof (revoke_shortens _ _ _ E).
      destruct (IH C (revoke_sound _ _ _ _ _ S E) J ltac:(lia)) as (D & R & T & M).
      exists D. split; [exact R|]. split; [eapply release_next; eassumption|].
      intro x. rewrite M. destruct (revoke_inv _ _ _ E) as [_ [_ ->]]. rewrite remains.
      intuition congruence.
Qed.

Lemma releases_sound B C :
  sound_book 0 1 B -> releases B C ->
  sound_book 0 1 C /\ next_loan C = next_loan B /\
  (forall u, expired B u -> expired C u).
Proof.
  intros S H. induction H as [B|B C D u R Tail IH]; [auto|].
  destruct (IH (revoke_sound _ _ _ _ _ S R)) as (V & E & K).
  split; [exact V|]. split.
  - rewrite E. destruct (revoke_inv _ _ _ R) as [_ [_ ->]]. reflexivity.
  - intros p Old. apply K. exact (revoke_keeps_expired _ _ _ _ Old R).
Qed.
