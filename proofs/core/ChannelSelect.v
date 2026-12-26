(* One cooperative worker. Different arm IDs can name the same channel.
   The clock sample may differ per poll. Deadlines are fixed at preparation. *)
From Stdlib Require Import List Arith Bool Lia Permutation ZArith.
Require Import Channel.
Import ListNotations.

Inductive target := Read (key : nat) | Timer (deadline : Z).
Record arm := Arm { id : nat; on : target }.
Record context := Cx { keys : list (option nat); earliest : option Z }.
Definition fresh := Cx [] None.
Definition register c a :=
  match on a with
  | Read i => Cx (Some i::keys c) (earliest c)
  | Timer d => Cx (None::keys c) (Some (match earliest c with None => d | Some e => Z.min d e end))
  end.

Definition bank := nat -> pool.
Inductive answer := Item (x : token) | Closed | Elapsed | Canceled.
Inductive decision := Winner (a : arm) (r : answer) | Waiting (c : context).

Section Round.
Variable now : nat -> Z.
Variable canceled : bool.
Implicit Types (s t : bank) (a : arm).

Definition poll s a : option answer * bank :=
  if canceled then (Some Canceled,s) else
  match on a with
  | Timer d => (if Z.leb d (now (id a)) then Some Elapsed else None,s)
  | Read i =>
      match try_recv (chan (s i)) with
      | (Got x,u) => (Some (Item x), fun j => if j =? i then Pool u (pending (s i)) else s j)
      | (Drained,_) => (Some Closed,s)
      | _ => (None,s)
      end
  end.

Fixpoint polls s c order : decision * bank :=
  match order with
  | [] => (Waiting c,s)
  | a::rest =>
      match poll s a with
      | (Some r,t) => (Winner a r,t)
      | (None,t) => polls t (register c a) rest
      end
  end.

Lemma no_commit s a t : poll s a = (None,t) -> t = s.
Proof.
  unfold poll. destruct canceled; [discriminate|]. destruct (on a).
  - destruct (try_recv _) as [[] u]; congruence.
  - congruence.
Qed.

(* Every preceding poll was a miss on exactly the original state.
   Only the winner was committed. The suffix was never polled. *)
Theorem round_exact s c order d t :
  polls s c order = (d,t) ->
  let missed := fun a => poll s a = (None,s) in
  match d with
  | Waiting w => t = s /\ w = fold_left register order c /\ Forall missed order
  | Winner a r => exists pre post, order = pre ++ a::post /\
        Forall missed pre /\ poll s a = (Some r,t)
  end.
Proof.
  revert c. induction order as [|a rest IH]; intros c H; cbn [polls] in H.
  - injection H as <- <-. repeat constructor.
  - destruct (poll s a) as [[r|] u] eqn:P.
    + injection H as <- <-. exists [],rest. auto.
    + apply no_commit in P as E. subst u. specialize (IH _ H).
      destruct d as [b r|w].
      * destruct IH as (pre & post & -> & F & Q). exists (a::pre),post. auto.
      * destruct IH as [-> [-> F]]. repeat split. now constructor.
Qed.

Theorem winner_once s arms order a r t :
  Permutation arms order -> NoDup (map id arms) ->
  polls s fresh order = (Winner a r,t) ->
  exists pre post, order = pre ++ a::post /\ ~ In (id a) (map id (pre ++ post)) /\
    Forall (fun b => poll s b = (None,s)) pre /\ poll s a = (Some r,t).
Proof.
  intros P U H. destruct (round_exact _ _ _ _ _ H) as (pre & post & -> & F & Q).
  pose proof (Permutation_NoDup (Permutation_map id P) U) as D.
  rewrite map_app in D. exists pre,post. rewrite map_app.
  split; [reflexivity|]. split; [now apply NoDup_remove_2|auto].
Qed.

Definition effects j d :=
  match d with
  | Winner (Arm _ (Read i)) (Item x) => if j =? i then [Attempt (Got x)] else []
  | _ => []
  end.

