(* One cooperative scheduler and a fixed mutex-protected file pool.
   The serial is a ghost invocation ID. A kernel hint carries no ID.
   File handles and write sources are shared. Read destinations are exclusive. *)
From Stdlib Require Import List Arith Lia Bool.
Require ChannelSelect Scheduler TaskWait.
Import ListNotations.

Inductive operation := PositionalRead | StreamRead | StreamWrite.
Record call := Request {
  serial : nat; task : nat; file : nat; ticket : nat;
  op : operation; base : nat; size : nat
}.
Definition same (x y : call) : {x = y} + {x <> y}.
Proof. decide equality; try apply Nat.eq_dec; decide equality. Defined.

(* A result denotes the exact byte count or error. A canceled caller
   may discard it despite bytes already read into memory or written out. *)
Inductive result := Bytes (n : nat) | Error.
Inductive work := Queued | Running (helper : nat) | Done (r : result).
Inductive phase :=
| New | Trying | Capacity
| Posted (slot : nat) (parked : bool) (status : work)
| Ready (r : result)
| Returned (receipt : option result) (canceled : bool).

Definition table := call -> phase.
Definition initial : table := fun _ => New.
Definition put (s : table) i value : table := fun j => if same j i then value else s j.

Inductive resource := Owner (x : nat) | Buffer (i : call) | Ticket (x : nat)
                    | Shared (task fd : nat) | Slot (n : nat) | Helper (h : nat).
(* Half-open intervals in a common byte address space. *)
Definition overlaps i j :=
  exists x, base i <= x < base i + size i /\ base j <= x < base j + size j.
Definition conflict r q :=
  match r, q with
  | Buffer i, Buffer j =>
      overlaps i j /\ (op i <> StreamWrite \/ op j <> StreamWrite)
  | _, _ => r = q
  end.
Lemma symmetric r q : conflict r q -> conflict q r.
Proof.
  destruct r,q; cbn; try congruence.
  intros [[x [A B]] D]. split; [exists x; auto|tauto].
Qed.

Definition borrowed i := [Owner (task i); Buffer i; Shared (task i) (file i)].
Definition loans i := Ticket (ticket i) :: borrowed i.
Definition holds i p :=
  match p with
  | New | Returned _ _ => []
  | Posted n _ (Running h) => Helper h :: Slot n :: loans i
  | Posted n _ _ => Slot n :: loans i
  | Ready _ => loans i
  | Trying | Capacity => borrowed i
  end.
Definition bounded r := match r with Slot n | Helper n => n < 16 | _ => True end.
Definition free (s : table) r :=
  forall i q, In q (holds i (s i)) -> ~ conflict r q.
Definition valid (s : table) := forall i r, In r (holds i (s i)) ->
  bounded r /\ forall j q, In q (holds j (s j)) -> conflict r q -> i = j.

Inductive mark :=
| Submit | Claim | Publish (r : result) | Wake (r : result)
| Return (answer : option result).

(* One linearization point per slot transition. Helpers can finish
   before Park. Only the scheduler collects, after Park. A hint may
   prompt a scan at any time but is never a completion credential. *)
Inductive move (s : table) (i : call) : phase -> option mark -> phase -> Prop :=
| Enter : (forall r, In r (borrowed i) -> free s r) -> move s i New None Trying
| Full : (forall n, n < 16 -> ~ free s (Slot n)) -> move s i Trying None Capacity
| Retry : move s i Capacity None Trying
| Abort (canceled : bool) :
    move s i Trying (Some (Return (if canceled then None else Some Error)))
         (Returned None canceled)
| Post n : n < 16 -> free s (Slot n) -> free s (Ticket (ticket i)) ->
    move s i Trying (Some Submit) (Posted n false Queued)
| Park n w : move s i (Posted n false w) None (Posted n true w)
| Take n b h : h < 16 -> free s (Helper h) ->
    move s i (Posted n b Queued) (Some Claim) (Posted n b (Running h))
| Finish n b h r :
    move s i (Posted n b (Running h)) (Some (Publish r)) (Posted n b (Done r))
| Collect n r :
    move s i (Posted n true (Done r)) (Some (Wake r)) (Ready r)
| Resume r (canceled : bool) :
    move s i (Ready r) (Some (Return (if canceled then None else Some r)))
         (Returned (Some r) canceled).

