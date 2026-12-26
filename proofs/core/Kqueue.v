(* One cooperative dispatcher. A task number is reusable storage.
   Tickets are a view of the .io waiters' live stack records. Only the
   generation, never a task number or ticket address, crosses kqueue. *)
From Stdlib Require Import List Arith ZArith Lia Permutation.
Require ChannelSelect Scheduler.
Import ListNotations.

Definition key := (nat * bool)%type.  (* descriptor and read/write filter *)
Record ticket := Watch { target : key; token : Z }.
Definition table := nat -> option ticket.
Record state := Loop { cpu : Scheduler.worker; high : Z; live : table }.
Definition max_token := (2^64-1)%Z.
Definition sleepers w := map fst (Scheduler.waiting w).
Definition put (m : table) p x : table :=
  fun q => if Nat.eqb q p then x else m q.

Definition owns s p r := live s p = Some r.
Definition absent s t := forall p r, owns s p r -> token r <> t.
Definition taken s k := exists p r, owns s p r /\ target r = k.
Definition distinct r u := token r <> token u /\ target r <> target u.

Record valid root s : Prop := {
  scheduler : Scheduler.reachable root (cpu s);
  bounded : (0 <= high s <= max_token)%Z;
  parked : forall p r, owns s p r ->
    In p (sleepers (cpu s)) /\ (0 < token r <= high s)%Z;
  separate : forall p q r u, owns s p r -> owns s q u -> p <> q -> distinct r u
}.

Inductive cause := Event (t : Z) | Cancel (task : nat) | Failure (task : nat).
Definition matches c p r :=
  match c with Event t => token r = t | Cancel x | Failure x => p = x end.
Definition select p (w : ChannelSelect.waiter) := fst w =? p.

(* EV_ONESHOT delivery or EV_DELETE on cancellation. The dispatcher
   retires the ticket and moves the record without an intervening switch.
   Cancellation of a group may perform several such moves. *)
Inductive wake c : state -> state -> Prop :=
| Hit a q w d f h m p r out :
    m p = Some r -> matches c p r ->
    Scheduler.wake_order q (map fst (ChannelSelect.ready (select p) w)) out ->
    wake c (Loop (Scheduler.At a q w d f) h m)
      (Loop (Scheduler.At a out (ChannelSelect.remain (select p) w) d f) h
            (put m p None))
| Miss s :
    (forall p r, owns s p r -> ~ matches c p r) -> wake c s s.

(* Only .io transitions remove .io waiters. Other scheduler steps
   include completion, record recycling and non-I/O notifications. *)
Inductive step : state -> state -> Prop :=
| Other s w :
    Scheduler.step (cpu s) w ->
    (forall p r, owns s p r -> In p (sleepers w)) ->
    step s (Loop w (high s) (live s))
| Reject w h m :
    (h < max_token)%Z ->
    step (Loop w h m) (Loop w (h+1)%Z m)
| Park p q w d f h m k :
    (h < max_token)%Z ->
    ~ taken (Loop (Scheduler.At (Some p) q w d f) h m) k ->
    step (Loop (Scheduler.At (Some p) q w d f) h m)
      (Loop (Scheduler.At None q (w ++ [(p,ChannelSelect.fresh)]) d f)
            (h+1)%Z (put m p (Some (Watch k (h+1)%Z))))
| Poll c s u : wake c s u -> step s u.

Inductive trace : state -> state -> Prop :=
| Stay s : trace s s
| Next s u v : trace s u -> step u v -> trace s v.

Definition boot root := Loop (Scheduler.initial root) 0 (fun _ => None).

Lemma put_here m p x : put m p x p = x.
Proof. unfold put. now rewrite Nat.eqb_refl. Qed.

Lemma put_other m p x q : q <> p -> put m p x q = m q.
Proof. intro H. unfold put. now rewrite (proj2 (Nat.eqb_neq q p) H). Qed.

Lemma remains p q w :
  In q (map fst w) -> q <> p ->
  In q (map fst (ChannelSelect.remain (select p) w)).
Proof.
  intros W D. apply in_map_iff in W as [a [E A]]. apply in_map_iff.
  exists a. split; [exact E|]. apply filter_In. split; [exact A|].
  unfold select. now rewrite E, (proj2 (Nat.eqb_neq q p) D).
Qed.

