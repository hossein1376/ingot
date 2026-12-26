(* Completion arms project the per-arm completion field onto the
   ChannelSelect key array. A channel key never occupies this field.
   Peers summarize any other arm's readiness in this round. *)
From Stdlib Require Import List Arith Lia Permutation.
Require ChannelSelect Scheduler.
Import ListNotations.

Inductive arm := Completion (target : nat) | Peer (ready : bool).
Definition key a := match a with Completion t => Some t | Peer _ => None end.
Definition poll w a :=
  match a with
  | Completion t => if in_dec Nat.eq_dec t (Scheduler.finished w) then true else false
  | Peer ready => ready
  end.

(* No other task runs between polls or before publishing a missed round.
   A winner discards the accumulated keys. An else arm never parks. *)
Fixpoint attempt w order keys : option (list (option nat)) :=
  match order with
  | [] => Some keys
  | a::rest => if poll w a then None else attempt w rest (key a::keys)
  end.

Definition register w order (has_else : bool) :=
  if has_else then None else
  match attempt w order [] with
  | None => None
  | Some ks => Some (ChannelSelect.Cx ks None)
  end.
Definition matches t (x : ChannelSelect.waiter) :=
  ChannelSelect.matches (snd x) (ChannelSelect.Read t).
Definition watches t (x : ChannelSelect.waiter) :=
  In (Some t) (ChannelSelect.keys (snd x)).
Definition clear t w := forall x, In x (Scheduler.waiting w) -> ~ watches t x.

Lemma exact_match t x : matches t x = true <-> watches t x.
Proof.
  unfold matches, ChannelSelect.matches, watches. rewrite existsb_exists. split.
  - intros ([i|] & I & B); [apply Nat.eqb_eq in B; now subst|discriminate].
  - intro I. exists (Some t). split; [exact I|apply Nat.eqb_refl].
Qed.

Lemma all_missed w order ks out :
  attempt w order ks = Some out ->
  out = rev (map key order) ++ ks /\ forall a, In a order -> poll w a = false.
Proof.
  revert ks. induction order as [|a rest IH]; intros ks H; cbn [attempt] in H.
  - injection H as <-. split; [reflexivity|contradiction].
  - destruct (poll w a) eqn:P; [discriminate|].
    destruct (IH _ H) as [-> M]. split.
    + cbn [rev map]. now rewrite <- app_assoc.
    + intros b [<-|I]; [exact P|now apply M].
Qed.

Theorem pending_round w order :
  (forall a, In a order -> poll w a = false) ->
  register w order false = Some (ChannelSelect.Cx (rev (map key order)) None).
Proof.
  intro H. assert (A : forall ks, attempt w order ks = Some (rev (map key order) ++ ks)).
  { induction order as [|a order IH]; intro ks; [reflexivity|].
    cbn [attempt map rev]. rewrite H by now left. rewrite <- app_assoc.
    apply IH. intros b I. apply H. now right. }
  unfold register. now rewrite A, app_nil_r.
Qed.

Theorem publication w arms order e c p t :
  Permutation arms order -> register w order e = Some c ->
  (watches t (p,c) <-> In (Completion t) arms) /\
  (watches t (p,c) -> ~ In t (Scheduler.finished w)).
Proof.
  intros P H. unfold register in H. destruct e; [discriminate|].
  destruct (attempt w order []) as [ks|] eqn:A; [|discriminate]. injection H as <-.
  destruct (all_missed _ _ _ _ A) as [-> M]. unfold watches. cbn [snd ChannelSelect.keys].
  rewrite app_nil_r, <- in_rev, in_map_iff.
  assert (F : forall a, key a = Some t -> a = Completion t) by (intros []; cbn; congruence).
  split.
  - split.
    + intros (a & E & I). apply F in E. subst a. exact (Permutation_in _ (Permutation_sym P) I).
    + intro I. exists (Completion t). split; [reflexivity|exact (Permutation_in _ P I)].
  - intros (a & E & I). apply F in E. subst a. specialize (M _ I).
    cbn [poll] in M. destruct (in_dec _ _ _); congruence.
Qed.

Theorem no_registration w order e :
  (e = true \/ exists a, In a order /\ poll w a = true) -> register w order e = None.
Proof.
  intros [->|(a & I & P)]; [reflexivity|]. unfold register. destruct e; [reflexivity|].
  destruct (attempt w order []) as [out|] eqn:H; [|reflexivity].
  rewrite (proj2 (all_missed _ _ _ _ H) _ I) in P. discriminate.
Qed.

(* Retained handles name records outside the free list. A pending
   completion key must additionally name an unfinished task. *)
Definition retained t w := In t (Scheduler.records w) /\ ~ In t (Scheduler.free w).
Definition pending t w := In t (Scheduler.records w) /\ ~ In t (Scheduler.retired w).
Definition borrowed arms w := forall t, In (Completion t) arms -> retained t w.
Definition valid root w := Scheduler.reachable root w /\
  forall x t, In x (Scheduler.waiting w) -> watches t x -> pending t w.

(* Background includes arbitrary notifications (including cancellation),
   release and reuse. Only Finish may add a retired record, and only
   a checked park may add a waiter. Non-completion waits have no keys. *)
Inductive step : Scheduler.worker -> Scheduler.worker -> Prop :=
| Background w u :
    Scheduler.step w u ->
    incl (Scheduler.waiting u) (Scheduler.waiting w) ->
    incl (Scheduler.retired u) (Scheduler.retired w) ->
    step w u
| Park p q wait d f arms order c :
    let w := Scheduler.At (Some p) q wait d f in
    borrowed arms w -> Permutation arms order -> register w order false = Some c ->
    step w (Scheduler.At None q (wait ++ [(p,c)]) d f)
| Finish t q wait d f out :
    Scheduler.wake_order q (map fst (ChannelSelect.ready (matches t) wait)) out ->
    step (Scheduler.At (Some t) q wait d f)
      (Scheduler.At None out (ChannelSelect.remain (matches t) wait) (t::d) f).

Lemma records_grow w u :
  Scheduler.step w u -> incl (Scheduler.records w) (Scheduler.records u).
Proof.
  intros A t I. destruct (Scheduler.accounting _ _ A) as [P|(x & _ & P)].
  - exact (Permutation_in _ P I).
  - apply (Permutation_in _ P). now right.
Qed.

Lemma carry t w u :
  Scheduler.step w u -> incl (Scheduler.retired u) (Scheduler.retired w) ->
  pending t w -> pending t u.
Proof.
  intros A S [I N]. split; [exact (records_grow _ _ A _ I)|]. intro R. apply N, S, R.
Qed.

Lemma preserves root w u : valid root w -> step w u -> valid root u.
Proof.
  intros [R Safe] T. destruct T as [w u A W D|p q wait d f arms order c w B P H|t q wait d f out O].
  - split; [eapply Scheduler.Next; eauto|]. intros x t I K.
    exact (carry _ _ _ A D (Safe _ _ (W _ I) K)).
  - pose proof (Scheduler.Park p q wait d f c) as A.
    split; [eapply Scheduler.Next; eauto|]. intros x t I K.
    eapply carry; [exact A|apply incl_refl|].
    apply in_app_iff in I as [I|[<-|[]]]; [exact (Safe _ _ I K)|].
    destruct (publication _ _ _ _ _ p t P H) as [Keys Unfinished].
    destruct (B _ (proj1 Keys K)) as [Live Held].
    split; [exact Live|]. unfold Scheduler.retired. rewrite in_app_iff. intuition.
  - pose proof (Scheduler.Finish t q wait d f) as A.
    pose proof (Scheduler.Notify None q wait (t::d) f (matches t) out O) as N.
    split; [eapply Scheduler.Next; [eapply Scheduler.Next; eauto|exact N]|].
    intros x i I K. apply filter_In in I as [I M]. destruct (Safe _ _ I K) as [L Held].
    split; [apply (records_grow _ _ N), (records_grow _ _ A), L|].
    assert (D : i <> t).
    { intros ->. apply exact_match in K. rewrite K in M. discriminate. }
    change (~ In i (t::d ++ f)). change (~ In i (d ++ f)) in Held. cbn [In]. intuition.
Qed.

Inductive reachable root : Scheduler.worker -> Prop :=
| Boot : reachable root (Scheduler.initial root)
| Next w u : reachable root w -> step w u -> reachable root u.

Theorem safe root w : reachable root w -> valid root w.
Proof.
  intro H. induction H; [split; [constructor|intros x t []]|eauto using preserves].
Qed.

Theorem retired_clear root w t :
  valid root w -> In t (Scheduler.retired w) -> clear t w.
Proof. intros [_ V] R x I K. exact (proj2 (V _ _ I K) R). Qed.

(* A parked operation has a live observer as well as a live target. *)
Theorem live_wait root w p c t :
  valid root w -> In (p,c) (Scheduler.waiting w) -> watches t (p,c) ->
  pending p w /\ pending t w.
Proof.
  intros [R V] I H. split; [|exact (V _ _ I H)].
  assert (Q : In p (Scheduler.queued w)).
  { apply in_or_app. right. apply in_map_iff. exists (p,c). auto. }
  split.
  - apply in_or_app. right. apply in_or_app. now left.
  - intro D. apply (proj2 (proj2 (Scheduler.exclusive _ _ R)) p D), in_or_app. now right.
Qed.

(* One task may be waiting on several records or have duplicate arms.
   A wake removes the whole set and enqueues this task just once. *)
Theorem wake_once root p q wait d f test out x :
  Scheduler.reachable root (Scheduler.At p q wait d f) ->
  Scheduler.wake_order q (map fst (ChannelSelect.ready test wait)) out ->
  In x wait -> test x = true ->
  count_occ Nat.eq_dec out (fst x) = 1 /\
  forall next, ChannelSelect.absent (fst x)
    (ChannelSelect.ready next (ChannelSelect.remain test wait)).
Proof.
  intros R O I K.
  pose proof (Scheduler.Next _ _ _ R (Scheduler.Notify _ _ _ _ _ _ _ O)) as U.
  pose proof (proj1 (Scheduler.exclusive _ _ U)) as D.
  apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x:=fst x) in D.
  unfold Scheduler.queued in D. rewrite count_occ_app in D.
  cbn [Scheduler.runnable Scheduler.waiting] in D.
  assert (A : In (fst x) out).
  { apply (Permutation_in _ (Scheduler.wake_permutation _ _ _ O)), in_or_app.
    right. apply in_map. apply filter_In. auto. }
  apply (proj1 (count_occ_In Nat.eq_dec _ _)) in A.
  split; [lia|]. intro next. apply ChannelSelect.filtered.
  apply (proj2 (count_occ_not_In Nat.eq_dec _ _)). lia.
