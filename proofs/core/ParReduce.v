(* std.par.map_reduce on the remaining Chunks, numbered from zero.
   A tree records the calls and their argument order, independently of
   the result type. Nonempty inputs never use the supplied identity. *)
From Stdlib Require Import List Arith Lia Permutation.
Require KernelPool.
Import ListNotations.

Inductive tree := Leaf (i : nat) | Fork (left right : tree).
Inductive midpoint : nat -> nat -> tree -> Prop :=
| Single a : midpoint a 1 (Leaf a)
| Split a n l r : 2 <= n ->
    midpoint a (n / 2) l -> midpoint (a + n / 2) (n - n / 2) r ->
    midpoint a n (Fork l r).

Theorem canonical a n : 0 < n -> exists! t, midpoint a n t.
Proof.
  revert a. induction n as [n IH] using lt_wf_ind. intros a N.
  destruct (Nat.eq_dec n 1) as [->|B].
  - exists (Leaf a). split; [constructor|]. intros t M. inversion M; subst; [reflexivity|lia].
  - pose proof (Nat.div_mod n 2 ltac:(lia)).
    pose proof (Nat.mod_upper_bound n 2 ltac:(lia)).
    destruct (IH (n/2) ltac:(lia) a ltac:(lia)) as (l & L & UL).
    destruct (IH (n-n/2) ltac:(lia) (a+n/2) ltac:(lia)) as (r & R & UR).
    exists (Fork l r). split; [constructor; auto; lia|].
    intros t M. inversion M; subst; [lia|]. f_equal; auto.
Qed.

Fixpoint leaves t :=
  match t with Leaf i => [i] | Fork l r => leaves l ++ leaves r end.

Lemma order a n t : midpoint a n t -> leaves t = seq a n.
Proof.
  intro M. induction M as [|a n l r N L IL R IR]; [reflexivity|].
  cbn [leaves]. rewrite IL, IR, <- seq_app.
  pose proof (Nat.div_mod n 2 ltac:(lia)). f_equal. lia.
Qed.

Fixpoint combines t :=
  match t with Leaf _ => 0 | Fork l r => S (combines l + combines r) end.

Theorem calls a n t :
  midpoint a n t -> length (leaves t) = n /\ combines t = n-1.
Proof.
  intro M. rewrite (order _ _ _ M), length_seq. split; [reflexivity|].
  induction M as [|a n l r N L IL R IR]; [reflexivity|].
  cbn [combines]. pose proof (Nat.div_mod n 2 ltac:(lia)).
  pose proof (Nat.mod_upper_bound n 2 ltac:(lia)). lia.
Qed.

(* rt.subtree tests id & bit, starting with bit = count/2. *)
Lemma mask j b : Nat.land j (2^b) = 0 <-> Nat.testbit j b = false.
Proof.
  split.
  - intro E. pose proof (Nat.land_spec j (2^b) b) as H.
    rewrite E, Nat.bits_0, Nat.pow2_bits_true, Bool.andb_true_r in H. now symmetry.
  - intro E. apply Nat.bits_inj_0. intro m. rewrite Nat.land_spec.
    destruct (Nat.eq_dec b m) as [<-|B]; [now rewrite E|].
    now rewrite Nat.pow2_bits_false, Bool.andb_false_r by exact B.
Qed.

Fixpoint bounds d j lo hi :=
  match d with
  | 0 => (lo, hi)
  | S b =>
      let mid := lo + (hi-lo)/2 in
      if Nat.testbit j b then bounds b j mid hi else bounds b j lo mid
  end.

Fixpoint route d j t :=
  match d, t with
  | S b, Fork l r => if Nat.testbit j b then route b j r else route b j l
  | _, _ => t
  end.

Lemma halves a n t b :
  midpoint a n t -> 2^(S b) <= n ->
  exists l r, t = Fork l r /\
    midpoint a (n/2) l /\ midpoint (a+n/2) (n-n/2) r /\
    2^b <= n/2 /\ 2^b <= n-n/2.
