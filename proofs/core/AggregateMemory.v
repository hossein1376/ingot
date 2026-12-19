(* A field moves its ownership packets and retained handles together.
   Receiver labels record the handoff that supplied the field. Its
   current location in the aggregate determines who holds it now. *)
From Stdlib Require Import List Bool ZArith Sorting.Permutation Lia.
Require Import ReadAt Storage Machine Frames LinearExit Creation Isolation
  CallInputs CallFrames LoanContracts LoanBodies LoanRouting LoanParents
  AggregatePlaces AggregateCheck.
Import ListNotations.
Open Scope nat_scope.

Record bundle := Bundle {
  words : list packet;
  retained_views : list view
}.

Inductive obligation := OwnWord (p : packet) | HoldView (v : view).

Definition origin_of c :=
  match c with OwnWord p => resource p | HoldView v => source_id v end.
Definition obligations b :=
  map HoldView (retained_views b) ++ map OwnWord (words b).
Definition contents_of bs := flat_map obligations bs.
Definition inventory_of (x : aggregate bundle) := contents_of (fields x).
Definition origins_of cs := map origin_of cs.

Definition live_claim w c :=
  match c with OwnWord p => deliverable w p | HoldView v => current_view w v end.

Definition valid_claims w cs :=
  safe w /\ NoDup (origins_of cs) /\ Forall (live_claim w) cs.
Definition valid_aggregate w x := valid_claims w (inventory_of x).

Definition dispose w c :=
  match c with
  | OwnWord p => perform w (resource p) 0 (Free (location p))
  | HoldView v => revoke_view w v
  end.

Fixpoint cleanup_fields w cs :=
  match cs with
  | [] => Some w
  | c::tail =>
      match dispose w c with
      | None => None
      | Some m => cleanup_fields m tail
      end
  end.

Definition discharged w t c :=
  match c with
  | OwnWord p => forall u, steps t u -> slots u (resource p) = None
  | HoldView v => fulfills w t v Release
  end.

Record cleaned w t cs : Prop := {
  cleanup_steps : steps w t;
  cleanup_counter : fresh t = fresh w;
  cleanup_outside : forall j, ~ In j (origins_of cs) -> slots t j = slots w j;
  cleanup_exact : Forall (discharged w t) cs
}.

Theorem dispose_one w c :
  live_claim w c -> exists t, dispose w c = Some t /\ cleaned w t [c].
Proof.
  destruct c as [p|v].
  - intros [n F]. destruct (frame_free _ _ _ _ F) as (t & E & _ & P).
    exists t. split; [exact E|]. constructor.
    + exact P.
    + exact (perform_counter _ _ _ _ _ E).
    + intros j N. apply (op_outside _ _ _ _ _ _ E). intros ->. apply N. now left.
    + constructor; [|constructor]. intros u U.
      exact (proj2 (free_forever _ _ _ _ _ _ (frame_safe _ _ _ _ _ F) E U)).
  - intro V. destruct (route_view_sound _ _ Release V) as (t & E & [P C F H]).
    exists t. split; [exact E|]. constructor; [exact P|exact C|exact F|].
    inversion H; subst. constructor; [assumption|constructor].
Qed.

Lemma live_elsewhere w t c :
  safe t -> slots t (origin_of c) = slots w (origin_of c) ->
  live_claim w c -> live_claim t c.
Proof.
  intros S K. destruct c as [p|v].
  - intros [n F]. exists n. exact (same_frame _ _ _ _ _ _ S K F).
  - exact (same_active _ _ _ S K).
Qed.

Lemma discharge_later w m t c :
  steps m t -> safe t -> slots t (origin_of c) = slots m (origin_of c) ->
  discharged w m c -> discharged w t c.
Proof.
  intros P S K. destruct c as [p|v].
  - intros Gone u U. exact (Gone _ (steps_compose _ _ _ P U)).
  - exact (fulfill_after _ _ _ _ _ P S K).
Qed.

Lemma discharge_before w m t c :
  safe m -> slots m (origin_of c) = slots w (origin_of c) ->
  discharged m t c -> discharged w t c.
Proof.
  intros S K. destruct c as [p|v]; [trivial|].
  exact (fulfill_then _ _ _ _ _ (fulfill_same _ _ _ ReturnLoan S K eq_refl)).
Qed.

Theorem cleanup_sound w cs :
  valid_claims w cs -> exists t, cleanup_fields w cs = Some t /\ cleaned w t cs.