Qed.

Theorem completed root t q wait d f out :
  valid root (Scheduler.At (Some t) q wait d f) ->
  Scheduler.wake_order q (map fst (ChannelSelect.ready (matches t) wait)) out ->
  let u := Scheduler.At None out (ChannelSelect.remain (matches t) wait) (t::d) f in
  valid root u /\ clear t u /\ poll u (Completion t) = true /\
  forall x, In x wait -> watches t x -> count_occ Nat.eq_dec out (fst x) = 1.
Proof.
  intros V O u. pose proof (preserves _ _ _ V (Finish _ _ _ _ _ _ O)) as U.
  split; [exact U|]. split; [apply (retired_clear _ _ t U); now left|]. split.
  - unfold poll. destruct (in_dec _ _ _) as [|N]; [reflexivity|exfalso; apply N; now left].
  - intros x I K. apply exact_match in K.
    exact (proj1 (wake_once _ _ _ _ _ _ _ _ _ (proj1 V) O I K)).
Qed.

Theorem reuse_clear root p q wait d a t b :
  let w := Scheduler.At (Some p) q wait d (a ++ t::b) in
  let u := Scheduler.At (Some p) (q ++ [t]) wait d (a ++ b) in
  valid root w -> step w u /\ clear t u /\ poll u (Completion t) = false.
