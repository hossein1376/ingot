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
