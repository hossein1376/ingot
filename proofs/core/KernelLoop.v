(* One SIMD loop with a common exit. State contains the lane's locals
   and any private effects. A pass evaluates the guard and, if taken,
   the body. It returns the back-edge bit and the updated state. *)
From Stdlib Require Import List Arith Lia Bool.
Import ListNotations.

Section Loop.
Context {State : Type} (pass : State -> bool * State) (suffix : State -> State).

Record lane := Lane {
  entered : bool;
  live : bool;
  value : State;
  calls : nat
}.

Definition initial (p : bool * State) := Lane (fst p) (fst p) (snd p) 0.
Definition emit s := Lane (entered s) (live s) (suffix (value s)) (S (calls s)).
Definition flush s := if entered s then emit s else s.

Definition tick (eager : bool) s :=
  if live s then
    let '(again,v) := pass (value s) in
    let t := Lane (entered s) again v (calls s) in
    if eager && negb again then emit t else t
  else s.

Fixpoint run eager n s :=
  match n with 0 => s | S m => run eager m (tick eager s) end.

Lemma frozen eager n s : live s = false -> run eager n s = s.
Proof.
  intro F. induction n; [reflexivity|]. cbn [run]. unfold tick. now rewrite F.
Qed.

(* Count back edges, so zero includes a guard that fails immediately. *)
Inductive exits : nat -> State -> State -> Prop :=
| Exit x y : pass x = (false,y) -> exits 0 x y
| Again k x y z : pass x = (true,y) -> exits k y z -> exits (S k) x z.

Theorem exit_saved k x y :
  exits k x y -> forall n, k < n ->
  run false n (initial (true,x)) = Lane true false y 0 /\
  run true n (initial (true,x)) = Lane true false (suffix y) 1.
Proof.
  intro H. induction H as [x y E|k x y z E H IH]; intros [|n] N; try lia.
  - cbn [run initial tick fst snd live value entered calls]. rewrite E.
    rewrite !frozen by reflexivity. auto.
  - cbn [run initial tick fst snd live value entered calls]. rewrite E.
    exact (IH n ltac:(lia)).
Qed.

Theorem inactive n x :
  run false n (initial (false,x)) = initial (false,x) /\
  run true n (initial (false,x)) = initial (false,x).
Proof. split; apply frozen; reflexivity. Qed.

(* At any common sweep count the eager state differs only by the
   suffix already performed by lanes that left the loop. *)
Lemma coupled n p :
  let d := run false n (initial p) in
  entered d = fst p /\ calls d = 0 /\
  run true n (initial p) = if live d then d else flush d.
Proof.
  revert p. induction n as [|n IH]; intros [[|] x]; try (repeat split; reflexivity).
  - cbn [run initial tick fst snd live value entered calls].
    destruct (pass x) as [[|] y].
    + exact (IH (true,y)).
    + rewrite !frozen by reflexivity. repeat split; reflexivity.
  - rewrite !frozen by reflexivity. repeat split; reflexivity.
Qed.

Fixpoint sweeps eager n batch :=
  match n with
  | 0 => batch
  | S m => sweeps eager m (map (tick eager) batch)
  end.
Definition batch eager n xs := sweeps eager n (map initial xs).

Lemma pointwise eager n xs :
  batch eager n xs = map (fun p => run eager n (initial p)) xs.
Proof.
  assert (F : forall lanes, sweeps eager n lanes = map (run eager n) lanes).
  { induction n; intro lanes; cbn [sweeps]; [now rewrite map_id|].
    now rewrite IHn, map_map. }
  unfold batch. now rewrite F, map_map.
Qed.

(* All lanes in a sweep share n, but may have taken different numbers
   of back edges. The barrier is precisely an empty live mask. *)
Theorem delay n xs :
  let old := batch true n xs in
  let delayed := batch false n xs in
  map live old = map live delayed /\
  map entered delayed = map fst xs /\
  (existsb live delayed = false ->
   old = map flush delayed /\ map calls old = map (fun p : bool * State => if fst p then 1 else 0) xs).
