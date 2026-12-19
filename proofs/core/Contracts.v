(* A contract describes moved-in owners and the ordered destinations on
   each possible exit. None forbids that outcome. Some [] allows an exit
   with no surviving owners. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Storage Machine Receipts LinearExit Linear Creation Funding CallInputs.
Import ListNotations.
Open Scope nat_scope.

Record contract := Contract {
  arity : nat;
  success_ports : option (list recipient);
  failure_ports : option (list recipient)
}.

Definition ports c why :=
  match why with Success => success_ports c | Failure => failure_ports c end.

Definition recipient_eq (x y : recipient) : {x = y} + {x <> y}.
Proof. decide equality. apply Nat.eq_dec. Defined.

Definition permits_exit c why ds :=
  match ports c why with
  | Some xs => if list_eq_dec recipient_eq xs ds then true else false
  | None => false
  end.

Lemma permits_spec c why ds :
  permits_exit c why ds = true <-> ports c why = Some ds.
Proof.
  unfold permits_exit. destruct (ports _ _); [destruct (list_eq_dec _ _ _)|];
    intuition congruence.
Qed.

(* A pause is an observation of an unfinished call stack. Pending IDs
   include suspended frames. Only a completed report can resume a caller. *)
Inductive answer :=
| Waiting (t : world) (spent pending : list alloc_id)
| Finished (rep : report).

Definition procedure := allocator -> nat -> world -> list packet -> option answer.

Definition after_call a :=
  match a with Waiting t _ _ => t | Finished rep => final_world rep end.
Definition spent_ids a :=
  match a with Waiting _ spent _ => spent | Finished rep => consumed rep end.
Definition live_ids a :=
  match a with Waiting _ _ pending => pending | Finished rep => ids (outgoing rep) end.

Definition delivers c a :=
  match a with
  | Waiting _ _ _ => True
  | Finished rep =>
      ports c (reason rep) = Some (map receiver (outgoing rep)) /\
      Forall (deliverable (final_world rep)) (outgoing rep)
  end.

Definition outside w t ps :=
  forall j, j < fresh w -> ~ In j (ids ps) -> slots t j = slots w j.

Record respects c w ps a : Prop := {
  bill : funded w (after_call a) (spent_ids a) (ids ps) (live_ids a);
  separate : outside w (after_call a) ps;
  results : delivers c a
}.

Definition implements c (f : procedure) :=
  forall offer k w ps, safe w -> owned w ps -> length ps = arity c ->
    exists a, f offer k w ps = Some a /\ respects c w ps a.

Lemma outcome_safe c w ps a :
  safe w -> respects c w ps a -> safe (after_call a).
Proof.
  intros S H. exact (steps_safe _ _ S (legal _ _ _ _ _ (bill _ _ _ _ H))).
Qed.

Lemma sources_distinct w ps t :
  owned w ps -> NoDup (ids ps ++ created w t).
Proof.
  intros [D N]. apply NoDup_app; [exact N|apply seq_NoDup|].
  intros j I J. unfold created in J. apply in_seq in J.
  pose proof (owner_older _ _ _ D I). lia.
Qed.

Lemma funded_unique w ps t spent rest :
  owned w ps -> funded w t spent (ids ps) rest -> NoDup (spent ++ rest).
Proof.
  intros Own [_ _ P]. exact (Permutation_NoDup P (sources_distinct _ _ _ Own)).
Qed.

Theorem observation_once c w ps a :
  owned w ps -> respects c w ps a ->
  let seen := spent_ids a ++ live_ids a in
  NoDup seen /\
  (forall j, In j seen <-> In j (ids ps) \/ fresh w <= j < fresh (after_call a)) /\
  (forall j, In j seen -> count_occ Nat.eq_dec seen j = 1).
Proof.
  intros Own [B _ _] seen. pose proof (funded_unique _ _ _ _ _ Own B) as N.
  split; [exact N|]. split; [|exact (proj1 (NoDup_count_occ' _ _) N)].
  intro j. unfold seen. destruct B as [S _ P]. rewrite <- P, in_app_iff.
  unfold created. rewrite in_seq. apply fresh_monotone in S.
  now replace (fresh w + (fresh (after_call a) - fresh w)) with (fresh (after_call a)) by lia.
Qed.

Theorem call_exit_once c f offer k w ps rep :
  implements c f -> safe w -> owned w ps -> length ps = arity c ->
  f offer k w ps = Some (Finished rep) ->
  ports c (reason rep) = Some (map receiver (outgoing rep)) /\
  (forall j, count_occ Nat.eq_dec (dispositions rep) j =
    count_occ Nat.eq_dec (ids ps ++ created w (final_world rep)) j) /\
  NoDup (dispositions rep) /\ gone_forever (final_world rep) (consumed rep) /\
  Forall (deliverable (final_world rep)) (outgoing rep) /\
  outside w (final_world rep) ps.
Proof.
  intros Valid Safe Own Len E.
  destruct (Valid offer k w ps Safe Own Len) as (a & Run & OK).
  rewrite E in Run. injection Run as <-.
  destruct OK as [B F [Shape D]]. split; [exact Shape|]. split.
  - apply (proj1 (Permutation_count_occ _ _ _)). symmetry. exact (balance _ _ _ _ _ B).
  - exact (conj (funded_unique _ _ _ _ _ Own B) (conj (freed _ _ _ _ _ B) (conj D F))).
Qed.