Lemma drop m p q r : put m p None q = Some r -> q <> p /\ m q = Some r.
Proof.
  destruct (Nat.eq_dec q p) as [->|D]; [rewrite put_here; discriminate|].
  rewrite put_other by exact D. auto.
Qed.

Lemma wake_safe root c s u : valid root s -> wake c s u -> valid root u.
Proof.
  intros V W. destruct W; [|exact V]. destruct V as [S B P X].
  constructor; cbn [cpu high].
  - eapply Scheduler.Next; [exact S|now apply Scheduler.Notify].
  - exact B.
  - intros x t L. apply drop in L as [D L]. destruct (P x t L) as [I R].
    split; [now apply remains|exact R].
  - intros x y t z L K. apply drop in L as [_ L]. apply drop in K as [_ K].
    exact (X x y t z L K).
Qed.

Lemma advance root s u : valid root s -> step s u -> valid root u.
Proof.
  intros V T. destruct T as [s w A Keep|w h m B|p q w d f h m k B Free|c s u W].
  - constructor.
    + exact (Scheduler.Next _ _ _ (scheduler _ _ V) A).
    + exact (bounded _ _ V).
    + intros x r L. split; [exact (Keep x r L)|exact (proj2 (parked _ _ V x r L))].
    + exact (separate _ _ V).
  - destruct V as [S R P X]. cbn [high] in R. constructor; [exact S|cbn [high]; lia| |exact X].
    intros x r L. specialize (P x r L). cbn [high] in *. intuition lia.
  - destruct V as [S R P X]. cbn [high] in R.
    assert (Fresh : forall x r, m x = Some r -> distinct (Watch k (h+1)) r).
    { intros x r L. pose proof (proj2 (P x r L)) as Old. cbn [high] in Old.
      split; cbn [token target]; [lia|]. intro E. apply Free. exists x,r. auto. }
    constructor.
    + eapply Scheduler.Next; [exact S|apply Scheduler.Park].
    + cbn [high]. lia.
    + intros x r L. unfold sleepers. cbn [cpu Scheduler.waiting high]. rewrite map_app.
      destruct (Nat.eq_dec x p) as [->|D].
      * unfold owns in L. cbn [live] in L. rewrite put_here in L. injection L as <-.
        split; [apply in_or_app; right; now left|cbn [token]; lia].
      * unfold owns in L. cbn [live] in L. rewrite put_other in L by exact D.
        destruct (P x r L) as [I G]. cbn [high] in G.
        split; [apply in_or_app; now left|lia].
    + intros x y r u L K D. unfold owns in L,K. cbn [live] in L,K.
      destruct (Nat.eq_dec x p) as [->|A], (Nat.eq_dec y p) as [->|C]; [congruence|..].
      * rewrite put_here in L. rewrite put_other in K by exact C. injection L as <-. eauto.
      * rewrite put_here in K. rewrite put_other in L by exact A. injection K as <-.
        destruct (Fresh x r L). split; congruence.
      * rewrite put_other in L,K by assumption. exact (X x y r u L K D).
  - exact (wake_safe _ _ _ _ V W).
Qed.

Theorem safe root s : trace (boot root) s -> valid root s.
Proof.
  intro T. remember (boot root) as b. induction T; [subst|eauto using advance].
  constructor; [apply Scheduler.Boot|unfold max_token; cbn; lia|discriminate|discriminate].
Qed.

Theorem waiting_only root s p r :
  valid root s -> owns s p r ->
  count_occ Nat.eq_dec (sleepers (cpu s)) p = 1 /\
  ~ In p (Scheduler.runnable (cpu s)) /\ Scheduler.current (cpu s) <> Some p /\
  ~ In p (Scheduler.retired (cpu s)).
Proof.
  intros V L. pose proof (proj1 (parked _ _ V p r L)) as W.
  destruct (Scheduler.exclusive _ _ (scheduler _ _ V)) as [Q [A D]].
  assert (I : In p (Scheduler.queued (cpu s))) by (apply in_or_app; now right).
  apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x:=p) in Q.
  unfold Scheduler.queued in Q. rewrite count_occ_app in Q.
  apply (proj1 (count_occ_In Nat.eq_dec _ _)) in W. unfold sleepers in *.
  split; [lia|]. split; [apply (proj2 (count_occ_not_In Nat.eq_dec _ _)); lia|].
  split; [intro C; exact (A _ C I)|intro F; apply (D p F), in_or_app; now right].