Proof.
  intros M N. rewrite Nat.pow_succ_r in N by lia.
  assert (0 < 2^b) by (pose proof (Nat.pow_nonzero 2 b ltac:(lia)); lia).
  inversion M; subst; [lia|]. exists l,r. pose proof (Nat.div_mod n 2 ltac:(lia)).
  pose proof (Nat.mod_upper_bound n 2 ltac:(lia)). repeat split; auto; lia.
Qed.

Theorem subtree d j a n t :
  midpoint a n t -> 2^d <= n ->
  let '(x,y) := bounds d j a (a+n) in
  midpoint x (y-x) (route d j t) /\ a <= x /\ x < y /\ y <= a+n.
Proof.
  revert a n t. induction d as [|d IH]; intros a n t M N.
  - cbn [bounds route]. cbn in N. replace (a+n-a) with n by lia. split; [exact M|lia].
  - destruct (halves _ _ _ _ M N) as (l & r & -> & L & R & A & B).
    pose proof (Nat.div_mod n 2 ltac:(lia)).
    cbn [route bounds]. replace (a+n-a) with n by lia. destruct (Nat.testbit j d).
    + specialize (IH _ _ _ R B).
      replace (a+n/2+(n-n/2)) with (a+n) in IH by lia.
      destruct (bounds d j (a+n/2) (a+n)) as [x y]. intuition lia.
    + specialize (IH _ _ _ L A). destruct (bounds d j a (a+n/2)) as [x y]. intuition lia.
Qed.

(* std.par.reduce_chunks multiplies the end index only when the
   subtree stops before the last, possibly short, item. *)
Definition chunks len w := if len =? 0 then 0 else 1 + (len-1)/w.
Definition cut len w i := if i =? chunks len w then len else i*w.

Lemma total len w :
  0 < w -> chunks len w * w < len+w /\ len <= chunks len w * w.
Proof.
  intro W. unfold chunks. destruct (len =? 0) eqn:E.
  - apply Nat.eqb_eq in E. nia.
  - apply Nat.eqb_neq in E. pose proof (Nat.div_mod (len-1) w ltac:(lia)).
    pose proof (Nat.mod_upper_bound (len-1) w ltac:(lia)). nia.
Qed.

Theorem reduce_chunks len w lo hi :
  0 < w -> lo < hi -> hi <= chunks len w ->
  let stop := cut len w hi in
  let size := stop - lo*w in
  lo*w < stop /\ stop <= len /\ chunks size w = hi-lo /\
  forall i, i <= hi-lo -> lo*w + cut size w i = cut len w (lo+i).
Proof.
  intros W L H stop size. pose proof (total len w W) as [A B].
  assert (R : hi*w < stop+w /\ stop <= hi*w /\ stop <= len).
  { unfold stop, cut. destruct (hi =? chunks len w) eqn:E;
      [apply Nat.eqb_eq in E|apply Nat.eqb_neq in E]; nia. }
  assert (P : lo*w < stop) by nia.
  assert (C : chunks size w = hi-lo).
  { pose proof (total size w W). unfold size in *. nia. }
  split; [exact P|]. split; [lia|]. split; [exact C|]. intros i I.
  unfold cut at 1. rewrite C. destruct (i =? hi-lo) eqn:E.
  - apply Nat.eqb_eq in E. replace (lo+i) with hi by lia. unfold size. fold stop. lia.
  - apply Nat.eqb_neq in E. unfold cut. rewrite (proj2 (Nat.eqb_neq (lo+i) (chunks len w)) ltac:(lia)).
    nia.
Qed.

(* Consecutive even/odd IDs share all bits except their last one. *)
Lemma siblings d j a n t :
  midpoint a n t -> 2^(S d) <= n ->
  Fork (route (S d) (2*j) t) (route (S d) (2*j+1) t) = route d j t.
Proof.
  revert a n t. induction d as [|d IH]; intros a n t M N;
    destruct (halves _ _ _ _ M N) as (l & r & -> & L & R & A & B);
    cbn [route].
  - now rewrite Nat.testbit_even_0, Nat.testbit_odd_0.
  - rewrite Nat.testbit_even_succ', Nat.testbit_odd_succ'.
    destruct (Nat.testbit j d); [exact (IH _ _ _ R B)|exact (IH _ _ _ L A)].
