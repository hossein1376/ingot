(* Single worker. IDs denote record addresses, so reuse must remove the
   old free-list entry. A waiting task has one record for its whole set. *)
From Stdlib Require Import List Arith Lia Permutation.
Require ChannelSelect.
Import ListNotations.

Record worker := At {
  current : option nat;
  runnable : list nat;
  waiting : list ChannelSelect.waiter;
  finished : list nat;
  free : list nat
}.
Definition initial root := At (Some root) [] [] [] [].
Definition active s := match current s with None => [] | Some x => [x] end.
Definition queued s := runnable s ++ map fst (waiting s).
Definition retired s := finished s ++ free s.
Definition records s := active s ++ queued s ++ retired s.

(* Unlink a selected record, leaving both sides of the queue in order.
   The caller may restrict the offset to any nonempty prefix. *)
Definition pick i (q : list nat) :=
  match skipn i q with
  | [] => None
  | x::post => Some (x,firstn i q ++ post)
  end.

Theorem pick_exact q i :
  i < length q ->
  exists pre x post, length pre = i /\ q = pre ++ x::post /\
    pick i q = Some (x,pre ++ post).
Proof.
  intro B. pose proof (firstn_skipn i q) as E. unfold pick.
  destruct (skipn i q) as [|x post] eqn:H.
  - apply (f_equal (@length nat)) in H. rewrite length_skipn in H. cbn in H. lia.
  - exists (firstn i q),x,post. rewrite length_firstn. split; [lia|auto].
Qed.

Lemma picked i q x rest :
  pick i q = Some (x,rest) -> Permutation q (x::rest).
Proof.
  pose proof (firstn_skipn i q) as E. unfold pick.
  destruct (skipn i q) as [|y post]; [discriminate|].
  injection 1 as <- <-. symmetry. rewrite <- E at 2. apply Permutation_middle.
Qed.

Lemma partition_waiters test w :
  Permutation (map fst w)
    (map fst (ChannelSelect.ready test w) ++ map fst (ChannelSelect.remain test w)).
Proof.
  unfold ChannelSelect.ready, ChannelSelect.remain.
  induction w as [|a w IH]; [reflexivity|]. cbn [filter map]. destruct (test a).
  - now apply perm_skip.
  - etransitivity; [apply perm_skip; exact IH|]. apply Permutation_middle.
Qed.

(* In the unseeded worker a waking root can go to the front.
   All other wakeups append to the runnable queue. *)
Inductive wake_order (q : list nat) : list nat -> list nat -> Prop :=
| Append xs : wake_order q xs (q ++ xs)
| Priority pre root post :
    wake_order q (pre ++ root::post) (root :: q ++ pre ++ post).

Lemma wake_permutation q xs out :
  wake_order q xs out -> Permutation (q ++ xs) out.
Proof.
  intro H. destruct H; [reflexivity|]. symmetry. rewrite !app_assoc. apply Permutation_middle.
Qed.

(* A seeded spawn enqueues the child, then may requeue its parent.
   A root resuming on the dispatcher stack is also a runnable choice.
   Picking the root returns on that stack instead of switching to it. *)
Inductive step : worker -> worker -> Prop :=
| Spawn p q w d f x :
    ~ In x (records (At (Some p) q w d f)) ->
    step (At (Some p) q w d f) (At (Some p) (q ++ [x]) w d f)
| Reuse p q w d pre x post :
    step (At (Some p) q w d (pre ++ x::post))
         (At (Some p) (q ++ [x]) w d (pre ++ post))
| Requeue p q w d f :
    step (At (Some p) q w d f) (At None (q ++ [p]) w d f)
| Dispatch i q w d f x rest :
    pick i q = Some (x,rest) ->
    step (At None q w d f) (At (Some x) rest w d f)
| Park p q w d f c :
    step (At (Some p) q w d f) (At None q (w ++ [(p,c)]) d f)
| Notify p q w d f test out :
    wake_order q (map fst (ChannelSelect.ready test w)) out ->
    step (At p q w d f) (At p out (ChannelSelect.remain test w) d f)
| Finish p q w d f :
    step (At (Some p) q w d f) (At None q w (p::d) f)
| Release p q w pre x post f :
    step (At p q w (pre ++ x::post) f) (At p q w (pre ++ post) (x::f)).

(* Every transition accounts for precisely the old records, with one
   possible addition for a previously unissued block. *)
Theorem accounting s t :
  step s t -> Permutation (records s) (records t) \/
    exists x, ~ In x (records s) /\ Permutation (x::records s) (records t).