Qed.

Theorem single_match root s c p q r u :
  valid root s -> owns s p r -> owns s q u ->
  matches c p r -> matches c q u -> p = q.
Proof.
  intros V L K H G. destruct c; cbn [matches] in *; [|congruence..].
  destruct (Nat.eq_dec p q) as [E|D]; [exact E|].
  destruct (separate _ _ V p q r u L K D). congruence.
Qed.

Lemma selected p w :
  In p (map fst w) -> In p (map fst (ChannelSelect.ready (select p) w)).
Proof.
  intro I. apply in_map_iff in I as [x [E X]]. apply in_map_iff. exists x.
  split; [exact E|]. apply filter_In. split; [exact X|]. unfold select. now rewrite E, Nat.eqb_refl.
Qed.

Lemma enqueued root w p :
  Scheduler.reachable root w -> In p (Scheduler.runnable w) ->
  count_occ Nat.eq_dec (Scheduler.runnable w) p = 1 /\ ~ In p (sleepers w).
Proof.
  intros R I. pose proof (proj1 (Scheduler.exclusive _ _ R)) as Q.
  apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x:=p) in Q.
  unfold Scheduler.queued in Q. rewrite count_occ_app in Q.
  apply (proj1 (count_occ_In Nat.eq_dec _ _)) in I.
  split; [lia|]. apply (proj2 (count_occ_not_In Nat.eq_dec _ _)). unfold sleepers. lia.
Qed.

Theorem wake_once root s c u p r :
  valid root s -> owns s p r -> matches c p r -> wake c s u ->
  count_occ Nat.eq_dec (Scheduler.runnable (cpu u)) p = 1 /\
  ~ In p (sleepers (cpu u)) /\ live u p = None /\
  ~ taken u (target r) /\ absent u (token r) /\
  forall q, q <> p -> live u q = live s q.
Proof.
  intros V L H W. pose proof (wake_safe _ _ _ _ V W) as U.
  destruct W as [a q w d f h m x z out K G Order|s Missed]; [|exact (False_rect _ (Missed _ _ L H))].
  assert (E : p = x) by (exact (single_match _ _ c p x r z V L K H G)). subst x.
  pose proof (selected _ _ (proj1 (parked _ _ V _ _ L))) as Ready.
  assert (I : In p out).
  { apply (Permutation_in p (Scheduler.wake_permutation _ _ _ Order)), in_or_app. now right. }
  destruct (enqueued _ _ p (scheduler _ _ U) I) as [Once Gone].
  split; [exact Once|]. split; [exact Gone|]. split; [apply put_here|]. split.
  - intros (y & t & A & B). apply drop in A as [D A].
    destruct (separate _ _ V y p t r A L D). contradiction.
  - split; [|intros; now apply put_other].
    intros y t A. apply drop in A as [D A]. exact (proj1 (separate _ _ V y p t r A L D)).
Qed.

(* A previously allocated but inactive token stays inactive forever,
   including after reusing both the task record and the descriptor. *)
Definition retired s t := (t <= high s)%Z /\ absent s t.

Lemma ticket_history s u :
  trace s u -> (high s <= high u)%Z /\
  forall p r, owns u p r -> owns s p r \/ (high s < token r)%Z.
Proof.
  induction 1 as [s|s v u T [B IH] A]; [split; [lia|auto]|].
  destruct A as [x w S Keep|w h m C|x q w d f h m k C Free|c v u Wake].
  - exact (conj B IH).
  - split; [cbn [high] in *; lia|exact IH].
  - split; [cbn [high] in *; lia|]. intros p r L. unfold owns in L. cbn [live] in L.
    destruct (Nat.eq_dec p x) as [->|D].
    + rewrite put_here in L. injection L as <-. right. cbn [token high] in *. lia.
    + rewrite put_other in L by exact D. exact (IH _ _ L).
  - destruct Wake; split; try exact B; try exact IH.
    intros p' r' L. apply drop in L as [_ L]. exact (IH _ _ L).
Qed.

Theorem never_reused s u t : trace s u -> retired s t -> retired u t.
Proof.
  intros T [B F]. destruct (ticket_history _ _ T) as [M H]. split; [lia|].
  intros p r L. destruct (H _ _ L) as [Old|New]; [exact (F _ _ Old)|lia].