(* Project a round onto any one channel, counting just the committed
   dequeue. In particular timers, closed, canceled and pending do nothing. *)
Theorem round_effect s order d t j n :
  polls s fresh order = (d,t) ->
  interleave n (s j) (effects j d) (t j) /\
  (effects j d = [] -> t j = s j) /\ (canceled = true -> t j = s j).
Proof.
  intro H. pose proof (round_exact _ _ _ _ _ H) as X.
  destruct d as [[a [i|due]] r|c].
  3: { destruct X as [-> _]. split; [constructor|auto]. }
  all: destruct X as (pre & post & _ & _ & P); unfold poll in P; cbn [on] in P;
    destruct canceled; try (injection P as <- <-; split; [constructor|auto]).
  2: { destruct (Z.leb _ _) in P; [injection P as <- <-; split; [constructor|auto]|discriminate]. }
  destruct (try_recv (chan (s i))) as [e u] eqn:R. destruct e; try discriminate.
  2: { injection P as <- <-. split; [constructor|auto]. }
  injection P as <- <-. cbn [effects]. destruct (j =? i) eqn:J.
  - apply Nat.eqb_eq in J. subst j. split; [|intuition discriminate].
    destruct (s i) as [q ps]. cbn in *. econstructor; [apply Local|constructor].
    pose proof (Receive n q) as Step. now rewrite R in Step.
  - split; [constructor|auto].
Qed.
End Round.

(* Between rounds another task may send, close, receive or retry. A
   wake reserves nothing. Each new round starts from a fresh context. *)
Inductive history (cap : nat -> nat) : bank -> (nat -> list action) -> bank -> Prop :=
| Start s : history cap s (fun _ => []) s
| Select s acts t now cancel arms order d u :
    history cap s acts t -> NoDup (map id arms) -> Permutation arms order ->
    polls now cancel t fresh order = (d,u) ->
    history cap s (fun j => acts j ++ effects j d) u
| Between s acts t extra u :
    history cap s acts t -> (forall j, interleave (cap j) (t j) (extra j) (u j)) ->
    history cap s (fun j => acts j ++ extra j) u.

Lemma chain n s acts t more u :
  interleave n s acts t -> interleave n t more u -> interleave n s (acts ++ more) u.
Proof.
  intros H. induction H; cbn; [auto|]. intro T. econstructor; eauto.
Qed.

Theorem project cap s acts t j :
  history cap s acts t -> interleave (cap j) (s j) (acts j) (t j).
Proof.
  intro H. induction H as [s|s acts t now cancel arms order d u H IH U P R|s acts t extra u H IH B].
  - constructor.
  - eapply chain; [exact IH|]. exact (proj1 (round_effect _ _ _ _ _ _ _ _ R)).
  - eapply chain; eauto.
Qed.

Theorem select_conservation cap s acts t j :
  history cap s acts t -> safe (cap j) (s j) ->
  safe (cap j) (t j) /\ Permutation (total (s j)) (total (t j)) /\
  let es := flat_map observed (acts j) in
  queue (chan (s j)) ++ flat_map sent es = flat_map received es ++ queue (chan (t j)).
Proof. intros H. exact (blocking_conservation _ _ _ _ (project _ _ _ _ j H)). Qed.

(* Count each distinct channel once even if several arms poll its key. *)
Corollary owners cap s acts t ids :
  history cap s acts t -> (forall j, In j ids -> safe (cap j) (s j)) ->
  let before := flat_map (fun j => total (s j)) ids in
  let final := flat_map (fun j => total (t j)) ids in
  Permutation before final /\ (NoDup before -> NoDup final).
Proof.
  intros H V before final. enough (P : Permutation before final)
    by (split; [exact P|now apply Permutation_NoDup]).
  unfold before, final. clear before final. induction ids as [|j ids IH]; cbn; [constructor|].
  apply Permutation_app.
  - exact (proj1 (proj2 (select_conservation _ _ _ _ _ H (V j (or_introl eq_refl))))).
  - apply IH. intros k I. apply V. now right.