Inductive step : table -> call -> option mark -> table -> Prop :=
| Act s i e p : move s i (s i) e p -> step s i e (put s i p)
| Hint s i : step s i None s.

Inductive trace : table -> list (call * option mark) -> table -> Prop :=
| Stay s : trace s [] s
| Next s i e u es v : step s i e u -> trace u es v -> trace s ((i,e)::es) v.

Lemma put_here s i x : put s i x i = x.
Proof. unfold put. destruct (same i i); congruence. Qed.

Lemma put_other s i x j : j <> i -> put s i x j = s j.
Proof. unfold put. destruct (same j i); congruence. Qed.

Lemma acquired s i p e q r :
  move s i p e q -> In r (holds i q) ->
  In r (holds i p) \/ (bounded r /\ free s r).
Proof.
  intros M I. destruct M; cbn [holds In] in *; try tauto.
  - right. split; [|now apply H]. unfold borrowed in I. cbn in I.
    destruct I as [<-|[<-|[<-|[]]]]; constructor.
  - destruct I as [<-|[<-|I]]; [right; now split|right; now split|now left].
  - destruct I as [<-|I]; [right; now split|now left].
Qed.

Lemma preserves s i e u : valid s -> step s i e u -> valid u.
Proof.
  intros V A. destruct A as [s i e p M|]; [|exact V].
  assert (K : forall r, In r (holds i p) ->
      bounded r /\ forall j q, In q (holds j (s j)) -> conflict r q -> i = j).
  { intros r R. destruct (acquired _ _ _ _ _ _ M R) as [Old|[B F]].
    - exact (V _ _ Old).
    - split; [exact B|]. intros j q L C. contradiction (F j q L C). }
  intros x r X. unfold put in X |- *. destruct (same x i) as [->|D].
  - split; [exact (proj1 (K _ X))|]. intro y. destruct (same y i) as [->|]; auto.
    exact (proj2 (K _ X) _).
  - split; [exact (proj1 (V _ _ X))|]. intro y. destruct (same y i) as [->|].
    + intros q Y C. symmetry. exact (proj2 (K _ Y) _ _ X (symmetric _ _ C)).
    + exact (proj2 (V _ _ X) _).
Qed.

Theorem exclusive es u : trace initial es u -> valid u.
Proof.
  assert (V : valid initial) by (intros i r; contradiction).
  revert V. generalize initial. intros s H T. induction T; eauto using preserves.
Qed.

(* Distinct live requests may overlap exactly when both lend
   immutable source bytes. Shared sources permit arbitrary subranges. *)
Theorem share_sources i j :
  overlaps i j ->
  (~ conflict (Buffer i) (Buffer j) <-> op i = StreamWrite /\ op j = StreamWrite).
Proof. intro H. cbn. destruct (op i), (op j); intuition congruence. Qed.

Theorem overlap_safe es s i j :
  trace initial es s -> i <> j ->
  In (Buffer i) (holds i (s i)) -> In (Buffer j) (holds j (s j)) ->
  overlaps i j -> op i = StreamWrite /\ op j = StreamWrite.
Proof.
  intros T D I J O. apply (proj1 (share_sources _ _ O)).
  intro C. exact (D (proj2 (exclusive _ _ T _ _ I) _ _ J C)).
Qed.

(* Project an arbitrary interleaving to one invocation. A phase records
   exactly the externally relevant milestones already passed. *)
Fixpoint log i (es : list (call * option mark)) :=
  match es with
  | [] => []
  | (j,Some e)::rest => if same i j then e::log i rest else log i rest
  | (_,None)::rest => log i rest
  end.

Definition delivered r := [Submit; Claim; Publish r; Wake r].
Definition prefix p :=
  match p with
  | New | Trying | Capacity => []
  | Posted _ _ Queued => [Submit]
  | Posted _ _ (Running _) => [Submit; Claim]
  | Posted _ _ (Done r) => [Submit; Claim; Publish r]
  | Ready r => delivered r
  | Returned None c => [Return (if c then None else Some Error)]
  | Returned (Some r) c => delivered r ++ [Return (if c then None else Some r)]
  end.

Lemma effect s j e u i :
  step s j e u ->
  prefix (u i) = prefix (s i) ++ log i [(j,e)].
