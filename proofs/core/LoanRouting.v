(* Fate lists are indexed by the original formal positions. Only the
   designated receiver can take an escaping view. The caller receives
   no handle for a retained or released loan. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Machine LinearExit LoanContracts LoanBodies.
Import ListNotations.
Open Scope nat_scope.

Definition destination_of d :=
  match d with
  | Release => None
  | ReturnLoan => Some Caller
  | Retain h => Some (TransferTo h)
  end.

Definition routed who d :=
  match who,d with
  | Caller, ReturnLoan => true
  | TransferTo h, Retain i => h =? i
  | _, _ => false
  end.

Lemma routed_spec who d : routed who d = true <-> destination_of d = Some who.
Proof.
  destruct who,d; cbn [routed destination_of]; try intuition congruence.
  rewrite Nat.eqb_eq. intuition congruence.
Qed.

Fixpoint receive {A : Type} who (vs : list A) ds :=
  match vs,ds with
  | v::tail,d::rest =>
      let more := receive who tail rest in
      if routed who d then v::more else more
  | _,_ => []
  end.

Lemma receive_map {A B : Type} (f : A -> B) who vs ds :
  map f (receive who vs ds) = receive who (map f vs) ds.
Proof.
  revert ds. induction vs as [|v vs IH]; intros [|d ds]; try reflexivity.
  cbn [receive map]. destruct (routed who d); cbn [map]; now rewrite IH.
Qed.

Lemma receive_in {A : Type} who (vs : list A) ds :
  incl (receive who vs ds) vs.
Proof.
  revert ds. induction vs as [|v vs IH]; intros [|d ds]; cbn [receive]; try apply incl_nil_l.
  destruct (routed who d); intros x I.
  - destruct I as [<-|I]; [now left|right; exact (IH _ _ I)].
  - right. exact (IH _ _ I).
Qed.

Lemma receive_unique {A : Type} who (vs : list A) ds :
  NoDup vs -> NoDup (receive who vs ds).
Proof.
  revert ds. induction vs as [|v vs IH]; intros [|d ds] N; try constructor.
  cbn [receive]. apply NoDup_cons_iff in N as [A0 B].
  destruct (routed who d); [constructor|now apply IH].
  - intro I. apply A0. exact (receive_in _ _ _ v I).
  - now apply IH.
Qed.

Lemma receive_live who w t vs ds :
  Forall (current_view w) vs -> Forall2 (fulfills w t) vs ds ->
  Forall (current_view t) (receive who vs ds).
Proof.
  intros A B. induction B as [|v d vs ds F B IH]; [constructor|].
  apply Forall_cons_iff in A as [H T]. cbn [receive].
  destruct (routed who d) eqn:E; [constructor|auto].
  - apply (still_live _ _ _ _ H F). destruct d; [destruct who; discriminate|reflexivity|reflexivity].
  - auto.
Qed.

Theorem receive_ready who w t vs ds :
  ready_views w vs -> loan_balance w t vs ds -> ready_views t (receive who vs ds).
Proof.
  intros [S [N A]] [P _ _ B]. split; [exact (steps_safe _ _ S P)|]. split.
  - rewrite receive_map. now apply receive_unique.
  - exact (receive_live _ _ _ _ _ A B).
Qed.

(* An individual formal is available exactly to the declared receiver.
   A duplicate ID at a different position cannot defeat this test. *)
Lemma receive_exact who vs ds i v d :
  NoDup (map source_id vs) -> nth_error vs i = Some v -> nth_error ds i = Some d ->
  (In (source_id v) (map source_id (receive who vs ds)) <-> destination_of d = Some who).
Proof.
  rewrite receive_map, <- routed_spec. revert vs ds.
  induction i as [|i IH]; intros [|x xs] [|y ys] N V D; try discriminate;
    apply NoDup_cons_iff in N as [A B]; cbn [map receive].
  - injection V as ->. injection D as ->. destruct (routed who d); [simpl; tauto|].
    split; [intro I; exfalso; apply A; exact (receive_in _ _ _ _ I)|discriminate].
  - assert (K : source_id x <> source_id v).
    { intro E. apply A. rewrite E. apply in_map. exact (nth_error_In xs i V). }
    specialize (IH xs ys B V D).
    destruct (routed who y); cbn [In]; tauto.
Qed.

Lemma receive_handle who vs ds i v d :
  NoDup (map source_id vs) -> nth_error vs i = Some v -> nth_error ds i = Some d ->
  (In v (receive who vs ds) <-> destination_of d = Some who).
Proof.
  intros N V D. rewrite <- (receive_exact who _ _ _ _ _ N V D).
  split; [apply in_map|]. intro I. apply in_map_iff in I as (u & E & U).
  rewrite <- (same_origin _ _ _ N (receive_in _ _ _ _ U) (nth_error_In _ _ V) E).
  exact U.
Qed.

Lemma paired_at {A B} (R : A -> B -> Prop) xs ys i x :
  Forall2 R xs ys -> nth_error xs i = Some x ->
  exists y, nth_error ys i = Some y /\ R x y.
Proof.
  intro H. revert i. induction H; intros [|i] E; try discriminate.
  - injection E as ->. now exists y.
  - now apply IHForall2.
Qed.

Theorem loan_exit_exact c f w vs rep i v :
  checks_loans c f -> ready_views w vs -> map view_mode vs = parameters c ->
  f w vs = Some rep -> nth_error vs i = Some v ->
  exists ds d, effects c (outcome rep) = Some ds /\ actions rep = ds /\
    nth_error ds i = Some d /\ fulfills w (loan_world rep) v d /\
    forall who, In v (receive who vs (actions rep)) <->
                destination_of d = Some who.
Proof.
  intros F Ready Args E V. destruct (F _ _ Ready Args) as (r & R & Shape & B).
  rewrite E in R. injection R as <-.
  destruct (paired_at _ _ _ _ _ (exact_loans _ _ _ _ B) V) as (d & D & H).
  exists (actions rep),d. split; [exact Shape|]. split; [reflexivity|].
  split; [exact D|]. split; [exact H|].
  intro who. exact (receive_handle _ _ _ _ _ _ (proj1 (proj2 Ready)) V D).
Qed.

Corollary released_forever w t v :
  safe w -> fulfills w t v Release -> steps w t ->
  forall u, steps t u -> read_view u v = None /\
    forall op, perform u (source_id v) (loan_id v) op = None.
Proof.
  intros S [_ [_ X]] P u Q. pose proof (invalid_later _ _ _ _ (X eq_refl) Q) as Gone.
  split; [now apply invalid_no_read|].
  intro op. exact (invalid_no_operation _ _ _ _ (steps_safe _ _ (steps_safe _ _ S P) Q) Gone).
Qed.

(* The recipient can release its own views, leaving the other holders'
   slots unchanged. It must start in the reported world. *)
Definition release_received who vs rep :=
  let xs := receive who vs (actions rep) in
  settle_views (loan_world rep) xs (repeat Release (length xs)).

Theorem receiver_can_release who w vs rep c :
  ready_views w vs -> meets_loans c w vs rep ->
  let xs := receive who vs (actions rep) in
  exists t, release_received who vs rep = Some t /\
    loan_balance (loan_world rep) t xs (repeat Release (length xs)) /\
    forall other v, other <> who -> In v (receive other vs (actions rep)) ->
      slots t (source_id v) = slots (loan_world rep) (source_id v).
Proof.
  intros Ready [_ B] xs.
  destruct (settle_views_sound _ _ (repeat Release (length xs))
    (receive_ready who _ _ _ _ Ready B) (eq_sym (repeat_length _ _))) as (t & E & Paid).
  exists t. split; [exact E|]. split; [exact Paid|].
  intros other v Diff I. apply (loan_frame _ _ _ _ Paid).
  pose proof (receive_in _ _ _ _ I) as V. apply In_nth_error in V as (i & V).
  destruct (paired_at _ _ _ _ _ (exact_loans _ _ _ _ B) V) as (d & D & _).
  pose proof (proj2 Ready) as [N _].
  assert (O : destination_of d = Some other).
  { apply (proj1 (receive_exact _ _ _ _ _ _ N V D)). now apply in_map. }
  unfold xs. rewrite (receive_exact _ _ _ _ _ _ N V D). congruence.
Qed.
