(* Logical invocations outlive recycled addresses in the proof. Each
   block comprises a task record and its argument and result storage. *)
From Stdlib Require Import List Arith Lia Bool.
Require ChannelSelect Scheduler TaskWait.
Import ListNotations.

Record task := Task { birth : nat; home : nat; block : nat; detached : bool }.
Definition same (i j : task) : {i = j} + {i <> j}.
Proof. decide equality; auto using Bool.bool_dec, Nat.eq_dec. Defined.

Inductive route := Local | Pool.
Inductive disposition := Detached | Joined | Forgotten.

Section Protocol.
Context {R : Type}.

Inductive phase :=
| New | Linked | Queued (via : route) | Executing (via : route)
| Durable (via : route) (v : R) (* Thunk has stopped accessing the block. *)
| Held (via : route) (v : R)    (* Finished and visible through the handle. *)
| Gone (via : route) (v : R) (how : disposition).

Inductive event :=
| Link | Choose (via : route) | Claim (via : route) | Publish (v : R)
| Retire | Join (v : R) | Forget | Idle.

Record state := State { at_job : task -> phase; active : nat -> nat }.
Definition initial := State (fun _ => New) (fun _ => 0).
Definition live p := match p with New | Gone _ _ _ => False | _ => True end.
Definition charged p :=
  match p with Linked | Queued _ | Executing _ | Durable _ _ => true | _ => false end.
Definition pooled p :=
  match p with Queued Pool | Executing Pool | Durable Pool _ => true | _ => false end.

(* A finite universe suffices for each finite execution. The same
   bounded service can accept work from many different scopes. *)
Variable ids : list task.
Variable capacity : nat.
Definition count (f : task -> phase -> bool) s :=
  length (filter (fun i => f i (at_job s i)) ids).
Definition used := count (fun _ => pooled).
Definition owes h i p := (home i =? h) && charged p.
Definition select enabled s :=
  if enabled && (used s <? capacity) then Pool else Local.

(* The scheduler chooses exactly once, after linking. No failure path
   returns from a successful post to the cooperative ready queue.
   Hints, cancellation and losing polls make no ownership change. *)
Inductive move (s : state) (i : task) : phase -> event -> phase -> Prop :=
| Spawn : (forall j, live (at_job s j) -> block j <> block i) ->
    move s i New Link Linked
| Route enabled :
    move s i Linked (Choose (select enabled s)) (Queued (select enabled s))
| Start a : move s i (Queued a) (Claim a) (Executing a)
| Finish a v : move s i (Executing a) (Publish v) (Durable a v)
| Dispatch a v : move s i (Durable a v) Retire
    (if detached i then Gone a v Detached else Held a v)
| Take a v : move s i (Held a v) (Join v) (Gone a v Joined)
| Drain a v : active s (home i) = 0 -> move s i (Held a v) Forget (Gone a v Forgotten)
| Stutter p : move s i p Idle p.

Definition update s i e p :=
  State (fun j => if same j i then p else at_job s j)
    (fun h => let n := active s h in
      if home i =? h then
        match e with Link => S n | Retire => Nat.pred n | _ => n end
      else n).

Inductive step : state -> task -> event -> state -> Prop :=
| Act s i e p : In i ids -> move s i (at_job s i) e p -> step s i e (update s i e p).

Inductive trace : state -> list (task * event) -> state -> Prop :=
| Stay s : trace s [] s
| Next s i e u es t : step s i e u -> trace u es t -> trace s ((i,e)::es) t.

Lemma here s i e p : at_job (update s i e p) i = p.
Proof. cbn [update at_job]. destruct (same i i); congruence. Qed.

Lemma other s i e p j : j <> i -> at_job (update s i e p) j = at_job s j.
Proof. cbn [update at_job]. destruct (same j i); congruence. Qed.

Definition bit (b : bool) := if b then 1 else 0.
Lemma delta f s i e p :
  NoDup ids -> In i ids ->
  count f (update s i e p) + bit (f i (at_job s i)) = count f s + bit (f i p).
Proof.
  unfold count. induction ids as [|x xs IH]; intros D I; [contradiction|].
  inversion D as [|? ? F N]; subst. cbn [filter]. destruct (same x i) as [->|A].
  - rewrite here. assert (E :
      filter (fun j => f j (at_job (update s i e p) j)) xs =
      filter (fun j => f j (at_job s j)) xs).
    { apply filter_ext_in. intros j J. rewrite other by congruence. reflexivity. }
    rewrite E. unfold bit. destruct (f i p), (f i (at_job s i)); cbn; lia.
  - specialize (IH N ltac:(destruct I; congruence)). rewrite other by exact A.
    destruct (f x (at_job s x)); cbn [length]; lia.