Proof.
  intro S. destruct S; [right; exists x; split; [assumption|]|left..];
    unfold records, active, queued, retired; cbn [current runnable waiting finished free app].
  - etransitivity; [apply perm_swap|]. apply perm_skip.
    rewrite <- !app_assoc. apply Permutation_middle.
  - rewrite <- !app_assoc. apply perm_skip, Permutation_app_head.
    rewrite !app_assoc. symmetry. apply Permutation_middle.
  - cbn [app]. rewrite <- !app_assoc. apply Permutation_middle.
  - rewrite <- !app_assoc. exact (Permutation_app_tail _ (picked _ _ _ _ H)).
  - rewrite map_app, !app_assoc. exact (Permutation_app_tail f
      (Permutation_app_tail d (Permutation_cons_append (q ++ map fst w) p))).
  - apply Permutation_app_head, Permutation_app_tail.
    etransitivity; [apply Permutation_app_head, partition_waiters|].
    rewrite app_assoc. apply Permutation_app_tail. exact (wake_permutation _ _ _ H).
  - cbn [app]. apply Permutation_middle.
  - apply Permutation_app_head, Permutation_app_head. rewrite <- !app_assoc.
    apply Permutation_app_head, Permutation_middle.
Qed.

Inductive reachable root : worker -> Prop :=
| Boot : reachable root (initial root)
| Next s t : reachable root s -> step s t -> reachable root t.

Theorem unique root s : reachable root s -> NoDup (records s).
Proof.
  intro H. induction H.
  - repeat constructor. auto.
  - destruct (accounting _ _ H0) as [P|(x & Fresh & P)].
    + exact (Permutation_NoDup P IHreachable).
    + apply (Permutation_NoDup P). now constructor.
Qed.

(* Both intrusive queues share the same link. Neither can hold the
   running record, and a retired record cannot run or remain queued. *)
Theorem exclusive root s :
  reachable root s ->
  NoDup (queued s) /\
  (forall x, current s = Some x -> ~ In x (queued s)) /\
  (forall x, In x (retired s) -> ~ In x (active s ++ queued s)).
Proof.
  intro H. pose proof (proj1 (NoDup_count_occ Nat.eq_dec _) (unique _ _ H)) as U.
  unfold records in U. split.
  - apply (proj2 (NoDup_count_occ Nat.eq_dec _)). intro x.
    specialize (U x). rewrite !count_occ_app in U. lia.
  - split.
    + intros x C. apply (proj2 (count_occ_not_In Nat.eq_dec _ _)).
      specialize (U x). unfold active in U. rewrite C, !count_occ_app in U.
      rewrite count_occ_cons_eq in U by reflexivity. lia.
    + intros x D. apply (proj2 (count_occ_not_In Nat.eq_dec _ _)).
      apply (proj1 (count_occ_In Nat.eq_dec _ _)) in D.
      specialize (U x). rewrite app_assoc, count_occ_app in U. lia.
Qed.

(* Explicit yield samples among the peers before the appended tail.
   No wake intervenes between requeue and this dispatch. If there is
   no peer, yield leaves the worker unchanged. *)
Theorem yield_peer root p q w d f i :
  reachable root (At (Some p) q w d f) -> i < length q ->
  exists pre x post, length pre = i /\ q = pre ++ x::post /\ x <> p /\
    pick i (q ++ [p]) = Some (x,(pre ++ post) ++ [p]) /\
    reachable root (At (Some x) ((pre ++ post) ++ [p]) w d f).
Proof.
  intros H B. destruct (pick_exact q i B) as (pre & x & post & N & E & R).
  assert (P : pick i (q ++ [p]) = Some (x,(pre ++ post) ++ [p])).
  { unfold pick in R |- *. rewrite skipn_app, firstn_app.
    replace (i - length q) with 0 by lia. cbn [firstn skipn]. rewrite app_nil_r.
    destruct (skipn i q) as [|y ys]; [discriminate|]. injection R as <- <-.
    cbn [app]. now rewrite app_assoc. }
  exists pre,x,post. split; [exact N|]. split; [exact E|]. split.
  - intro Same. subst x. apply (proj1 (proj2 (exclusive _ _ H)) p eq_refl).
    unfold queued. apply in_or_app. left. cbn [runnable]. rewrite E. apply in_elt.
  - split; [exact P|]. eapply Next; [eapply Next; [exact H|apply Requeue]|].
    exact (Dispatch _ _ _ _ _ _ _ P).
Qed.

Theorem reuse_once root p q w d pre x post :
  reachable root (At (Some p) q w d (pre ++ x::post)) ->
  ~ In x (p::q ++ map fst w) /\
  count_occ Nat.eq_dec (records (At (Some p) (q ++ [x]) w d (pre ++ post))) x = 1.
Proof.
  intro H. split.
  - apply (proj2 (proj2 (exclusive _ _ H)) x). unfold retired.
    apply in_or_app. right. apply in_elt.
  - pose proof (Next _ _ _ H (Reuse _ _ _ _ _ _ _)) as R.
    apply (proj1 (NoDup_count_occ' Nat.eq_dec _) (unique _ _ R)).
    unfold records, queued. apply in_or_app. right. apply in_or_app. left.
    apply in_or_app. left. apply in_or_app. right. now left.
Qed.