Proof.
  rewrite !pointwise. induction xs as [|p xs IH]; [repeat split; reflexivity|].
  cbn [map existsb] in *. destruct IH as [Mask [Entries Finish]].
  destruct (coupled n p) as [Entry [Count Old]]. rewrite Old.
  destruct (live (run false n (initial p))) eqn:L; cbn [orb].
  - split; [now rewrite L, Mask|]. split; [now rewrite Entry, Entries|discriminate].
  - rewrite Entry, Entries, Mask. split.
    + unfold flush. rewrite Entry. destruct (fst p); cbn [emit live]; now rewrite L.
    + split; [reflexivity|]. intro Done. destruct (Finish Done) as [Effects Once].
      split; [now rewrite Effects|]. unfold flush at 1. rewrite Entry, Once.
      destruct (fst p); cbn [emit calls]; now rewrite Count.
Qed.
End Loop.

(* One header and exit local written only at the unconditional latch.
   Rest includes all other live state, even effects of the final guard. *)
Section Split.
Context {Local Rest : Type}.
Variable pass : Local * Rest -> bool * (Local * Rest).
Variable suffix : Local * Rest -> Local * Rest.
Hypothesis latch_only : forall x y, pass x = (false,y) -> fst y = fst x.

(* The suffix sees saved. The loop reads recurrence instead of its first
   component. A lane missing the latch gets arbitrary recurrence bits. *)
Record carry := Carry { recurrence : Local; saved : @lane (Local * Rest) }.
Definition start p := Carry (fst (snd p)) (initial p).
Definition agrees c :=
  live (saved c) = true -> recurrence c = fst (value (saved c)).

Definition advance (unused : Local) c :=
  let s := saved c in
  if live s then
    let '(back,(v,rest)) := pass (recurrence c, snd (value s)) in
    let raw := if back then v else unused in
    let keep := if back then raw else fst (value s) in
    Carry raw (Lane (entered s) back (keep,rest) (calls s))
  else Carry unused s.

Lemma advance_exact unused c :
  agrees c ->
  saved (advance unused c) = tick pass suffix false (saved c) /\
  agrees (advance unused c).
Proof.
  destruct c as [r [entry active [x other] count]].
  unfold agrees, advance, tick. cbn [saved recurrence live value entered calls fst snd].
  destruct active; [|intros; split; [reflexivity|discriminate]].
  intro H. rewrite (H eq_refl).
  destruct (pass (x,other)) as [[|] [v rest]] eqn:P; [split; reflexivity|].
  pose proof (latch_only _ _ P) as E. cbn in E. subst v. split; [reflexivity|discriminate].
Qed.

Fixpoint split_run n (unused : nat -> Local) c :=
  match n with
  | 0 => c
  | S k => split_run k unused (advance (unused k) c)
  end.

Theorem split_saved n unused p :
  let c := split_run n unused (start p) in
  saved c = run pass suffix false n (initial p) /\
  (live (saved c) = true -> recurrence c = fst (value (saved c))).
Proof.
  assert (H : forall c, agrees c ->
    saved (split_run n unused c) = run pass suffix false n (saved c) /\
    agrees (split_run n unused c)).
  { induction n as [|k IH]; intros c A; [now split|].
    destruct (advance_exact (unused k) c A) as [E Next].
    cbn [split_run run]. rewrite <- E. now apply IH. }
  apply (H (start p)). intro. reflexivity.
Qed.

(* Every lane may have its own arbitrary sequence of unused values. *)
Theorem split_delay n (xs : list ((bool * (Local * Rest)) * (nat -> Local))) :
  let inputs := map fst xs in
  let out := map (fun p => saved (split_run n (snd p) (start (fst p)))) xs in
  let old := batch pass suffix true n inputs in
  out = batch pass suffix false n inputs /\
  map live old = map live out /\
  (existsb live out = false -> old = map (flush suffix) out).
Proof.
  intros inputs out old.
  assert (E : out = batch pass suffix false n inputs).
  { unfold inputs, out. rewrite pointwise, map_map.
    apply map_ext. intros [p unused]. exact (proj1 (split_saved n unused p)). }
  rewrite E. destruct (delay pass suffix n inputs) as [M [_ F]].
  split; [reflexivity|]. split; [exact M|]. intro Done. exact (proj1 (F Done)).
Qed.
End Split.