Qed.

Definition slots := nat -> tree.
Definition write (s : slots) j v : slots :=
  fun i => if i =? j then v else s i.

(* After the first m pairs, read the next two inputs from the current
   array before writing their parent into its lower half. *)
Fixpoint compact m (s : slots) : slots :=
  match m with
  | 0 => s
  | S j => let p := compact j s in write p j (Fork (p (2*j)) (p (2*j+1)))
  end.

Theorem unread m s i : m <= i -> compact m s i = s i.
Proof.
  induction m as [|m IH]; intro B; [reflexivity|].
  cbn [compact]. unfold write. rewrite (proj2 (Nat.eqb_neq i m) ltac:(lia)). apply IH. lia.
Qed.

Theorem parent m s i :
  i < m -> compact m s i = Fork (s (2*i)) (s (2*i+1)).
Proof.
  induction m as [|m IH]; intro B; [lia|].
  cbn [compact]. unfold write. destruct (i =? m) eqn:E.
  - apply Nat.eqb_eq in E. subst i. rewrite !unread by lia. reflexivity.
  - apply Nat.eqb_neq in E. apply IH. lia.
Qed.

Fixpoint rounds d (s : slots) :=
  match d with 0 => s 0 | S b => rounds b (compact (2^b) s) end.

Definition filled d t (s : slots) := forall j, j < 2^d -> s j = route d j t.

Theorem pass d a n t s :
  midpoint a n t -> 2^(S d) <= n -> filled (S d) t s ->
  filled d t (compact (2^d) s) /\
  forall j, j < 2^d ->
    2*j+1 < 2^(S d) /\
    compact j s (2*j) = route (S d) (2*j) t /\
    compact j s (2*j+1) = route (S d) (2*j+1) t.
Proof.
  intros M N F. split; intros j J.
  - rewrite parent by exact J. rewrite !F by (rewrite Nat.pow_succ_r by lia; lia).
    exact (siblings _ _ _ _ _ M N).
  - rewrite !unread by lia. repeat split; try apply F; rewrite Nat.pow_succ_r by lia; lia.
Qed.

Theorem rebuild d a n t s :
  midpoint a n t -> 2^d <= n -> filled d t s -> rounds d s = t.
Proof.
  revert s. induction d as [|d IH]; intros s M N F.
  - exact (F 0 (Nat.lt_0_succ 0)).
  - cbn [rounds]. apply IH; [exact M|rewrite Nat.pow_succ_r in N by lia; lia|].
    exact (proj1 (pass _ _ _ _ _ M N F)).
Qed.

(* Flatten each round in slot order to count all leaf calls. *)
Definition inputs m (s : slots) := flat_map (fun j => leaves (s j)) (seq 0 m).

Lemma extend m s : inputs (S m) s = inputs m s ++ leaves (s m).
Proof.
  unfold inputs. rewrite seq_S, flat_map_app. cbn. now rewrite app_nil_r.
Qed.

Lemma pairs m p s :
  (forall i, i < m -> p i = Fork (s (2*i)) (s (2*i+1))) ->
  inputs m p = inputs (2*m) s.
Proof.
  induction m as [|m IH]; intro H; [reflexivity|].
  rewrite extend, IH by (intros; apply H; lia). rewrite H by lia.
  replace (2*S m) with (S (S (2*m))) by lia. rewrite !extend, Nat.add_1_r.
  cbn [leaves]. now rewrite app_assoc.
Qed.

Lemma all_inputs d s : leaves (rounds d s) = inputs (2^d) s.
Proof.
  revert s. induction d as [|d IH]; intro s.
  - cbn [rounds]. change (leaves (s 0) = inputs 1 s). rewrite extend. reflexivity.
  - cbn [rounds]. rewrite IH, Nat.pow_succ_r by lia. apply pairs. exact (parent _ _).
Qed.

(* Completion IDs are newest first. Each return publishes just its own
   partial. The original contents of the scratch area are arbitrary. *)