Qed.

Hypothesis unique_ids : NoDup ids.

Definition accounts s := forall h, active s h = count (owes h) s.
Definition storage s := forall i, live (at_job s i) ->
  In i ids /\ forall j, live (at_job s j) -> block i = block j -> i = j.
Definition compatible i p :=
  match p with
  | Held _ _ | Gone _ _ Joined | Gone _ _ Forgotten => detached i = false
  | Gone _ _ Detached => detached i = true
  | _ => True
  end.
Definition valid s :=
  accounts s /\ used s <= capacity /\ storage s /\ forall i, compatible i (at_job s i).

Lemma counters s i e p :
  accounts s -> used s <= capacity -> In i ids -> move s i (at_job s i) e p ->
  accounts (update s i e p) /\ used (update s i e p) <= capacity.
Proof.
  intros A B I M. split.
  - intro h. pose proof (delta (owes h) s i e p unique_ids I) as D.
    specialize (A h). cbn [update active]. remember (at_job s i) as q.
    destruct M; unfold owes in *; unfold bit in D; destruct (home i =? h), (detached i);
      cbn [charged andb] in *; lia.
  - pose proof (delta (fun _ => pooled) s i e p unique_ids I) as D. fold used in D.
    remember (at_job s i) as q. destruct M; unfold bit in D; cbn [pooled] in D; try lia.
    + unfold select in D |- *. destruct (enabled && (used s <? capacity)) eqn:K.
      * apply andb_true_iff in K as [_ K]. apply Nat.ltb_lt in K. cbn [pooled] in D. lia.
      * cbn [pooled] in D. lia.
    + destruct (detached i), a; cbn [pooled] in D; lia.
Qed.

Lemma preserves s i e u : valid s -> step s i e u -> valid u.
Proof.
  intros [A [B [S C]]] T. destruct T as [s i e p I M]. destruct (counters _ _ _ _ A B I M) as [L K].
  split; [exact L|]. split; [exact K|]. split.
  - assert (F : live p -> forall j, live (at_job s j) -> block i = block j -> i = j).
    { intros P j J E. assert (Z : live (at_job s i) \/ ~ live (at_job s i)).
      { destruct (at_job s i); cbn [live]; auto. }
      destruct Z as [Old|Old].
      - exact (proj2 (S i Old) j J E).
      - remember (at_job s i) as q. destruct M; cbn [live] in *; try contradiction.
        exfalso. apply (H _ J). symmetry. exact E. }
    intros x X. cbn [update at_job] in X |- *. destruct (same x i) as [->|D].
    + split; [exact I|]. intro y. destruct (same y i) as [->|]; [auto|exact (F X y)].
    + split; [exact (proj1 (S x X))|]. intro y. destruct (same y i) as [->|].
      * intros Y E. symmetry. exact (F Y x X (eq_sym E)).
      * exact (proj2 (S x X) y).
  - intro j. destruct (same j i) as [->|D]; [rewrite here|now rewrite other].
    specialize (C i). remember (at_job s i) as q.
    destruct M; cbn [compatible] in *; auto. destruct (detached i) eqn:H; exact H.
Qed.

Lemma empty : valid initial.
Proof.
  assert (Z : forall f, (forall i, f i New = false) -> count f initial = 0).
  { intros f F. unfold count. clear unique_ids. induction ids; [reflexivity|].
    cbn [filter initial at_job] in *. now rewrite F. }
  split.
  - intro h. symmetry. apply Z. intro i. unfold owes. now rewrite andb_false_r.
  - split; [unfold used; rewrite Z by reflexivity; lia|].
    split; [intros i []|intros; exact I].
Qed.

Theorem sound s es u : valid s -> trace s es u -> valid u.
Proof. intros V T. induction T; eauto using preserves. Qed.

Theorem drained s i :
  valid s -> active s (home i) = 0 -> live (at_job s i) ->
  detached i = false /\ exists a v, at_job s i = Held a v.