Proof.
  intro A. destruct A as [s j e p M|]; [|now rewrite app_nil_r].
  destruct (same i j) as [->|D].
  - rewrite put_here. revert M. generalize (s j). intros old L. destruct L;
      cbn [log]; try (destruct (same j j); [reflexivity|contradiction]).
    destruct w; reflexivity.
  - rewrite put_other by exact D. destruct e; cbn [log]; [destruct (same i j); [contradiction|]|];
      now rewrite app_nil_r.
Qed.

Theorem milestones s es u i :
  trace s es u -> prefix (u i) = prefix (s i) ++ log i es.
Proof.
  induction 1 as [s|s j e v es u A T IH]; [now rewrite app_nil_r|].
  rewrite IH, (effect _ _ _ _ i A), <- app_assoc. destruct e; cbn [log]; [destruct (same i j)|];
    reflexivity.
Qed.

Theorem terminal es u i receipt canceled :
  trace initial es u -> u i = Returned receipt canceled ->
  log i es = match receipt with
    | None => [Return (if canceled then None else Some Error)]
    | Some r => [Submit; Claim; Publish r; Wake r; Return (if canceled then None else Some r)]
    end.
Proof.
  intros T E. pose proof (milestones _ _ _ i T) as H. rewrite E in H.
  destruct receipt; symmetry; exact H.
Qed.

(* Logical slots are permits held across both FIFOs and running work. *)
Theorem capacity s ids slots :
  valid s -> NoDup ids ->
  Forall2 (fun i n => In (Slot n) (holds i (s i))) ids slots ->
  NoDup slots /\ length ids <= 16.
Proof.
  intros V D P. enough (N : NoDup slots).
  { split; [exact N|]. assert (L : length ids = length slots).
    { clear D N. induction P; cbn; congruence. }
    rewrite L. change (length slots <= 16).
    assert (I : incl slots (seq 0 16)).
    { clear D N L. induction P; [intros n []|]. intros n [<-|K].
      - apply in_seq. pose proof (proj1 (V _ _ H)). cbn [bounded] in *. lia.
      - exact (IHP _ K). }
    pose proof (NoDup_incl_length N I). now rewrite length_seq in H. }
  induction P as [|i n ids slots R P IH]; [constructor|].
  inversion D as [|? ? F T]; subst. constructor; [|now apply IH].
  intro I. apply F. clear IH D T F. induction P; [contradiction|].
  destruct I as [<-|I]; [left; symmetry; exact (proj2 (V _ _ R) _ _ H eq_refl)|right; auto].
Qed.

(* A cancellation request cannot make a posted call terminal until
   the helper has published and the scheduler has collected it. *)
Theorem pinned s es u i n b w :
  trace s es u -> s i = Posted n b w ->
  incl (loans i) (holds i (u i)) \/
  exists r c, u i = Returned (Some r) c /\ In (Wake r) (log i es).
Proof.
  intros T A. pose proof (milestones _ _ _ i T) as E. rewrite A in E.
  destruct (u i) as [| | |m a k|r|[r|] c].
  - destruct w; discriminate.
  - destruct w; discriminate.
  - destruct w; discriminate.
  - left. destruct k; cbn [holds]; apply incl_tl; try apply incl_refl;
      apply incl_tl; apply incl_refl.
  - left. apply incl_refl.
  - right. exists r,c. split; [reflexivity|].
    destruct w; cbn [prefix delivered app] in E; injection E; intros; subst;
      match goal with H : _ = log i es |- _ => rewrite <- H end; cbn; auto.
  - destruct w; discriminate.
Qed.

Definition closeable (s : table) fd :=
  forall j owner, ~ In (Shared owner fd) (holds j (s j)).

Theorem retained s es u i n b w :
  trace s es u -> s i = Posted n b w ->
  (forall rec c, u i <> Returned rec c) ->
  ~ closeable u (file i) /\ In (Buffer i) (holds i (u i)) /\
  In (Ticket (ticket i)) (holds i (u i)).
Proof.
  intros T A R. destruct (pinned _ _ _ _ _ _ _ T A) as [L|(r & c & E & _)].
  - split.
    + intro C. apply (C i (task i)), L. cbn [loans borrowed In]. auto.
    + split; apply L; cbn [loans borrowed In]; auto.
  - contradiction (R _ _ E).
Qed.

Theorem reserved s es u i n b w :
  trace s es u -> s i = Posted n b w ->
  (exists a k, u i = Posted n a k /\ (b = true -> a = true)) \/
  exists r, In (Wake r) (log i es).
