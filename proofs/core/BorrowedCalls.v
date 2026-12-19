(* Bridge the two kinds of call. A scoped loan gives the owner back
   only after release. A mixed call carries a disjoint list of loans
   through an independently checked ownership procedure. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Storage Machine Frames LinearExit LoanContracts LoanBodies LoanParents
  Receipts Funding CallInputs Contracts.
Import ListNotations.
Open Scope nat_scope.

Definition scoped_signature c :=
  let port := fun why => match effects c why with
                         | Some _ => Some [Caller] | None => None end in
  Contract 1 (port Success) (port Failure).

Definition scoped_call m f : procedure := fun _ _ w ps =>
  match ps with
  | [p] =>
      match lend_and_call f w (resource p) (location p) 0 m with
      | Some (_,rep) => Some (Finished
          (Report (outcome rep) (loan_world rep) [] [Deliver Caller (resource p) (location p)]))
      | None => None
      end
  | _ => None
  end.

Definition scoped c :=
  forall why ds, effects c why = Some ds -> ds = [Release].

Definition closes_at c why :=
  match effects c why with None | Some [Release] => true | _ => false end.
Definition check_scope c := closes_at c Success && closes_at c Failure.

Lemma check_scope_spec c : check_scope c = true <-> scoped c.
Proof.
  assert (H : forall why, closes_at c why = true <->
    forall ds, effects c why = Some ds -> ds = [Release]).
  { intro why. unfold closes_at.
    destruct (effects c why) as [[|[| |h] [|d ds]]|]; split; try discriminate;
      try reflexivity; try (intros _ xs E; congruence);
      intro K; specialize (K _ eq_refl); discriminate. }
  unfold check_scope, scoped. rewrite andb_true_iff, !H.
  split; [intros [A B] [|]; assumption|intro K; split; apply K].
Qed.

Theorem scoped_call_sound c f m :
  checks_loans c f -> parameters c = [m] -> scoped c ->
  implements (scoped_signature c) (scoped_call m f).
Proof.
  intros Valid Params NoEscape offer k w [|p [|q rest]] Safe [D N] Len; try discriminate.
  apply Forall_cons_iff in D as [[n F] _].
  destruct (lend_and_call_sound c f w _ _ n [] m Valid Params F (fun _ => eq_refl))
    as (rep & d & Run & Shape & Acts & P & K & G & Frame & _).
  pose proof (NoEscape _ _ Shape) as Eq. injection Eq as ->.
  unfold scoped_call. cbn [key] in Run. rewrite Run. eexists. split; [reflexivity|].
  constructor.
  - apply no_creation; [exact K|]. exact (no_release _ _ (ids [p]) P).
  - intros j _ J. apply G. intros ->. apply J. now left.
  - split.
    + cbn [reason outgoing map receiver]. destruct (outcome rep);
        cbn [ports effects scoped_signature success_ports failure_ports] in Shape |- *; now rewrite Shape.
    + constructor; [now exists (S n)|constructor].
Qed.

(* For an owned call followed by loan routing, every typed exit of the
   owned component must have a loan policy of the right arity. The body
   supplies its own policy separately from the public declaration. *)
Definition compatible_loans owners c policy why :=
  match ports owners why with
  | None => true
  | Some _ => (length (policy why) =? length (parameters c)) &&
              permits_loans c why (policy why)
  end.

Definition check_mixed owners c policy :=
  compatible_loans owners c policy Success && compatible_loans owners c policy Failure.

Inductive mixed_answer :=
| PendingOwners (t : world) (spent pending : list alloc_id)
| DoneBoth (rep : report) (ds : list fate).

Definition mixed_call (f : procedure) (policy : exit_kind -> list fate) offer k w ps vs :=
  match f offer k w ps with
  | Some (Waiting t spent pending) => Some (PendingOwners t spent pending)
  | Some (Finished rep) =>
      let ds := policy (reason rep) in
      match settle_views (final_world rep) vs ds with
      | Some t => Some (DoneBoth (Report (reason rep) t (consumed rep) (outgoing rep)) ds)
      | None => None
      end
  | None => None
  end.

Definition disjoint_args ps vs :=
  forall j, In j (map source_id vs) -> ~ In j (ids ps).

Definition mixed_ok owners c w ps vs a :=
  match a with
  | PendingOwners t spent pending =>
      respects owners w ps (Waiting t spent pending) /\ ready_views t vs /\
      (forall v, In v vs -> slots t (source_id v) = slots w (source_id v))
  | DoneBoth rep ds =>
      let t := final_world rep in
      funded w t (consumed rep) (ids ps) (ids (outgoing rep)) /\
      NoDup (consumed rep ++ ids (outgoing rep)) /\
      delivers owners (Finished rep) /\
      effects c (reason rep) = Some ds /\ Forall2 (fulfills w t) vs ds /\
      disjoint_args (outgoing rep) vs /\
      (forall j, j < fresh w -> ~ In j (ids ps) -> ~ In j (map source_id vs) ->
        slots t j = slots w j)
  end.

Lemma owned_preserves_views owners w ps vs a :
  ready_views w vs -> disjoint_args ps vs -> respects owners w ps a ->
  forall v, In v vs -> slots (after_call a) (source_id v) = slots w (source_id v).
Proof.
  intros [_ [_ V]] Apart H v I. rewrite Forall_forall in V.
  apply (separate _ _ _ _ H); [exact (current_older _ _ (V _ I))|].
  apply Apart. now apply in_map.
Qed.

Lemma never_owned w ps vs t spent rest :
  ready_views w vs -> disjoint_args ps vs ->
  funded w t spent (ids ps) (ids rest) -> disjoint_args rest vs.
Proof.
  intros [_ [_ V]] Apart [_ _ P] j J I.
  assert (K : In j (ids ps ++ created w t)).
  { apply (Permutation_in _ (Permutation_sym P)). apply in_app_iff. now right. }
  apply in_app_iff in K as [A|A]; [exact (Apart j J A)|].
  apply in_map_iff in J as (v & <- & H). rewrite Forall_forall in V.
  pose proof (current_older _ _ (V _ H)). unfold created in A. apply in_seq in A. lia.
Qed.

Lemma still_deliverable w t ps vs ds :
  loan_balance w t vs ds -> safe t -> disjoint_args ps vs ->
  Forall (deliverable w) ps -> Forall (deliverable t) ps.
Proof.
  intros B S N V. rewrite Forall_forall in V |- *. intros p I.
  destruct (V _ I) as [n F]. exists n. eapply same_frame; [exact S| |exact F].
  apply (loan_frame _ _ _ _ B). intro J. apply (N _ J). unfold ids. now apply in_map.
Qed.

Theorem mixed_call_sound owners c policy f :
  check_mixed owners c policy = true -> implements owners f ->
  forall offer k w ps vs,
    owned w ps -> length ps = arity owners ->
    ready_views w vs -> map view_mode vs = parameters c -> disjoint_args ps vs ->
    exists a, mixed_call f policy offer k w ps vs = Some a /\ mixed_ok owners c w ps vs a.
Proof.
  unfold check_mixed. rewrite andb_true_iff.
  intros [L R] Valid offer k w ps vs Own Len Ready Modes Apart.
  destruct (Valid offer k w ps (proj1 Ready) Own Len) as (a & Run & Call).
  pose proof (outcome_safe _ _ _ _ (proj1 Ready) Call) as S.
  pose proof (owned_preserves_views _ _ _ _ _ Ready Apart Call) as Old.
  pose proof (stays_outside _ _ _ S Old) as K.
  pose proof (stays_ready _ _ _ Ready S K) as Next.
  unfold mixed_call. rewrite Run. destruct a as [m used pending|rep].
  - eexists. split; [reflexivity|]. exact (conj Call (conj Next Old)).
  - cbn [after_call] in *. destruct Call as [B F [Shape D]].
    assert (C : compatible_loans owners c policy (reason rep) = true)
      by (destruct (reason rep); assumption).
    unfold compatible_loans in C.
    rewrite Shape, andb_true_iff, Nat.eqb_eq, permits_loans_spec, <- Modes, length_map in C.
    destruct C as [N E]. destruct (settle_views_sound _ _ _ Next (eq_sym N)) as (t & T & Bill).
    rewrite T. eexists. split; [reflexivity|].
    pose proof (never_owned w ps vs (final_world rep) (consumed rep) (outgoing rep)
      Ready Apart B) as Sep.
    pose proof (loan_steps _ _ _ _ Bill) as P.
    pose proof (still_deliverable _ _ _ _ _ Bill (steps_safe _ _ S P) Sep D) as Live.
    cbn [mixed_ok reason final_world consumed outgoing].
    split.
    + pose proof (no_creation _ _ _ _ _ (same_counter _ _ _ _ Bill)
        (no_release _ _ (ids (outgoing rep)) P)) as Paid.
      pose proof (funded_compose _ _ _ _ _ _ _ _ B Paid) as Both.
      now rewrite app_nil_r in Both.
    + split; [exact (funded_unique _ _ _ _ _ Own B)|].
      split; [exact (conj Shape Live)|]. split; [exact E|].
      split; [exact (stays_before _ _ _ _ _ K (exact_loans _ _ _ _ Bill))|].
      split; [exact Sep|]. intros j J A U.
      rewrite (loan_frame _ _ _ _ Bill _ U). exact (F _ J A).
Qed.