Proof.
  intros [A [_ [S C]]] Zero L. rewrite A in Zero. unfold count in Zero.
  assert (K : charged (at_job s i) = false).
  { destruct (charged (at_job s i)) eqn:B; [|reflexivity].
    exfalso. assert (F : In i (filter (fun j => owes (home i) j (at_job s j)) ids)).
    { apply filter_In. split; [exact (proj1 (S i L))|].
      unfold owes. now rewrite Nat.eqb_refl, B. }
    apply length_zero_iff_nil in Zero. rewrite Zero in F. contradiction. }
  specialize (C i). destruct (at_job s i); cbn [live charged] in *;
    try discriminate; try contradiction. split; [exact C|eauto].
Qed.

Theorem admission s enabled :
  select enabled s = Pool <-> enabled = true /\ used s < capacity.
Proof.
  unfold select. rewrite <- Nat.ltb_lt, <- andb_true_iff.
  destruct (enabled && (used s <? capacity)); intuition discriminate.
Qed.

(* Project the execution onto each invocation, ignoring stuttering
   scheduler steps. The exact prefix fixes both the route and the value. *)
Definition emitted e := match e with Idle => [] | _ => [e] end.
Fixpoint log i (es : list (task * event)) :=
  match es with
  | [] => []
  | (j,e)::rest => if same i j then emitted e ++ log i rest else log i rest
  end.
Definition completed a v := [Link; Choose a; Claim a; Publish v; Retire].
Definition end_event v how :=
  match how with Detached => [] | Joined => [Join v] | Forgotten => [Forget] end.
Definition prefix p :=
  match p with
  | New => []
  | Linked => [Link]
  | Queued a => [Link; Choose a]
  | Executing a => [Link; Choose a; Claim a]
  | Durable a v => [Link; Choose a; Claim a; Publish v]
  | Held a v => completed a v
  | Gone a v how => completed a v ++ end_event v how
  end.

Lemma effect s j e u i :
  step s j e u ->
  prefix (at_job u i) = prefix (at_job s i) ++ log i [(j,e)].
Proof.
  intros T. destruct T as [s j e p I M]. cbn [log]. destruct (same i j) as [->|D].
  - rewrite here, app_nil_r. revert M. generalize (at_job s j). intros x L.
    destruct L; try reflexivity.
    + destruct (detached j); reflexivity.
    + now rewrite app_nil_r.
  - now rewrite other, app_nil_r by exact D.
Qed.

Theorem milestones s es u i :
  trace s es u -> prefix (at_job u i) = prefix (at_job s i) ++ log i es.
Proof.
  induction 1 as [s|s j e v es u A T IH]; [now rewrite app_nil_r|].
  rewrite IH, (effect _ _ _ _ i A), <- app_assoc. cbn [log].
  destruct (same i j); [now rewrite app_nil_r|reflexivity].
Qed.

Definition routes es := flat_map (fun e => match e with Choose a => [a] | _ => [] end) es.
Definition claims es := flat_map (fun e => match e with Claim a => [a] | _ => [] end) es.

Theorem single_claim es u i :
  trace initial es u ->
  let seen := log i es in
  (routes seen = [] /\ claims seen = []) \/
  exists a, routes seen = [a] /\ (claims seen = [] \/ claims seen = [a]).
Proof.
  intros T seen. pose proof (milestones _ _ _ i T) as L.
  change (prefix (at_job u i) = seen) in L. rewrite <- L.
  destruct (at_job u i) as [| |a|a|a v|a v|a v how]; [left; auto|left; auto|..];
    right; exists a; try destruct how; split; auto.
Qed.

Theorem terminal es u i a v how :
  trace initial es u -> at_job u i = Gone a v how ->
  log i es = [Link; Choose a; Claim a; Publish v; Retire] ++ end_event v how /\
  detached i = match how with Detached => true | _ => false end.
Proof.
  intros T E. pose proof (milestones _ _ _ i T) as L.
  destruct (sound _ _ _ empty T) as (_ & _ & _ & C). specialize (C i).
  rewrite E in L,C. split; [symmetry; exact L|destruct how; exact C].
Qed.

(* Before dispatcher retirement the pool keeps its permit and the
   durable result cannot disappear, even if no hint is received. *)
Theorem before_retire s es u i :
  trace s es u -> ~ In Retire (log i es) ->
  (pooled (at_job s i) = true -> pooled (at_job u i) = true) /\
  (forall a v, at_job s i = Durable a v -> at_job u i = Durable a v).
