(* Locked scheduling boundaries. SpawnPool tracks logical invocations,
   blocks, scope counts and results. Queued Local is the fresh queue.
   Each Executing Local task has one entry, pinned on first dispatch. *)
From Stdlib Require Import List Arith Lia Bool Permutation.
Require Import SpawnPool.
Import ListNotations.

Inductive reason := Poll | Locked (interruptible : bool) | FileDone (ticket : nat).
Inductive mode := Running | Ready | Waiting (r : reason).
Record entry := At { who : task; owner : nat; status : mode }.
Definition tasks := map who.
Definition bindings := map (fun x => (who x, owner x)).
Definition executing x := match status x with Running => [owner x] | _ => [] end.
Definition busy := flat_map executing.

(* A notification removes all matching registrations in one scan.
   File completions require collection. Cancellation may wake a slot
   waiter but cannot wake a submitted job, a mutex or a direct join. *)
Inductive cause :=
| Changed (matches : task -> bool)
| Cancel (affected : task -> bool)
| Checked (matches : task -> bool)
| Collect (ticket : nat).
Definition hit cause i r :=
  match r, cause with
  | FileDone n, Collect m => n =? m
  | FileDone _, _ | _, Collect _ => false
  | Locked false, Cancel _ => false
  | _, Changed f | _, Cancel f | _, Checked f => f i
  end.
Definition wake cause x :=
  match status x with
  | Waiting r => if hit cause (who x) r then At (who x) (owner x) Ready else x
  | _ => x
  end.

Theorem wake_once e f i w r :
  hit e i r = true ->
  wake e (At i w (Waiting r)) = At i w Ready /\
  wake f (wake e (At i w (Waiting r))) = At i w Ready.
Proof. intro H. cbn [wake status who owner]. now rewrite H. Qed.

Theorem file_pinned e i w n :
  e <> Collect n -> wake e (At i w (Waiting (FileDone n))) = At i w (Waiting (FileDone n)).
Proof.
  intro H. destruct e; try reflexivity. cbn [wake status hit].
  destruct (Nat.eqb_spec n ticket); congruence.
Qed.

Lemma scan e xs :
  bindings (map (wake e) xs) = bindings xs /\
  tasks (map (wake e) xs) = tasks xs /\ busy (map (wake e) xs) = busy xs.
Proof.
  unfold bindings, tasks, busy. induction xs as [|[i w m] xs [A [B C]]]; [auto|].
  cbn [map flat_map]. rewrite A,B,C. destruct m; cbn [wake status who owner]; try auto.
  destruct (hit e i r); auto.
Qed.

Section Protocol.
Context {R : Type}.
Variable ids : list task.
Hypothesis distinct : NoDup ids.

Record world := World { ledger : @state R; seats : list entry }.
Definition boot := World initial [].
Definition sound s :=
  valid ids 16 (ledger s) /\ NoDup (tasks (seats s)) /\ NoDup (busy (seats s)) /\
  forall i, In i (tasks (seats s)) <-> at_job (ledger s) i = Executing Local.

(* Hold the scheduler mutex through child switch-out on the same OS
   thread. Saving the stack and publishing its new state are indivisible
   to other workers. Nothing here runs a user poll under that mutex. *)
Inductive step : world -> option (task * @event R) -> world -> Prop :=
| First s i u w xs :
    SpawnPool.step ids 16 s i (Claim Local) u -> ~ In w (busy xs) ->
    step (World s xs) (Some (i,Claim Local)) (World u (At i w Running :: xs))
| Save s i w a b m :
    m <> Running ->
    step (World s (a ++ At i w Running :: b)) None (World s (a ++ At i w m :: b))
| Resume s i w a b :
    ~ In w (busy (a ++ b)) ->
    step (World s (a ++ At i w Ready :: b)) None (World s (a ++ At i w Running :: b))
| Signal s e xs : step (World s xs) None (World s (map (wake e) xs))
| Finish s i u w v a b :
    SpawnPool.step ids 16 s i (Publish v) u ->
    step (World s (a ++ At i w Running :: b)) (Some (i,Publish v)) (World u (a ++ b))