Proof.
  intros T. revert b w. induction T as [s|s j e v es u A T IH]; intros b w E.
  - left. exists b,w. auto.
  - destruct A as [s j e p M|s j]; [|exact (IH b w E)].
    destruct (same i j) as [<-|D].
    + rewrite E in M. inversion M; subst; cbn [log];
        try (destruct (same i i); [|contradiction]).
      * destruct (IH true w (put_here _ _ _)) as [(a & k & U & P)|I].
        -- left. exists a,k. auto.
        -- now right.
      * destruct (IH b (Running h) (put_here _ _ _)) as [K|[r R]];
          [now left|right; exists r; now right].
      * destruct (IH b (Done r) (put_here _ _ _)) as [K|[z R]];
          [now left|right; exists z; now right].
      * right. exists r. now left.
    + specialize (IH b w ltac:(now rewrite put_other by exact D)).
      destruct e; cbn [log]; [destruct (same i j); [contradiction|]|]; exact IH.
Qed.

Theorem wake_current s i r u :
  step s i (Some (Wake r)) u ->
  (exists n, s i = Posted n true (Done r)) /\ u i = Ready r /\
  forall j, j <> i -> u j = s j.
Proof.
  intro T. inversion T; subst. inversion H; subst. split; [eauto|].
  split; [apply put_here|exact (put_other _ _ _)].
Qed.

(* Even an immediately completed call is durable before its caller
   reaches Park. No notification is needed to make the job collectible. *)
Theorem early s i n h r :
  s i = Posted n false (Running h) ->
  exists done parked ready,
    step s i (Some (Publish r)) done /\ done i = Posted n false (Done r) /\
    step done i None parked /\ parked i = Posted n true (Done r) /\
    step parked i (Some (Wake r)) ready /\ ready i = Ready r.
Proof.
  intro A. exists (put s i (Posted n false (Done r))).
  eexists. eexists. split; [apply Act; rewrite A; apply Finish|].
  split; [apply put_here|]. split; [apply Act; rewrite put_here; apply Park|].
  split; [apply put_here|]. split; [apply Act; rewrite put_here; apply Collect|apply put_here].
Qed.

Theorem durable s es u i n b r :
  trace s es u -> s i = Posted n b (Done r) ->
  (exists a, u i = Posted n a (Done r) /\ (b = true -> a = true)) \/
  In (Wake r) (log i es).
Proof.
  intros T. revert b. induction T as [s|s j e v es u A T IH]; intros b E.
  - left. exists b. auto.
  - destruct A as [s j e p M|s j]; [|exact (IH b E)].
    destruct (same i j) as [<-|D].
    + rewrite E in M. inversion M; subst.
      * destruct (IH true (put_here _ _ _)) as [(a & U & P)|I].
        -- left. exists a. auto.
        -- now right.
      * right. cbn [log]. destruct (same i i); [now left|contradiction].
    + specialize (IH b ltac:(now rewrite put_other by exact D)).
      destruct e; cbn [log]; [destruct (same i j); [contradiction|]|]; exact IH.
Qed.

(* An old invocation is inert through arbitrary later calls, including
   ones reusing the same stack ticket, task, data and pool slot. *)
Theorem retired s es u i receipt c :
  trace s es u -> s i = Returned receipt c ->
  u i = Returned receipt c /\ log i es = [].
Proof.
  induction 1 as [s|s j e v es u A T IH]; intro E; [auto|].
  destruct A as [s j e p M|s j]; [|exact (IH E)].
  destruct (same i j) as [<-|D]; [rewrite E in M; inversion M|].
  specialize (IH ltac:(now rewrite put_other by exact D)).
  destruct e; cbn [log]; [destruct (same i j); [contradiction|]|]; exact IH.
Qed.

(* The dispatcher's matching stack key identifies exactly this owner
   in the scheduler projection. No helper changes an intrusive queue. *)
Theorem dispatch root p q wait d f test out c s i r u :
  step s i (Some (Wake r)) u ->
  Scheduler.reachable root (Scheduler.At p q wait d f) ->
  Scheduler.wake_order q (map fst (ChannelSelect.ready test wait)) out ->
  In (task i,c) wait -> test (task i,c) = true ->
  u i = Ready r /\ count_occ Nat.eq_dec out (task i) = 1 /\
  forall next, ChannelSelect.absent (task i)
    (ChannelSelect.ready next (ChannelSelect.remain test wait)).