Proof.
  revert w. induction cs as [|c cs IH]; intros w [S [N L]].
  - exists w. split; [reflexivity|].
    constructor; [apply unchanged|reflexivity|auto|constructor].
  - apply NoDup_cons_iff in N as [J N]. apply Forall_cons_iff in L as [H L].
    destruct (dispose_one _ _ H) as (m & E & [P A F D]).
    pose proof (steps_safe _ _ S P) as M.
    assert (K : forall b, In b cs -> slots m (origin_of b) = slots w (origin_of b)).
    { intros b I. apply F. intros [X|[]]. apply J. rewrite X. now apply in_map. }
    assert (V : Forall (live_claim m) cs).
    { rewrite Forall_forall in L |- *. intros b I. exact (live_elsewhere _ _ _ M (K _ I) (L _ I)). }
    destruct (IH _ (conj M (conj N V))) as (t & Run & [Q B G T]).
    exists t. split; [cbn [cleanup_fields]; now rewrite E|]. constructor.
    + exact (steps_compose _ _ _ P Q).
    + congruence.
    + intros j Z. unfold origins_of in *. cbn [map In] in *. rewrite G by tauto.
      apply F. tauto.
    + constructor.
      * apply Forall_cons_iff in D as [Done _].
        exact (discharge_later _ _ _ _ Q (steps_safe _ _ M Q) (G _ J) Done).
      * rewrite Forall_forall in T |- *. intros b I.
        exact (discharge_before _ _ _ _ M (K _ I) (T _ I)).
Qed.

Lemma cleanup_append w m a b :
  cleanup_fields w a = Some m -> cleanup_fields w (a ++ b) = cleanup_fields m b.
Proof.
  revert w. induction a as [|c a IH]; intros w E; cbn [app cleanup_fields] in *.
  - now injection E as <-.
  - destruct (dispose _ _); [now apply IH|discriminate].
Qed.

Lemma contents_append a b :
  contents_of (a ++ b) = contents_of a ++ contents_of b.
Proof. apply flat_map_app. Qed.

Lemma contents_permutation xs ys :
  Permutation xs ys -> Permutation (contents_of xs) (contents_of ys).
Proof. apply Permutation_flat_map. Qed.

Lemma claims_permutation w a b :
  valid_claims w a -> Permutation a b -> valid_claims w b.
Proof.
  intros [S [N V]] P. split; [exact S|]. split.
  - exact (Permutation_NoDup (Permutation_map origin_of P) N).
  - exact (Permutation_Forall P V).
Qed.

Lemma claims_split w a b :
  valid_claims w (a ++ b) -> valid_claims w a /\ valid_claims w b.
Proof.
  intros [S [N V]]. unfold origins_of in N. rewrite map_app in N.
  rewrite Forall_app in V. split; split; try exact S; split; try tauto.
  - exact (NoDup_app_remove_r _ _ N).
  - exact (NoDup_app_remove_l _ _ N).
Qed.

Lemma cleanup_partition w gone keep :
  valid_claims w (gone ++ keep) ->
  exists t, cleanup_fields w gone = Some t /\ cleaned w t gone /\ valid_claims t keep.
Proof.
  intro H. destruct (claims_split _ _ _ H) as [First [S [N V]]].
  destruct (cleanup_sound _ _ First) as (t & E & B).
  exists t. split; [exact E|]. split; [exact B|].
  pose proof (steps_safe _ _ S (cleanup_steps _ _ _ B)) as Safe.
  split; [exact Safe|]. split; [exact N|].
  destruct H as [_ [U _]]. unfold origins_of in U. rewrite map_app in U.
  rewrite Forall_forall in V |- *. intros c I. apply (live_elsewhere w t c Safe); [|now apply V].
  apply (cleanup_outside _ _ _ B). apply (apart _ _ U). now apply in_map.
Qed.

(* The evaluator follows the actual tree. Only explicit destruction
   executes machine operations. *)
Definition run_field_op op w x :=
  match edit_fields op x with
  | Some (y,spent) => option_map (fun t => (t,y,spent)) (cleanup_fields w (contents_of spent))
  | None => None
  end.

Theorem field_step_sound op w x s :
  valid_aggregate w x -> check_edit op (skeleton x) = Some s ->
  exists t y spent, run_field_op op w x = Some (t,y,spent) /\
    skeleton y = s /\ valid_aggregate t y /\
    Permutation (fields x) (spent ++ fields y) /\
    cleanup_fields w (contents_of spent) = Some t /\ cleaned w t (contents_of spent).
Proof.
  intros H Check. rewrite check_edit_exact in Check.
  unfold run_field_op. destruct (edit_fields _ _) as [[y spent]|] eqn:E; [|discriminate].
  injection Check as <-. pose proof (edit_partition _ _ _ _ E) as P.
  pose proof (contents_permutation _ _ P) as B. rewrite contents_append in B.
  destruct (cleanup_partition _ _ _ (claims_permutation _ _ _ H B)) as (t & Run & Bill & V).
  rewrite Run. exists t,y,spent. exact (conj eq_refl
    (conj eq_refl (conj V (conj P (conj Run Bill))))).
Qed.

Theorem move_keeps_world w x p q t y spent :
  run_field_op (MoveField p q) w x = Some (t,y,spent) ->
  t = w /\ project p y = Some Hole /\
  forall suffix, project (q ++ suffix) y = project (p ++ suffix) x.
Proof.
  unfold run_field_op. destruct (edit_fields _ _) as [[z gone]|] eqn:E; [|discriminate].
  destruct (move_subtree _ _ _ _ _ E) as (-> & Src & Dst & _).
  intro H. injection H as <- <- <-. auto.
Qed.