Qed.

(* A readable key or an observation of the current clock. *)
Definition matches c signal :=
  match signal with
  | Read i => existsb (fun k => match k with Some j => Nat.eqb i j | None => false end) (keys c)
  | Timer time => match earliest c with None => false | Some d => Z.leb d time end
  end.

Lemma add_request c a signal :
  matches (register c a) signal = true <->
  matches c signal = true \/ matches (register fresh a) signal = true.
Proof.
  destruct a as [n [i|d]], signal as [k|time], c as [ks [e|]];
    cbn [register matches fresh keys earliest on existsb];
    rewrite ?orb_true_iff, ?Z.leb_le; intuition try discriminate; lia.
Qed.

Lemma requests order c signal :
  matches (fold_left register order c) signal = true <->
  matches c signal = true \/ exists a, In a order /\ matches (register fresh a) signal = true.
Proof.
  revert c. induction order as [|a rest IH]; intro c; cbn [fold_left In].
  - split; [now left|intros [M|[b [[] _]]]; assumption].
  - rewrite IH, add_request. split.
    + intros [[M|M]|(b & I & M)]; [now left|right; exists a; auto|right; exists b; auto].
    + intros [M|(b & [<-|I] & M)]; [left; now left|left; now right|right; exists b; auto].
Qed.

(* The chosen descriptor moves to the end of the unpolled prefix.
   Each miss overwrites its key field, including null for a timer. *)
Definition recorded a := match on a with Read i => Some i | Timer _ => None end.

Lemma key_array order c :
  keys (fold_left register order c) = rev (map recorded order) ++ keys c.
Proof.
  revert c. induction order as [|a rest IH]; intro c; cbn [fold_left rev map]; [reflexivity|].
  rewrite IH, <- app_assoc. f_equal. destruct a as [n [i|d]]; reflexivity.
Qed.

Theorem waiting_exact now cancel s arms order c t signal :
  Permutation arms order -> polls now cancel s fresh order = (Waiting c,t) ->
  t = s /\ keys c = rev (map recorded order) /\ (matches c signal = true <->
    exists a, In a arms /\ matches (register fresh a) signal = true).
Proof.
  intros P R. destruct (round_exact _ _ _ _ _ _ _ R) as [-> [-> _]]. split; [reflexivity|].
  split; [now rewrite key_array, app_nil_r|].
  rewrite requests. assert (F : matches fresh signal = false) by (destruct signal; reflexivity).
  rewrite F. split.
  - intros [E|(a & I & M)]; [discriminate|]. exists a. split; [|exact M].
    exact (Permutation_in _ (Permutation_sym P) I).
  - intros (a & I & M). right. exists a. split; [|exact M]. exact (Permutation_in _ P I).
Qed.

(* One waiting-list record per task. Filtering abstracts the scheduler's
   single pass. The predicate can test a key, time or cancellation. *)
Definition waiter := (nat * context)%type.

(* The scheduler resets its cached deadline before scanning. Only tasks
   still parked after this pass contribute to the next expiry. *)
Definition include_deadline (d : option Z) (w : waiter) :=
  match earliest (snd w),d with
  | None,_ => d | Some e,None => Some e | Some e,Some x => Some (Z.min e x)
  end.
Definition due (d : option Z) time :=
  match d with None => False | Some e => (e <= time)%Z end.

Theorem alarm_exact q time :
  due (fold_left include_deadline q None) time <->
  exists w, In w q /\ matches (snd w) (Timer time) = true.