| Other s i e u xs :
    SpawnPool.step ids 16 s i e u -> e <> Claim Local ->
    (forall v, e = Publish v -> at_job s i <> Executing Local) ->
    step (World s xs) (Some (i,e)) (World u xs).

Inductive run : world -> list (task * @event R) -> world -> Prop :=
| Stay s : run s [] s
| Next s e u es v : step s e u -> run u es v ->
    run s (match e with None => es | Some m => m::es end) v.

Theorem project s es u :
  run s es u -> trace ids 16 (ledger s) es (ledger u).
Proof.
  induction 1; [constructor|]. destruct H; cbn [ledger] in *; eauto using SpawnPool.Next.
Qed.

Lemma untouched (s : @state R) i e u j :
  SpawnPool.step ids 16 s i e u -> j <> i -> at_job s j = at_job u j.
Proof. intros T D. inversion T; subst. now rewrite other. Qed.

Lemma background (s : @state R) i e u :
  SpawnPool.step ids 16 s i e u -> e <> Claim Local ->
  (forall v, e = Publish v -> at_job s i <> Executing Local) ->
  (at_job s i = Executing Local <-> at_job u i = Executing Local).
Proof.
  intros T A B. inversion T; subst. rewrite here. remember (at_job s i) as old.
  destruct H0; try destruct a; try destruct (detached i); try (intuition congruence).
  all: contradiction (B v eq_refl eq_refl).
Qed.

Lemma busy_idle a b i w m : m <> Running ->
  busy (a ++ At i w m :: b) = busy (a ++ b).
Proof.
  unfold busy. rewrite !flat_map_app. destruct m; congruence || reflexivity.
Qed.

Lemma busy_run a b i w :
  busy (a ++ At i w Running :: b) = busy a ++ w :: busy b.
Proof. unfold busy. now rewrite flat_map_app. Qed.

Lemma member a i w m b :
  tasks (a ++ At i w m :: b) = tasks a ++ i :: tasks b.
Proof. unfold tasks. now rewrite map_app. Qed.

Theorem preserves s e u : sound s -> step s e u -> sound u.
Proof.
  intros [V [D [B M]]] T. unfold sound. destruct T; cbn [ledger seats] in *.
  - assert (L : at_job s i = Queued Local /\ at_job u i = Executing Local).
    { inversion H; subst. rewrite here. inversion H2; subst; auto. }
    split; [eapply SpawnPool.preserves; eauto|].
    split; [constructor; [rewrite M; cbn [who]; intuition congruence|exact D]|].
    split; [constructor; auto|]. intro j. cbn [tasks map who In]. fold (tasks xs).
    rewrite M. destruct (same j i) as [->|N]; [intuition congruence|].
    rewrite (untouched _ _ _ _ _ H N). intuition congruence.
  - rewrite member in D,M |- *. rewrite busy_run in B. rewrite busy_idle by assumption.
    unfold busy. rewrite flat_map_app. split; [exact V|].
    split; [exact D|]. split; [exact (proj1 (NoDup_remove _ _ _ B))|exact M].
  - rewrite member in D,M |- *. rewrite busy_idle in B by discriminate.
    rewrite busy_run. unfold busy in B,H. rewrite flat_map_app in B,H.
    split; [exact V|]. split; [exact D|]. split; [|exact M].
    eapply Permutation_NoDup; [apply Permutation_middle|]. constructor; assumption.
  - destruct (scan e xs) as [_ [A C]]. rewrite A,C. auto.
  - specialize (M i) as P. rewrite member in D,M,P. rewrite busy_run in B.
    apply NoDup_remove in D as [D N]. apply NoDup_remove in B as [B _].
    assert (L : at_job s i = Executing Local) by (apply P; apply in_elt).
    assert (Q : at_job u i = Durable Local v).
    { inversion H; subst. rewrite here. rewrite L in H1. now inversion H1. }
    split; [eapply SpawnPool.preserves; eauto|].
    unfold tasks,busy. rewrite map_app, flat_map_app. split; [exact D|]. split; [exact B|].
    intro j. destruct (same j i) as [->|F].
    + rewrite Q. fold (tasks a); fold (tasks b). intuition congruence.
    + rewrite <- (untouched _ _ _ _ _ H F), <- M. fold (tasks a); fold (tasks b).
      rewrite !in_app_iff. cbn [In]. intuition congruence.
  - split; [eapply SpawnPool.preserves; eauto|].
    split; [exact D|]. split; [exact B|]. intro j. rewrite M.
    destruct (same j i) as [->|F]; [now apply (background _ _ _ _ H)|].
    now rewrite (untouched _ _ _ _ _ H F).
