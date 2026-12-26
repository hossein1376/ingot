(* Scalar linear probing over a dense sequence. E is the entire owned entry.
   K is its equality class, so equal keys need not have identical owners. *)
From Stdlib Require Import List Arith Lia Sorting.Permutation.
Import ListNotations.

Definition table := nat -> option nat.
Definition blank : table := fun _ => None.
Definition write (t : table) i j : table :=
  fun s => if Nat.eqb s i then Some j else t s.

(* One complete cycle, starting at the digest modulo the slot count. *)
Definition walk n h :=
  let start := if n =? 0 then 0 else h mod n in seq start (n - start) ++ seq 0 start.

Theorem cycle n h : 0 < n -> Permutation (walk n h) (seq 0 n).
Proof.
  intro P. unfold walk. rewrite (proj2 (Nat.eqb_neq n 0) ltac:(lia)). set (i := h mod n).
  assert (L : i < n) by (apply Nat.mod_upper_bound; lia).
  transitivity (seq 0 i ++ seq i (n-i)); [apply Permutation_app_comm|].
  pose proof (seq_app i (n-i) 0) as H. cbn in H.
  replace (i + (n-i)) with n in H by lia. now rewrite H.
Qed.

Fixpoint scan (stop : nat -> bool) (t : table) (path : list nat) : option nat :=
  match path with
  | [] => None
  | i :: rest =>
      match t i with
      | None => Some i
      | Some j => if stop j then Some i else scan stop t rest
      end
  end.

Lemma scan_open t path :
  match scan (fun _ => false) t path with
  | Some i => In i path /\ t i = None
  | None => forall i, In i path -> t i <> None
  end.
Proof.
  induction path as [|i rest IH]; cbn [scan In]; [tauto|].
  destruct (t i) eqn:T; [|auto].
  destruct (scan _ _ _) as [s|]; [tauto|].
  intros s [<-|I]; [congruence|exact (IH s I)].
Qed.

(* A successful stop survives filling an empty slot. Earlier occupied
   slots still give the same answer to the stop predicate. *)
Lemma scan_fill t i j old new path s :
  t i = None ->
  (forall a b, t a = Some b -> old b = new b) ->
  (s = i -> new j = true) ->
  scan old t path = Some s -> scan new (write t i j) path = Some s.
Proof.
  intros Empty Same Last. induction path as [|a rest IH]; cbn [scan]; [discriminate|].
  unfold write at 1. destruct (a =? i) eqn:A.
  - apply Nat.eqb_eq in A. subst a. rewrite Empty. intros [= <-]. now rewrite Last.
  - destruct (t a) as [b|] eqn:T; [|auto].
    rewrite <- (Same a b T). destruct (old b); auto.
Qed.

Section Index.
Context {E K : Type} (key : E -> K) (hash : K -> nat)
  (eq : forall a b : K, {a = b} + {a <> b}).
Implicit Types (xs : list E) (k : K) (x : E) (t : table).

Definition matches xs k j :=
  match nth_error xs j with
  | Some e => if hash k =? hash (key e) then if eq k (key e) then true else false
              else false
  | None => false
  end.
Definition probe n xs t k := scan (matches xs k) t (walk n (hash k)).
Definition vacancy n t k := scan (fun _ => false) t (walk n (hash k)).

Record indexed n xs t : Prop := {
  reached : forall i j, t i = Some j ->
    i < n /\ exists e, nth_error xs j = Some e /\ probe n xs t (key e) = Some i;
  covered : forall j e, nth_error xs j = Some e -> exists i, t i = Some j
}.

Lemma empty_index n : indexed n [] blank.
Proof.
  constructor; [discriminate|]. intros [|j] e; discriminate.
Qed.

Theorem lookup_hit n xs t j x :
  indexed n xs t -> nth_error xs j = Some x ->
  exists i, i < n /\ probe n xs t (key x) = Some i /\ t i = Some j.
Proof.
  intros I J. destruct (covered _ _ _ I _ _ J) as [i T].
  destruct (reached _ _ _ I _ _ T) as [L [e [H P]]].
  rewrite J in H. injection H as <-. eauto.
Qed.

Theorem unique_keys n xs t : indexed n xs t -> NoDup (map key xs).
Proof.
  intro I. apply NoDup_nth_error. intros j k L H.
  rewrite length_map in L. rewrite !nth_error_map in H.
  destruct (nth_error xs j) as [x|] eqn:J;
    [|apply nth_error_None in J; lia].
  destruct (nth_error xs k) as [y|] eqn:Y; [|discriminate]. injection H as H.
  destruct (lookup_hit _ _ _ _ _ I J) as (a & _ & A & T).
  destruct (lookup_hit _ _ _ _ _ I Y) as (b & _ & B & U). congruence.
Qed.

Theorem first_open n xs t k :
  indexed n xs t -> length xs < n ->
  exists i, vacancy n t k = Some i /\ i < n /\ t i = None.