Proof.
  induction 1 as [s|s j e v es u A T IH]; [auto|]. intro N.
  destruct A as [s j e p I M]. cbn [log] in N. destruct (same i j) as [->|D].
  - destruct (IH ltac:(intro K; apply N, in_or_app; now right)) as [B C].
    rewrite here in B,C. assert (K : e <> Retire) by (intros ->; apply N; now left).
    revert M. generalize (at_job s j). intros x L. destruct L; try contradiction;
      split; intros; try discriminate; auto.
    all: try (apply B; assumption); try (apply C; assumption).
  - specialize (IH N). now rewrite other in IH by exact D.
Qed.

Theorem pinned s es u i :
  valid s -> trace s es u -> pooled (at_job s i) = true ->
  ~ In Retire (log i es) ->
  active u (home i) > 0 /\ live (at_job u i) /\
  forall j, live (at_job u j) -> block i = block j -> i = j.
Proof.
  intros V T P N. pose proof (sound _ _ _ V T) as U.
  pose proof (proj1 (before_retire _ _ _ i T N) P) as B.
  assert (L : live (at_job u i)).
  { destruct (at_job u i); cbn [live pooled] in *; auto; discriminate. }
  split.
  - destruct (active u (home i)) eqn:A; [|lia].
    destruct (drained _ _ U A L) as [_ (a & v & E)]. rewrite E in B. discriminate.
  - destruct U as (_ & _ & S & _). split; [exact L|exact (proj2 (S i L))].
Qed.

Theorem released s es u i a v how :
  trace s es u -> at_job s i = Gone a v how ->
  at_job u i = Gone a v how /\ log i es = [].
Proof.
  induction 1 as [s|s j e z es u A T IH]; intro E; [auto|].
  destruct A as [s j e p I M]. cbn [log]. destruct (same i j) as [<-|D].
  - rewrite E in M. inversion M; subst. apply IH. apply here.
  - apply IH. now rewrite other by exact D.
Qed.

Theorem retirement s i u :
  valid s -> step s i Retire u ->
  exists a v, at_job s i = Durable a v /\
    active s (home i) = S (active u (home i)) /\
    at_job u i = if detached i then Gone a v Detached else Held a v.
Proof.
  intros V T. inversion T; subst. inversion H0; subst.
  exists a,v. split; [congruence|]. split; [|apply here].
  cbn [active update]. rewrite Nat.eqb_refl.
  destruct (active s (home i)) eqn:Z; [|reflexivity].
  destruct (drained _ _ V Z ltac:(rewrite <- H2; exact I)) as [_ (b & x & E)].
  congruence.
Qed.

(* Task.wait sees completion only after dispatcher notification.
   This is the waiter's queue projection, with no helper scheduled
   as an ordinary runnable coroutine. *)
Theorem observed es u i a v :
  trace initial es u -> at_job u i = Held a v ->
  detached i = false /\ log i es = completed a v.
Proof.
  intros T E. destruct (sound _ _ _ empty T) as (_ & _ & _ & C). specialize (C i).
  pose proof (milestones _ _ _ i T) as H. rewrite E in C,H. split; [exact C|symmetry; exact H].
Qed.

Theorem notify root p q wait d f out x s i u :
  step s i Retire u -> detached i = false ->
  Scheduler.reachable root (Scheduler.At p q wait d f) ->
  let test := TaskWait.matches (block i) in
  Scheduler.wake_order q (map fst (ChannelSelect.ready test wait)) out ->
  In x wait -> TaskWait.watches (block i) x ->
  (exists a v, at_job s i = Durable a v /\ at_job u i = Held a v) /\
  count_occ Nat.eq_dec out (fst x) = 1 /\
  forall next, ChannelSelect.absent (fst x)
    (ChannelSelect.ready next (ChannelSelect.remain test wait)).
Proof.
  intros T D W test O X K. split.
  - inversion T; subst. inversion H0; subst. rewrite here,D. eauto.
  - apply TaskWait.exact_match in K. exact (TaskWait.wake_once _ _ _ _ _ _ _ _ _ W O X K).
Qed.

Theorem join_result es u i a v written moved :
  trace initial es u -> at_job u i = Gone a v Joined ->
  TaskWait.history R (TaskWait.Stored R v) 0 written moved ->
  log i es = completed a v ++ [Join v] /\ written = [v] /\ moved = [] /\
  TaskWait.history R (TaskWait.Consumed R) 0 written [v].
Proof.
  intros T E H. split; [exact (proj1 (terminal _ _ _ _ _ _ T E))|].
  destruct (TaskWait.conservation _ _ _ _ _ H) as [-> ->].
  split; [reflexivity|]. split; [reflexivity|]. now apply TaskWait.Join.
Qed.
End Protocol.