Qed.

Theorem accounting es s : run boot es s -> sound s.
Proof.
  assert (S : sound boot).
  { split; [apply empty|]. split; [constructor|]. split; [constructor|].
    intro i. cbn [tasks boot map In]. split; [contradiction|discriminate]. }
  revert S. generalize boot. intros u S T. induction T; eauto using preserves.
Qed.

(* The fresh queue is unordered here. The physical blocks in it and
   all pinned positions are pairwise distinct, even after recycling. *)
Definition fresh s := filter (fun i =>
  match at_job (ledger s) i with Queued Local => true | _ => false end) ids.

Theorem address_unique s :
  sound s -> NoDup (map block (fresh s ++ tasks (seats s))).
Proof.
  intros [[_ [_ [S _]]] [D [_ M]]].
  assert (Q : forall i, In i (fresh s) -> at_job (ledger s) i = Queued Local).
  { intros i X. apply filter_In in X as [_ B].
    destruct (at_job (ledger s) i); try discriminate. now destruct via. }
  assert (L : forall i, In i (fresh s ++ tasks (seats s)) ->
      live (at_job (ledger s) i)).
  { intros i I. apply in_app_iff in I as [I|I].
    - now rewrite Q.
    - now rewrite (proj1 (M _) I). }
  apply NoDup_map_NoDup_ForallPairs.
  - intros i j I J E. exact (proj2 (S i (L _ I)) j (L _ J) E).
  - apply NoDup_app; [now apply NoDup_filter|exact D|].
    intros i I J. apply Q in I. apply M in J. congruence.
Qed.

(* The global queue and running checks in idle. External sources
   such as timers and I/O are tested separately by the dispatcher. *)
Theorem quiescent s :
  sound s -> busy (seats s) = [] -> fresh s = [] ->
  (forall x, In x (seats s) -> status x <> Ready) ->
  forall i, at_job (ledger s) i = Queued Local \/ at_job (ledger s) i = Executing Local ->
  exists w r, In (At i w (Waiting r)) (seats s).
Proof.
  intros [[_ [_ [L _]]] [_ [_ M]]] B F N i [Q|E].
  - assert (I : In i (fresh s)).
    { apply filter_In. split; [apply (proj1 (L i ltac:(rewrite Q; exact Logic.I)))|].
      now rewrite Q. }
    rewrite F in I. contradiction.
  - apply M in E. apply in_map_iff in E as [[j w m] [A I]]. cbn [who] in A. subst j.
    specialize (N _ I). destruct m; [|contradiction (N eq_refl)|eauto].
    assert (W : In w (busy (seats s))).
    { apply in_flat_map. exists (At i w Running). split; [exact I|now left]. }
    rewrite B in W. contradiction.
Qed.

Lemma stays s es u i w :
  run s es u -> log i es = [] -> In (i,w) (bindings (seats s)) ->
  In (i,w) (bindings (seats u)).