Proof.
  intros A R O I M. split; [exact (proj1 (proj2 (wake_current _ _ _ _ A)))|].
  exact (TaskWait.wake_once _ _ _ _ _ _ _ _ _ R O I M).
Qed.

(* Writer.write_all takes one Return payload per physical attempt.
   None denotes cancellation, even if Publish reported some bytes.
   Synchronous attempts supply the same counts or errors directly. *)
Definition reply := option result.
Definition advance total pos (a : reply) :=
  match a with
  | Some (Bytes n) =>
      if (0 <? n) && (n <=? total-pos) then Some (pos+n) else None
  | _ => None
  end.

Theorem validated total pos a next :
  advance total pos a = Some next <->
  exists n, a = Some (Bytes n) /\ 0 < n <= total-pos /\ next = pos+n.
Proof.
  split.
  - destruct a as [[n|]|]; cbn [advance]; try discriminate.
    destruct (Nat.ltb_spec 0 n), (Nat.leb_spec n (total-pos)); try discriminate.
    intro E. injection E as E. exists n. auto.
  - intros [n [-> [[P B] ->]]]. cbn [advance].
    rewrite (proj2 (Nat.ltb_lt _ _) P), (proj2 (Nat.leb_le _ _) B). reflexivity.
Qed.

Fixpoint attempts total pos (answers : list reply) : list (nat * reply) :=
  match answers with
  | [] => []
  | a::rest =>
      if pos <? total then
        (pos,a) :: match advance total pos a with
                   | None => []
                   | Some next => attempts total next rest
                   end
      else []
  end.

(* The preceding attempts acknowledge a contiguous source prefix.
   A failed, canceled, zero or out-of-range result is always last. *)
Inductive prefix_of (total : nat) : nat -> list (nat * reply) -> nat -> Prop :=
| Empty pos : prefix_of total pos [] pos
| Extend pos n xs last :
    0 < n <= total-pos -> prefix_of total (pos+n) xs last ->
    prefix_of total pos ((pos,Some (Bytes n))::xs) last.

Theorem write_prefix total start answers before pos a after :
  attempts total start answers = before ++ (pos,a)::after ->
  prefix_of total start before pos /\ pos < total /\
  (advance total pos a = None -> after = []).
Proof.
  revert start before. induction answers as [|b answers IH]; intros start [|x before] E;
    cbn [attempts app] in E; try discriminate;
    destruct (Nat.ltb_spec start total); try discriminate; injection E as F G.
  - subst. split; [constructor|]. split; [assumption|].
    intro A. now rewrite A.
  - destruct (advance total start b) as [next|] eqn:B; [|destruct before; discriminate].
    apply validated in B as [n [-> [N ->]]]. subst x.
    specialize (IH _ _ G) as [P R]. split; [now apply Extend|exact R].
Qed.

(* A pooled advance can only come from one matching uncanceled
   publication and wake. Even a positive published count is ignored
   when cancellation wins at resume. *)
Theorem confirmed es s i a total pos next :
  trace initial es s -> size i = total-pos -> In (Return a) (log i es) ->
  advance total pos a = Some next ->
  exists n, 0 < n <= size i /\ next = pos+n /\ next <= total /\
    log i es = delivered (Bytes n) ++ [Return (Some (Bytes n))].
Proof.
  intros T B I A. apply validated in A as [n [-> [N E]]].
  exists n. split; [lia|]. split; [exact E|]. split; [lia|].
  pose proof (milestones _ _ _ i T) as P.
  change (prefix (s i) = log i es) in P. rewrite <- P in I |- *.
  destruct (s i) as [| | |k parked [|h|r]|r|[r|] [|]];
    cbn [prefix delivered app In] in *; intuition congruence.
Qed.

(* A short physical write can be visible while its count is suppressed
   by cancellation. The caller cannot retry the same suffix. *)
Theorem canceled_write es s i n total answers before pos a after :
  trace initial es s -> s i = Returned (Some (Bytes n)) true ->
  In (Return a) (log i es) ->
  attempts total 0 answers = before ++ (pos,a)::after ->
  prefix_of total 0 before pos /\ a = None /\ after = [].
Proof.
  intros T U I E. rewrite (terminal _ _ _ _ _ T U) in I.
  assert (a = None) by (cbn in I; intuition congruence). subst a.
  destruct (write_prefix _ _ _ _ _ _ _ E) as [P [_ F]].
  auto.
Qed.