Qed.

Theorem rejected root w h m :
  valid root (Loop w h m) -> (h < max_token)%Z ->
  let u := Loop w (h+1)%Z m in
  step (Loop w h m) u /\ retired u (h+1)%Z.
Proof.
  intros V B u. split; [now apply Reject|]. split; [unfold u; cbn [high]; lia|].
  intros p r L. pose proof (proj2 (parked _ _ V p r L)). cbn [high] in *. lia.
Qed.

Theorem stale s u t : absent s t -> (wake (Event t) s u <-> u = s).
Proof.
  intro F. split.
  - intro W. inversion W; subst; [|reflexivity]. exfalso. eapply F; eassumption.
  - intros ->. apply Miss. exact F.
Qed.

Theorem no_rewake root s c u p r v :
  valid root s -> owns s p r -> matches c p r -> wake c s u ->
  trace u v -> forall z, wake (Event (token r)) v z <-> z = v.
Proof.
  intros V L H W T z. apply stale.
  destruct (wake_once _ _ _ _ _ _ V L H W) as (_ & _ & _ & _ & F & _).
  pose proof (proj2 (parked _ _ V _ _ L)) as B.
  assert (R : retired u (token r)).
  { split; [destruct W; exact (proj2 B)|exact F]. }
  exact (proj2 (never_reused _ _ _ T R)).
Qed.

(* A successful syscall by the running task needs no registration.
   A fresh wait after a would-block result cannot replace a live one. *)
Theorem running_clear root s p :
  valid root s -> Scheduler.current (cpu s) = Some p -> live s p = None.
Proof.
  intros V C. destruct (live s p) as [r|] eqn:L; [|reflexivity].
  destruct (waiting_only _ _ _ _ V L) as (_ & _ & D & _). contradiction.
Qed.

Theorem retry root s c u p r v q z :
  valid root s -> owns s p r -> matches c p r -> wake c s u -> trace u v ->
  owns v q z -> (q = p \/ target z = target r) -> (token r < token z)%Z.
Proof.
  intros V L H W T A Same.
  destruct (proj2 (ticket_history _ _ T) _ _ A) as [Old|New].
  - destruct (wake_once _ _ _ _ _ _ V L H W) as (_ & _ & Clear & Free & _).
    destruct Same as [->|K]; [unfold owns in Old; congruence|].
    exfalso. apply Free. exists q,z. auto.
  - pose proof (proj2 (parked _ _ V _ _ L)) as B. destruct W; cbn [high] in *; lia.
Qed.

(* An unrecoverable wait or disarm error closes the queue. No task
   runs or registers until all old waiters have been scanned. *)
Inductive drain : list nat -> state -> state -> Prop :=
| Done s : drain [] s s
| Scan p ps s u v : wake (Failure p) s u -> drain ps u v -> drain (p::ps) s v.

Lemma scan_step p s u q r :
  wake (Failure p) s u -> (owns u q r <-> owns s q r /\ q <> p).
Proof.
  intro W. destruct W.
  - cbn [matches] in H0. subst. unfold owns. cbn [live].
    split; [intro L; apply drop in L; tauto|].
    intros [L D]. now rewrite put_other by exact D.
  - split; [intro L; split; [exact L|exact (H _ _ L)]|tauto].
Qed.

Lemma drain_exact ps s u :
  drain ps s u -> trace s u /\
  forall p r, owns u p r <-> owns s p r /\ ~ In p ps.
Proof.
  induction 1 as [s|x xs s v u W D [T R]].
  - split; [constructor|cbn; tauto].
  - split.
    + assert (F : step s v) by (eapply Poll; exact W).
      clear R D W. induction T; eauto using Stay, Next.
    + intros p r. rewrite R, (scan_step _ _ _ _ _ W). cbn [In]. intuition congruence.
Qed.

Theorem closed root s u :
  valid root s -> drain (sleepers (cpu s)) s u ->
  valid root u /\ forall p, live u p = None.
Proof.
  intros V D. destruct (drain_exact _ _ _ D) as [T R]. split.
  - clear R D. induction T; eauto using advance.
  - intro p. destruct (live u p) as [r|] eqn:E; [|reflexivity].
    destruct (proj1 (R p r) E) as [L N]. exfalso. exact (N (proj1 (parked _ _ V p r L))).
Qed.