Proof.
  induction 1 as [|s e t es u T A IH]; [auto|]. intros E P.
  destruct T; cbn [seats] in P,IH; cbn [log] in E.
  - destruct (same i i0); [discriminate|]. apply IH; [exact E|now right].
  - apply IH; [exact E|]. unfold bindings in *. now rewrite map_app in P |- *.
  - apply IH; [exact E|]. unfold bindings in *. now rewrite map_app in P |- *.
  - apply IH; [exact E|]. now rewrite (proj1 (scan _ _)).
  - destruct (same i i0); [discriminate|]. apply IH; [exact E|].
    unfold bindings in *. rewrite map_app, in_app_iff in P |- *.
    cbn [map In who owner] in P. intuition congruence.
  - apply IH; [|exact P]. destruct (same i i0); [|exact E].
    destruct e; auto; discriminate.
Qed.

(* Any two observations in one stack lifetime see the same owner. *)
Theorem owner_fixed s es u i w :
  sound s -> run s es u -> sound u ->
  In (i,w) (bindings (seats s)) -> In i (tasks (seats u)) ->
  In (i,w) (bindings (seats u)).
Proof.
  intros [_ [_ [_ A]]] T [_ [_ [_ B]]] I J.
  apply (stays _ _ _ _ _ T); [|exact I].
  assert (L : In i (tasks (seats s))).
  { apply in_map_iff in I as [x [E X]]. apply in_map_iff. exists x. split; congruence. }
  pose proof (milestones _ _ _ _ _ i (project _ _ _ T)) as H.
  rewrite (proj1 (A i) L), (proj1 (B i) J) in H. now injection H.
Qed.

(* Every pinned record, even while waiting, keeps its scope charged
   and excludes any new occupant of its address. *)
Theorem protected s i :
  sound s -> In i (tasks (seats s)) ->
  active (ledger s) (home i) > 0 /\
  forall j, live (at_job (ledger s) j) -> block i = block j -> i = j.
Proof.
  intros [V [_ [_ M]]] I. apply M in I.
  assert (L : live (at_job (ledger s) i)) by (rewrite I; exact Logic.I).
  split.
  - destruct (active (ledger s) (home i)) eqn:E; [|lia].
    destruct (drained _ _ _ _ V E L) as [_ (a & v & F)]. congruence.
  - destruct V as [_ [_ [B _]]]. exact (proj2 (B i L)).
Qed.

Theorem retirement s i u :
  sound s -> step s (Some (i,Retire)) u ->
  ~ In i (tasks (seats s)) /\
  active (ledger s) (home i) = S (active (ledger u) (home i)) /\
  exists a v, at_job (ledger s) i = Durable a v /\
    at_job (ledger u) i = if detached i then Gone a v Detached else Held a v.
Proof.
  intros [V [_ [_ M]]] T.
  assert (P : SpawnPool.step ids 16 (ledger s) i Retire (ledger u)) by (inversion T; subst; assumption).
  destruct (SpawnPool.retirement _ _ _ _ _ V P) as (a & v & F & A & U).
  rewrite M,F. split; [discriminate|]. split; [exact A|]. exists a,v. auto.
Qed.

Theorem terminal es s i a v how :
  run boot es s -> at_job (ledger s) i = Gone a v how ->
  ~ In i (tasks (seats s)) /\
  log i es = [Link; Choose a; Claim a; Publish v; Retire] ++ end_event v how /\
  detached i = match how with Detached => true | _ => false end.
Proof.
  intros T E. destruct (accounting _ _ T) as [_ [_ [_ M]]].
  rewrite M,E. split; [discriminate|].
  exact (SpawnPool.terminal _ _ distinct _ _ _ _ _ _ (project _ _ _ T) E).
Qed.
End Protocol.

(* Failed-poll handshake. 'before' is the sequence since the snapshot,
   including signals that found no waiters. 'after' starts immediately
   after validation and registration under the same lock. The separate
   locked check covers predicates such as a deadline already due.
   Unrelated mutex unlocks do not invalidate a channel poll. *)
Definition bumps e :=
  match e with Changed _ | Cancel _ => true | _ => false end.
Definition generation snapshot events :=
  snapshot + length (filter bumps events).
Definition check snapshot before blocked i w :=
  if (snapshot =? generation snapshot before) && blocked
  then At i w (Waiting Poll) else At i w Running.

Theorem invalidate snapshot before blocked i w e :
  In e before -> bumps e = true ->
  check snapshot before blocked i w = At i w Running.