Proof.
  intros w u V. assert (Free : In t (Scheduler.free w)) by apply in_elt.
  split.
  - apply Background; [apply Scheduler.Reuse|apply incl_refl|].
    unfold Scheduler.retired. cbn [w u Scheduler.finished Scheduler.free].
    intros i I. rewrite !in_app_iff in *. cbn [In]. tauto.
  - split.
    + apply (retired_clear _ _ t V), in_or_app. now right.
    + unfold poll. destruct (in_dec _ _ _) as [I|]; [|reflexivity].
      exfalso. pose proof (Scheduler.unique _ _ (proj1 V)) as U.
      apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x:=t) in U.
      unfold Scheduler.records, Scheduler.retired in U. rewrite !count_occ_app in U.
      apply (proj1 (count_occ_In Nat.eq_dec _ _)) in I,Free.
      change (0 < count_occ Nat.eq_dec (Scheduler.finished w) t) in I. lia.
Qed.

(* The shared operation borrows a linear handle. A loan lasts through
   wake and re-poll until the operation is dropped. Publication can
   happen with outstanding loans. Only a join with none moves a result. *)
Section Handle.
Variable R : Type.
Inductive slot := Running | Stored (v : R) | Consumed.

Inductive history : slot -> nat -> list R -> list R -> Prop :=
| Start : history Running 0 [] []
| Prepare s n written moved :
    history s n written moved -> s <> Consumed -> history s (S n) written moved
| Drop s n written moved :
    history s (S n) written moved -> history s n written moved
| Publish v n written moved :
    history Running n written moved -> history (Stored v) n (v::written) moved
| Join v written moved :
    history (Stored v) 0 written moved -> history Consumed 0 written (v::moved).

Theorem conservation s n written moved :
  history s n written moved ->
  match s with
  | Running => written = [] /\ moved = []
  | Stored v => written = [v] /\ moved = []
  | Consumed => n = 0 /\ exists v, written = [v] /\ moved = [v]
  end.
Proof.
  induction 1; [auto|destruct s; auto; contradiction|destruct s; auto; intuition discriminate| |].
  - destruct IHhistory as [-> ->]. auto.
  - destruct IHhistory as [-> ->]. eauto.