Proof.
  enough (H : forall d, due (fold_left include_deadline q d) time <->
      due d time \/ exists w, In w q /\ matches (snd w) (Timer time) = true).
  { specialize (H None). cbn [due] in H. tauto. }
  induction q as [|w rest IH]; intro d; cbn [fold_left In].
  - split; [now left|intros [D|[x [[] _]]]; assumption].
  - rewrite IH. assert (A : due (include_deadline d w) time <->
        due d time \/ matches (snd w) (Timer time) = true).
    { unfold include_deadline, matches. destruct d, (earliest (snd w)); cbn [due];
        rewrite ?Z.leb_le; intuition try discriminate; lia. }
    rewrite A. split.
    + intros [[D|D]|(x & I & D)]; [now left|right; exists w; auto|right; exists x; auto].
    + intros [D|(x & [<-|I] & D)]; [left; now left|left; now right|right; exists x; auto].
Qed.
Definition publish (q : list waiter) task d (has_else : bool) :=
  match d,has_else with Waiting c,false => q ++ [(task,c)] | _,_ => q end.
Definition ready (test : waiter -> bool) q := filter test q.
Definition remain (test : waiter -> bool) q := filter (fun w => negb (test w)) q.
Definition absent task (q : list waiter) := ~ In task (map fst q).

Lemma filtered task q test : absent task q -> absent task (filter test q).
Proof.
  intros H I. apply H. apply in_map_iff in I as [w [E W]].
  apply filter_In in W as [W _]. apply in_map_iff. eauto.
Qed.

Theorem completed_clean task q d has_else :
  absent task q -> (has_else = true \/ exists a r, d = Winner a r) ->
  publish q task d has_else = q /\ forall test, absent task (ready test (publish q task d has_else)).
Proof.
  intros H Done. assert (E : publish q task d has_else = q).
  { destruct Done as [->|(a & r & ->)]; [destruct d|]; reflexivity. }
  rewrite E. split; [reflexivity|]. intro test. now apply filtered.
Qed.

(* The task can lie anywhere in the queue when a notification arrives.
   Duplicated keys and simultaneous readiness still wake it exactly once. *)
Theorem wake_once task pre post c test :
  absent task (pre ++ post) -> test (task,c) = true ->
  let q := pre ++ (task,c)::post in
  count_occ Nat.eq_dec (map fst (ready test q)) task = 1 /\
  absent task (remain test q) /\ forall next, absent task (ready next (remain test q)).
Proof.
  intros H Hit q. unfold q, ready, remain. rewrite !filter_app. cbn [filter]. rewrite Hit.
  cbn [negb]. assert (Gone : absent task
      (filter (fun w => negb (test w)) pre ++ filter (fun w => negb (test w)) post)).
  { rewrite <- filter_app. now apply filtered. }
  split; [|split; [exact Gone|intro next; now apply filtered]].
  pose proof (filtered _ _ test H) as No. unfold absent in No.
  apply (proj1 (count_occ_not_In Nat.eq_dec _ _)) in No.
  rewrite filter_app, map_app, count_occ_app in No.
  rewrite map_app, count_occ_app. cbn [map fst count_occ].
  destruct (Nat.eq_dec task task); [lia|congruence].
Qed.

(* After a wake, a retry replaces every old registration with just this
   round's context, or with nothing on completion or else. *)
Corollary retry_clean q task c test now cancel s order d t has_else :
  absent task q -> test (task,c) = true ->
  polls now cancel s fresh order = (d,t) ->
  let next := remain test (publish q task (Waiting c) false) in
  absent task next /\
  match d,has_else with
  | Waiting _,false => publish next task d has_else =
      next ++ [(task,fold_left register order fresh)]
  | _,_ => forall event, absent task (ready event (publish next task d has_else))
  end.
Proof.
  intros Free Hit R next.
  destruct (wake_once task q [] c test ltac:(now rewrite app_nil_r) Hit) as [_ [Gone Clean]].
  split; [exact Gone|]. destruct d as [a r|w]; [exact Clean|].
  destruct has_else; [exact Clean|].
  destruct (round_exact _ _ _ _ _ _ _ R) as [_ [-> _]]. reflexivity.
Qed.