Proof.
  intros I B. assert (P : In e (filter bumps before)) by (apply filter_In; auto).
  unfold check, generation. destruct (filter bumps before) as [|c l]; [contradiction|].
  destruct (Nat.eqb_spec snapshot (snapshot + length (c::l))); [cbn in *; lia|reflexivity].
Qed.

Fixpoint signals es x := match es with [] => x | e::rest => signals rest (wake e x) end.

Theorem registered es i w r :
  signals es (At i w (Waiting r)) =
  if existsb (fun e => hit e i r) es then At i w Ready else At i w (Waiting r).
Proof.
  assert (A : forall xs, signals xs (At i w Ready) = At i w Ready).
  { induction xs; auto. }
  induction es as [|e es IH]; [reflexivity|].
  cbn [signals wake existsb status who owner]. destruct (hit e i r); [apply A|exact IH].
Qed.

Theorem no_miss snapshot before blocked after i w :
  (exists e, In e before /\ bumps e = true) \/ blocked = false \/
  (exists e, In e after /\ hit e i Poll = true) ->
  let x := check snapshot before blocked i w in
  x = At i w Running \/ signals after x = At i w Ready.
Proof.
  intros [[e [E B]]|[->|A]] x.
  - left. exact (invalidate _ _ _ _ _ e E B).
  - left. unfold x, check. now rewrite andb_false_r.
  - unfold x, check. destruct ((_ =? _) && _); [right|now left].
    rewrite registered. apply existsb_exists in A. now rewrite A.
Qed.

(* One poll queue lifetime. Failure disables new registrations and
   detaches hint producers. Closing waits for the poller to reacquire
   the scheduler mutex. Only a healthy return can deliver a token. *)
Inductive queue := Open | Polling (worker : nat) | Broken (worker : nat) | Unhooked | Closed.
Inductive action := Begin (worker : nat) | Register | Fail
                  | Return (worker : nat) (deliver : bool) | Close.
Inductive change : queue -> action -> queue -> Prop :=
| Start w : change Open (Begin w) (Polling w)
| Add : change Open Register Open
| Concurrent w : change (Polling w) Register (Polling w)
| Stop : change Open Fail Unhooked
| Defer w : change (Polling w) Fail (Broken w)
| Back w deliver : change (Polling w) (Return w deliver) Open
| Drop w : change (Broken w) (Return w false) Unhooked
| Release : change Unhooked Close Closed.

Inductive path : queue -> list action -> queue -> Prop :=
| Here q : path q [] q
| Then q a r xs u : change q a r -> path r xs u -> path q (a::xs) u.

Theorem deferred w xs q :
  path (Broken w) xs q ->
  (xs = [] /\ q = Broken w) \/
  (xs = [Return w false] /\ q = Unhooked) \/
  (xs = [Return w false; Close] /\ q = Closed).
Proof.
  intro T. inversion T; subst; [auto|]. inversion H; subst.
  inversion H0; subst; [auto|]. inversion H1; subst. inversion H2; subst; [auto|].
  inversion H3.
Qed.

Theorem lease w xs q :
  path (Polling w) xs q -> (forall b, ~ In (Return w b) xs) ->
  (q = Polling w \/ q = Broken w) /\ ~ In Close xs /\
  forall other, ~ In (Begin other) xs.
Proof.
  intros T. remember (Polling w) as start. induction T; intros N; subst.
  - cbn. auto.
  - inversion H; subst.
    + destruct (IHT eq_refl ltac:(intros b I; apply (N b); now right))
        as [A [B C]]. cbn. split; [exact A|]. split; [intuition discriminate|].
      intro k. specialize (C k). intuition discriminate.
    + destruct (deferred _ _ _ T) as [[-> ->]|[[-> _]|[-> _]]].
      * cbn. intuition discriminate.
      * contradiction (N false ltac:(now right; left)).
      * contradiction (N false ltac:(now right; left)).
    + contradiction (N deliver ltac:(now left)).
Qed.