Fixpoint publish d t (done : list nat) (s : slots) : slots :=
  match done with
  | [] => s
  | j::rest => write (publish d t rest s) j (route d j t)
  end.

Lemma published d t done s j : In j done -> publish d t done s j = route d j t.
Proof.
  induction done as [|i rest IH]; intro H; [contradiction|].
  cbn [publish]. unfold write. destruct (j =? i) eqn:E; [apply Nat.eqb_eq in E; now subst i|].
  apply Nat.eqb_neq in E. apply IH. destruct H; congruence.
Qed.

Definition visits d t := flat_map (fun j => leaves (route d j t)).

Theorem scheduled d n t done s :
  midpoint 0 n t -> 2^d <= n -> Permutation done (seq 0 (2^d)) ->
  Permutation (visits d t done) (seq 0 n) /\
  filled d t (publish d t done s) /\ rounds d (publish d t done s) = t.
Proof.
  intros M N P. split.
  - transitivity (visits d t (seq 0 (2^d))).
    + apply Permutation_flat_map. exact P.
    + change (Permutation (inputs (2^d) (fun j => route d j t)) (seq 0 n)).
      rewrite <- all_inputs, (rebuild _ _ _ _ _ M N) by (intros j J; reflexivity).
      rewrite (order _ _ _ M). reflexivity.
  - assert (F : filled d t (publish d t done s)).
    { intros j J. apply published. apply (Permutation_in j (Permutation_sym P)).
      rewrite in_seq. lia. }
    split; [exact F|exact (rebuild _ _ _ _ _ M N F)].
Qed.

Theorem exclusive h d job :
  2^d <= 64 -> KernelPool.reachable h (2^d) job ->
  NoDup (KernelPool.issued job) /\
  forall j, In j (KernelPool.issued job) -> j < 2^d /\ j < 64.
Proof.
  intros B H. pose proof (KernelPool.claims _ _ _ H) as P. split.
  - exact (Permutation_NoDup (Permutation_sym P) (seq_NoDup _ _)).
  - intros j J. apply (Permutation_in _ P) in J. rewrite in_seq in J. lia.
Qed.

Theorem slot_bounds stride i j :
  0 < stride -> i <= j -> j < 64 ->
  (i < j -> i*stride + stride <= j*stride) /\ j*stride + stride <= 64*stride.
Proof. intros. split; nia. Qed.

Theorem after_join h d n t job s :
  midpoint 0 n t -> 2^d <= Nat.min n 64 ->
  KernelPool.reachable h (2^d) job -> KernelPool.barrier job ->
  let done := KernelPool.completed job in
  KernelPool.live job = [] /\ (forall u, ~ KernelPool.step (2^d) job u) /\
  Permutation (visits d t done) (seq 0 n) /\
  filled d t (publish d t done s) /\ rounds d (publish d t done s) = t.
Proof.
  intros M N H J done. destruct (KernelPool.joined _ _ _ H J) as (r & ids & E & _ & P).
  split; [now rewrite E|]. split; [exact (KernelPool.quiescent _ _ _ H J)|].
  apply scheduled; [exact M|lia|]. unfold done. now rewrite E.
Qed.

Section Callbacks.
Context {A : Type} (identity : A) (item : nat -> A) (combine : A -> A -> A).

Fixpoint value t :=
  match t with Leaf i => item i | Fork l r => combine (value l) (value r) end.

Definition result n d s := if n =? 0 then identity else value (rounds d s).

Theorem empty d s : result 0 d s = identity.
Proof. reflexivity. Qed.

Theorem deterministic d n t done s :
  midpoint 0 n t -> 2^d <= n -> Permutation done (seq 0 (2^d)) ->
  result n d (publish d t done s) = value t.
Proof.
  intros M N P. unfold result. pose proof (Nat.pow_nonzero 2 d ltac:(lia)).
  rewrite (proj2 (Nat.eqb_neq n 0) ltac:(lia)).
  now rewrite (proj2 (proj2 (scheduled _ _ _ _ _ M N P))).
Qed.
End Callbacks.
