(* One linear obligation per borrowed argument, including a shared
   argument. The allocation, address, tag and mode stay together. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames Creation Isolation LinearExit.
Import ListNotations.
Open Scope nat_scope.

Record view := ViewArg {
  source_id : alloc_id;
  view_base : Z;
  loan_id : principal;
  view_mode : mode
}.

Inductive fate := Release | ReturnLoan | Retain (holder : nat).
Definition escapes d := match d with Release => false | _ => true end.
Definition leaf v (parent : chain) := (loan_id v,view_mode v)::parent.
Definition active w v n parent := frame w (source_id v) (view_base v) n (leaf v parent).
Definition current_view w v := exists n parent, active w v n parent.
Definition ready_views w vs :=
  safe w /\ NoDup (map source_id vs) /\ Forall (current_view w) vs.

(* Each argument is indexed by its position, even when two allocations
   issued the same numeric loan tag. None forbids the exit. *)
Record loan_contract := LoanContract {
  parameters : list mode;
  on_success : option (list fate);
  on_failure : option (list fate)
}.
Definition effects c why :=
  match why with Success => on_success c | Failure => on_failure c end.

Record loan_report := LoanReport {
  loan_world : world;
  outcome : exit_kind;
  actions : list fate
}.
Definition loan_proc := world -> list view -> option loan_report.

Definition unchanged_elsewhere w t vs :=
  forall j, ~ In j (map source_id vs) -> slots t j = slots w j.
Definition contents_at w k := option_map cells (slots w k).
Definition remaining v d parent := if escapes d then leaf v parent else parent.

(* The final concrete chain contains exactly the old ancestry, with
   the original leaf still present precisely on a return or retention.
   No call may change a word through a shared loan. *)
Definition fulfills w t v d :=
  (forall n parent, active w v n parent ->
    frame t (source_id v) (view_base v) n (remaining v d parent)) /\
  (view_mode v = Shared -> contents_at t (source_id v) = contents_at w (source_id v)) /\
  (d = Release -> invalid t (source_id v) (loan_id v)).

Record loan_balance w t vs ds : Prop := {
  loan_steps : steps w t;
  same_counter : fresh t = fresh w;
  loan_frame : unchanged_elsewhere w t vs;
  exact_loans : Forall2 (fulfills w t) vs ds
}.

Definition meets_loans c w vs rep :=
  effects c (outcome rep) = Some (actions rep) /\
  loan_balance w (loan_world rep) vs (actions rep).

Definition checks_loans c (f : loan_proc) :=
  forall w vs, ready_views w vs -> map view_mode vs = parameters c ->
    exists rep, f w vs = Some rep /\ meets_loans c w vs rep.

Lemma same_frame w t k a n s :
  safe t -> slots t k = slots w k -> frame w k a n s -> frame t k a n s.
Proof. intros S E [_ A H]. constructor; [exact S|exact A|now rewrite E]. Qed.

Lemma same_active w t v :
  safe t -> slots t (source_id v) = slots w (source_id v) ->
  current_view w v -> current_view t v.
Proof. intros S E (n & p & F). exists n,p. exact (same_frame _ _ _ _ _ _ S E F). Qed.

Lemma current_older w v : current_view w v -> source_id v < fresh w.
Proof.
  intros (n & p & [S _ (z & _ & K)]). exact (proj1 (proj1 S _ _ K)).
Qed.

Lemma invalid_later w t k u :
  invalid w k u -> steps w t -> invalid t k u.
Proof.
  intros [I H] P. destruct (steps_history _ _ P k I) as [J K].
  split; [exact J|]. intros c E. destruct (K _ E) as (d & D & V). now apply V, H.
Qed.

Lemma still_live w t v d :
  current_view w v -> fulfills w t v d -> escapes d = true -> current_view t v.
Proof.
  intros (n & p & F) [K _] E. specialize (K _ _ F). unfold remaining in K.
  rewrite E in K. now exists n,p.
Qed.

Lemma fulfill_same w t v d :
  safe t -> slots t (source_id v) = slots w (source_id v) ->
  escapes d = true -> fulfills w t v d.
Proof.
  intros S E X. split.
  - intros n p F. unfold remaining. rewrite X. exact (same_frame _ _ _ _ _ _ S E F).
  - split; [unfold contents_at; now rewrite E|intros ->; discriminate].
Qed.

Lemma fulfill_after w m t v d :
  steps m t -> safe t -> slots t (source_id v) = slots m (source_id v) ->
  fulfills w m v d -> fulfills w t v d.
Proof.
  intros R S E [F [C X]]. split.
  - intros n p H. exact (same_frame _ _ _ _ _ _ S E (F _ _ H)).
  - split; [unfold contents_at; rewrite E; exact C|].
    intro D. exact (invalid_later _ _ _ _ (X D) R).
Qed.

Lemma fulfill_then w m t v d :
  fulfills w m v ReturnLoan -> fulfills m t v d -> fulfills w t v d.
Proof.
  intros [F [C _]] [G [D X]]. split; [intros n p H; exact (G _ _ (F _ _ H))|].
  split; [intro M; now rewrite (D M), (C M)|exact X].
Qed.

(* Release presents the actual tag to the machine. It may neither end an
   ancestor nor pop some other loan that happens to be current. *)
Definition revoke_view w v := perform w (source_id v) (loan_id v) EndLoan.

Lemma end_view w v n p :
  active w v n p ->
  exists t, revoke_view w v = Some t /\ frame t (source_id v) (view_base v) n p.
Proof.
  intro H. destruct (frame_end _ _ _ _ _ _ _ H) as (t & E & F & _).
  exists t. split; [|exact F]. destruct (content _ _ _ _ _ H) as (z & _ & K).
  unfold release_head in E. rewrite K in E. exact E.
Qed.

Lemma end_keeps_cells w v t :
  revoke_view w v = Some t -> contents_at t (source_id v) = contents_at w (source_id v).
Proof.
  unfold revoke_view, perform, contents_at.
  destruct (slots w (source_id v)) eqn:K; [|discriminate].
  cbn [edit]. destruct (revoke _ _); [|discriminate].
  intro E. injection E as <-. now rewrite slot_here.
Qed.

Definition route_view w v d :=
  match d with Release => revoke_view w v | _ => Some w end.

Theorem route_view_sound w v d :
  current_view w v ->
  exists t, route_view w v d = Some t /\ loan_balance w t [v] [d].
Proof.
  intros (n & p & A). pose proof (frame_safe _ _ _ _ _ A) as S.
  destruct d.
  - destruct (end_view _ _ _ _ A) as (t & E & F). exists t. split; [exact E|].
    constructor.
    + exact (op_step _ _ _ _ _ _ (unchanged w) E).
    + exact (perform_counter _ _ _ _ _ E).
    + intros j N. apply (op_outside _ _ _ _ _ _ E). intros ->. apply N. now left.
    + constructor; [|constructor]. split.
      * intros m q B. destruct (end_view _ _ _ _ B) as (u & P & T).
        rewrite E in P. injection P as <-. exact T.
      * split; [intro; exact (end_keeps_cells _ _ _ E)|].
        intro. exact (revoked_forever _ _ _ _ _ S E (unchanged _)).
  - exists w. split; [reflexivity|]. constructor; [apply unchanged|reflexivity|unfold unchanged_elsewhere; auto|].
    constructor; [apply fulfill_same; auto|constructor].
  - exists w. split; [reflexivity|]. constructor; [apply unchanged|reflexivity|unfold unchanged_elsewhere; auto|].
    constructor; [apply fulfill_same; auto|constructor].
Qed.