Qed.

Definition represents t w s :=
  match s with
  | Running => pending t w
  | Stored _ => In t (Scheduler.finished w)
  | Consumed => In t (Scheduler.free w)
  end.

(* The wait observes just the completion bit and produces unit.
   The poll receives no pointer to the value. *)
Definition observe t w (s : slot) :=
  (if poll w (Completion t) then Some tt else None, s).

Theorem borrowed_poll root t w s n written moved :
  valid root w -> represents t w s -> history s (S n) written moved ->
  retained t w /\ moved = [] /\
  observe t w s = (match s with Stored _ => Some tt | _ => None end, s) /\
  history s n written moved.
Proof.
  intros [A _] B H. pose proof (conservation _ _ _ _ H) as C.
  split.
  - destruct s; cbn [represents] in B.
    + destruct B as [I N]. split; [exact I|]. intro F. apply N, in_or_app. now right.
    + split.
      * apply in_or_app. right. apply in_or_app. right. apply in_or_app. now left.
      * intro F. pose proof (Scheduler.unique _ _ A) as U.
        apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x:=t) in U.
        unfold Scheduler.records, Scheduler.retired in U. rewrite !count_occ_app in U.
        apply (proj1 (count_occ_In Nat.eq_dec _ _)) in B,F. lia.
    + destruct C as [E _]. discriminate.
  - split; [destruct s; intuition discriminate|]. split; [|now apply Drop].
    unfold observe, poll. destruct s; cbn [represents] in B.
    + destruct (in_dec _ _ _) as [I|]; [|reflexivity].
      exfalso. apply (proj2 B), in_or_app. now left.
    + destruct (in_dec _ _ _); [reflexivity|contradiction].
    + destruct C as [E _]. discriminate.
Qed.

(* A ready peer, another completion or else can end the selection.
   Dropping this arm is safe even when it never got a turn to poll. *)
Theorem select_return root w p t order e s n written moved :
  valid root w -> Scheduler.current w = Some p ->
  In (Completion t) order -> represents t w s -> history s (S n) written moved ->
  (e = true \/ exists a, In a order /\ poll w a = true) ->
  register w order e = None /\ retained t w /\ moved = [] /\
  history s n written moved /\
  forall test, ChannelSelect.absent p (ChannelSelect.ready test (Scheduler.waiting w)).
Proof.
  intros V C _ B H End. destruct (borrowed_poll _ _ _ _ _ _ _ V B H) as [L [M [_ D]]].
  split; [now apply no_registration|]. split; [exact L|]. split; [exact M|]. split; [exact D|].
  intro test. apply ChannelSelect.filtered. intro I.
  apply (proj1 (proj2 (Scheduler.exclusive _ _ (proj1 V))) p C), in_or_app. now right.
Qed.

(* Publishing a result and notifying completion preserves every
   outstanding borrow. Even a subsequent losing poll leaves it intact. *)
Theorem publish_result root t q wait d f out v n written moved :
  valid root (Scheduler.At (Some t) q wait d f) ->
  history Running (S n) written moved ->
  Scheduler.wake_order q (map fst (ChannelSelect.ready (matches t) wait)) out ->
  let u := Scheduler.At None out (ChannelSelect.remain (matches t) wait) (t::d) f in
  represents t u (Stored v) /\ clear t u /\
  history (Stored v) (S n) [v] [] /\ observe t u (Stored v) = (Some tt, Stored v).
Proof.
  intros V H O u. destruct (completed _ _ _ _ _ _ _ V O) as [U [C [P _]]].
  destruct (conservation _ _ _ _ H) as [-> ->].
  split; [now left|]. split; [exact C|]. split; [now apply Publish|].
  unfold observe, u. now rewrite P.
Qed.

Theorem join_release root t p q wait a b f v written moved :
  let w := Scheduler.At p q wait (a ++ t::b) f in
  let u := Scheduler.At p q wait (a ++ b) (t::f) in
  valid root w -> history (Stored v) 0 written moved ->
  step w u /\ valid root u /\ clear t u /\ represents t u Consumed /\
  history Consumed 0 written [v] /\ written = [v] /\ moved = [].
Proof.
  intros w u V H. assert (A : step w u).
  { apply Background; [apply Scheduler.Release|apply incl_refl|].
    unfold Scheduler.retired. cbn [u w Scheduler.finished Scheduler.free].
    intros i I. rewrite !in_app_iff in *. cbn [In] in *. rewrite ?in_app_iff. tauto. }
  pose proof (preserves _ _ _ V A) as U. split; [exact A|]. split; [exact U|].
  split; [apply (retired_clear _ _ _ U), in_or_app; right; now left|].
  destruct (conservation _ _ _ _ H) as [-> ->].
  split; [now left|]. split; [now apply Join|auto].
Qed.
End Handle.