Proof.
  intros I L. pose proof (cycle n (hash k) ltac:(lia)) as P.
  pose proof (scan_open t (walk n (hash k))) as Open.
  unfold vacancy. destruct (scan _ _ _) as [i|].
  - destruct Open as [H T]. apply (Permutation_in _ P) in H.
    apply in_seq in H. exists i. split; [reflexivity|]. split; [lia|exact T].
  - (* A full cycle would inject n different slot numbers into the
       image of the shorter dense list under the deterministic probe. *)
    set (loc := fun e => match probe n xs t (key e) with Some i => i | None => n end).
    assert (C : incl (seq 0 n) (map loc xs)).
    { intros i H. specialize (Open i (Permutation_in _ (Permutation_sym P) H)).
      destruct (t i) as [j|] eqn:T; [|contradiction].
      destruct (reached _ _ _ I _ _ T) as [_ [e [J R]]].
      apply in_map_iff. exists e. unfold loc. rewrite R. split; [reflexivity|].
      exact (nth_error_In _ _ J). }
    pose proof (NoDup_incl_length (seq_NoDup _ _) C) as B.
    rewrite length_map, length_seq in B. lia.
Qed.

Lemma absent n xs t k :
  ~ In k (map key xs) -> probe n xs t k = vacancy n t k.
Proof.
  intro Fresh. unfold probe, vacancy. induction (walk n (hash k)) as [|i path IH];
    cbn [scan]; [reflexivity|].
  destruct (t i) as [j|]; [|reflexivity]. unfold matches at 1.
  destruct (nth_error xs j) as [x|] eqn:J; [|exact IH].
  destruct (hash k =? hash (key x)); [|exact IH].
  destruct (eq k (key x)) as [->|]; [|exact IH].
  exfalso. apply Fresh, in_map. exact (nth_error_In _ _ J).
Qed.

Theorem place n xs t x i :
  indexed n xs t -> ~ In (key x) (map key xs) -> i < n ->
  vacancy n t (key x) = Some i -> t i = None ->
  indexed n (xs ++ [x]) (write t i (length xs)).
Proof.
  intros I Fresh Bound V Empty.
  assert (Last : nth_error (xs ++ [x]) (length xs) = Some x).
  { rewrite nth_error_app2, Nat.sub_diag by lia. reflexivity. }
  assert (Old : forall j e, nth_error xs j = Some e ->
             nth_error (xs ++ [x]) j = Some e).
  { intros j e J. rewrite nth_error_app1; [exact J|apply nth_error_Some; congruence]. }
  assert (Same : forall k a b, t a = Some b ->
             matches xs k b = matches (xs ++ [x]) k b).
  { intros k a b T. destruct (reached _ _ _ I _ _ T) as [_ [e [J _]]].
    unfold matches. now rewrite (Old _ _ J), J. }
  constructor.
  - intros a b T. unfold write in T. destruct (a =? i) eqn:A.
    + apply Nat.eqb_eq in A. subst a. injection T as <-. split; [assumption|].
      exists x. split; [exact Last|]. eapply scan_fill; [exact Empty|apply Same| |].
      * intro. unfold matches. rewrite Last, Nat.eqb_refl.
        destruct (eq (key x) (key x)); congruence.
      * exact (eq_trans (absent n xs t _ Fresh) V).
    + destruct (reached _ _ _ I _ _ T) as [B [e [J R]]].
      split; [exact B|]. exists e. split; [now apply Old|].
      eapply scan_fill; [exact Empty|apply Same| |exact R]. apply Nat.eqb_neq in A. tauto.
  - intros j e J. destruct (Nat.lt_ge_cases j (length xs)) as [L|L].
    + rewrite nth_error_app1 in J by exact L.
      destruct (covered _ _ _ I _ _ J) as [a T]. exists a.
      unfold write. destruct (a =? i) eqn:A; [apply Nat.eqb_eq in A; congruence|exact T].
    + assert (j < length (xs ++ [x])) by (apply nth_error_Some; congruence).
      rewrite length_app in H. cbn in H. replace j with (length xs) by lia.
      exists i. unfold write. now rewrite Nat.eqb_refl.
Qed.

(* Rehash needs only each cached digest and its ordinal, never an owned
   copy of any entry. None denotes a stuck rebuild, not an allocation error. *)
Definition add_slot n (acc : option (nat * table)) x :=
  match acc with
  | Some (j,t) => option_map (fun i => (S j, write t i j)) (vacancy n t (key x))
  | None => None
  end.
Definition rebuild n xs := fold_left (add_slot n) xs (Some (0,blank)).

Theorem rehash n xs :
  NoDup (map key xs) -> length xs <= n ->
  exists t, rebuild n xs = Some (length xs,t) /\ indexed n xs t.
Proof.
  induction xs as [|x xs IH] using rev_ind.
  - intros. exists blank. split; [reflexivity|apply empty_index].
  - rewrite map_app, length_app. cbn [map length]. intros D L.
    pose proof (NoDup_remove_1 _ _ _ D) as Prefix. rewrite app_nil_r in Prefix.
    destruct (IH Prefix ltac:(lia)) as [t [Run I]].
    pose proof (NoDup_remove_2 _ _ _ D) as Fresh. rewrite app_nil_r in Fresh.
    destruct (first_open _ _ _ (key x) I ltac:(lia)) as (i & V & B & Empty).
    exists (write t i (length xs)). split; [|now apply place].
    unfold rebuild in *. rewrite fold_left_app, Run. cbn [fold_left add_slot].
    rewrite V, Nat.add_1_r. reflexivity.
Qed.
End Index.
