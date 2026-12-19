(* All branch choices are external. Both arms must check, including
   failure after earlier moves or partial destruction. *)
From Stdlib Require Import List Bool ZArith Sorting.Permutation Lia.
Require Import ReadAt Storage Machine Frames LinearExit Creation Isolation
  CallInputs CallFrames LoanContracts LoanBodies LoanRouting LoanParents
  AggregatePlaces AggregateCheck AggregateMemory Receipts Funding.
Import ListNotations.
Open Scope nat_scope.

Record field_report := FieldReport {
  field_result : exit_kind;
  field_world : world;
  destroyed_fields : list bundle;
  returned_value : aggregate bundle
}.

Definition prepend_destroyed bs r :=
  FieldReport (field_result r) (field_world r) (bs ++ destroyed_fields r) (returned_value r).

Fixpoint run_fields (choices : nat -> exit_kind) w x p :=
  match p with
  | StepField op rest =>
      match run_field_op op w x with
      | Some (m,y,spent) => option_map (prepend_destroyed spent) (run_fields choices m y rest)
      | None => None
      end
  | OnResult l r =>
      let tail := fun n => choices (S n) in
      match choices 0 with
      | Success => run_fields tail w x l
      | Failure => run_fields tail w x r
      end
  | ExitFields why out => option_map (FieldReport why w []) (handoff out x)
  end.

Definition spent_claims r := contents_of (destroyed_fields r).
Definition returned_claims r := inventory_of (returned_value r).

(* Replaying the list of destroyed bundles yields exactly the final
   world. Moves never enter that list. *)
Lemma replay_fields p w x choices :
  check_fields (skeleton x) p = true -> valid_aggregate w x ->
  exists r, run_fields choices w x p = Some r /\
    Permutation (fields x) (destroyed_fields r ++ fields (returned_value r)) /\
    cleanup_fields w (spent_claims r) = Some (field_world r).
Proof.
  revert w x choices. induction p as [op rest IH|l L r R|why out];
    intros w x choices Check V; cbn [check_fields] in Check; cbn [run_fields].
  - destruct (check_edit _ _) as [s|] eqn:C; [|discriminate].
    destruct (field_step_sound _ _ _ _ V C) as (m & y & spent & E & <- & H & P & D & _).
    destruct (IH _ _ choices Check H) as (rep & Run & Q & T).
    rewrite E, Run. eexists. split; [reflexivity|].
    cbn [prepend_destroyed field_world destroyed_fields returned_value spent_claims].
    split.
    + rewrite <- app_assoc. etransitivity; [exact P|now apply Permutation_app_head].
    + unfold spent_claims. cbn [prepend_destroyed destroyed_fields].
      rewrite contents_append, (cleanup_append _ _ _ _ D). exact T.
  - apply andb_true_iff in Check as [A B]. destruct (choices 0).
    + exact (L _ _ _ A V).
    + exact (R _ _ _ B V).
  - rewrite skeleton_handoff in Check. destruct (handoff _ _) eqn:H; [|discriminate].
    eexists. split; [reflexivity|]. split; [exact (handoff_exact _ _ _ H)|reflexivity].
Qed.

Record field_balance w x r : Prop := {
  bundles_exact : Permutation (fields x) (destroyed_fields r ++ fields (returned_value r));
  origins_unique : NoDup (origins_of (spent_claims r ++ returned_claims r));
  cleanup_replay : cleanup_fields w (spent_claims r) = Some (field_world r);
  disposal_proof : cleaned w (field_world r) (spent_claims r);
  handoff_ready : valid_aggregate (field_world r) (returned_value r);
  kept_slots : forall c, In c (returned_claims r) ->
    slots (field_world r) (origin_of c) = slots w (origin_of c)
}.

Theorem aggregate_sound p w x :
  check_fields (skeleton x) p = true -> valid_aggregate w x ->
  forall choices, exists r, run_fields choices w x p = Some r /\ field_balance w x r.
Proof.
  intros C V choices. destruct (replay_fields _ _ _ choices C V) as (r & Run & P & D).
  pose proof (contents_permutation _ _ P) as Q. rewrite contents_append in Q.
  pose proof (claims_permutation _ _ _ V Q) as Ready.
  destruct (cleanup_partition _ _ _ Ready) as (t & E & H & K).
  unfold spent_claims in D. rewrite D in E. injection E as <-.
  destruct Ready as [_ [N _]]. exists r. split; [exact Run|].
  constructor; [exact P|exact N|exact D|exact H|exact K|].
  intros c I. apply (cleanup_outside _ _ _ H).
  unfold origins_of in N. rewrite map_app in N. apply (apart _ _ N). now apply in_map.
Qed.

Theorem every_origin_once w x r :
  field_balance w x r ->
  let seen := origins_of (spent_claims r ++ returned_claims r) in
  forall k, count_occ Nat.eq_dec seen k =
    if in_dec Nat.eq_dec k (origins_of (inventory_of x)) then 1 else 0.
Proof.
  intros [P N _ _ _ _] seen k. pose proof (contents_permutation _ _ P) as Q.
  rewrite contents_append in Q. pose proof (Permutation_map origin_of Q) as B.
  change (Permutation (origins_of (inventory_of x)) seen) in B.
  destruct (in_dec _ _ _) as [I|I].
  - apply (proj1 (NoDup_count_occ' _ _) N). exact (Permutation_in _ B I).
  - apply (proj1 (count_occ_not_In _ _ _)). intros H.
    exact (I (Permutation_in _ (Permutation_sym B) H)).
Qed.

(* A returned handle keeps the exact chain and permissions it had on
   entry. The source allocation cannot be freed while it survives. *)
Theorem surviving_view w x r v :
  field_balance w x r -> In (HoldView v) (returned_claims r) ->
  fulfills w (field_world r) v ReturnLoan /\
  (exists z, read_view (field_world r) v = Some z /\ i64 z) /\
  forall u a, perform (field_world r) (source_id v) u (Free a) = None.
Proof.
  intros [_ _ _ _ [S [_ L]] K] I. rewrite Forall_forall in L.
  pose proof (fulfill_same w _ v ReturnLoan S (K _ I) eq_refl) as F.
  split; [exact F|]. exact (escape_access _ _ v ReturnLoan (L _ I)
      (fulfill_same _ _ _ ReturnLoan S eq_refl eq_refl) eq_refl).
Qed.

Theorem consumed_view w x r v :
  valid_aggregate w x -> field_balance w x r -> In (HoldView v) (spent_claims r) ->
  fulfills w (field_world r) v Release /\
  forall t, steps (field_world r) t -> read_view t v = None /\
    forall op, perform t (source_id v) (loan_id v) op = None.
Proof.
  intros [S _] [_ _ _ [P _ _ D] _ _] I. rewrite Forall_forall in D.
  exact (conj (D _ I) (released_forever _ _ _ S (D _ I) P)).
Qed.

Lemma field_holds bs b v :
  In b bs -> In v (retained_views b) -> In (HoldView v) (contents_of bs).
Proof.
  intros I V. apply in_flat_map. exists b. split; [exact I|].
  apply in_app_iff. left. now apply in_map.
Qed.

Lemma projected_field_in (x : aggregate bundle) p b :
  project p x = Some (Field b) -> In b (fields x).
Proof.
  intro E. pose proof (proj1 (field_split _ _ _ Hole E)) as Split.
  apply (Permutation_in _ (Permutation_sym Split)). now left.
Qed.

(* State the local lifetime rule while the remaining tree may still
   contain holes. No assumption about a later exit is needed. *)
Theorem partial_destruction w x p s :
  valid_aggregate w x -> check_edit (DestroyAt p) (skeleton x) = Some s ->
  exists t y a,
    project p x = Some a /\
    run_field_op (DestroyAt p) w x = Some (t,y,fields a) /\
    project p y = Some Hole /\ valid_aggregate t y /\
    (forall b v, In b (fields a) -> In v (retained_views b) ->
      fulfills w t v Release) /\
    (forall q b v, separate_paths p q = true -> project q x = Some (Field b) ->
      In v (retained_views b) -> project q y = Some (Field b) /\
      slots t (source_id v) = slots w (source_id v) /\ current_view t v).
Proof.
  intros V C. destruct (field_step_sound _ _ _ _ V C) as (t & y & gone & Run & _ & R & P & _ & D).
  assert (E : edit_fields (DestroyAt p) x = Some (y,gone)).
  { unfold run_field_op in Run.
    destruct (edit_fields _ _) as [[z bs]|]; [|discriminate].
    destruct (cleanup_fields _ _); [now injection Run as _ -> ->|discriminate]. }
  destruct (destroy_subtree _ _ _ _ E) as (a & A & -> & HoleAt & Frame).
  exists t,y,a. split; [exact A|]. split; [exact Run|]. split; [exact HoleAt|].
  split; [exact R|]. split.
  - intros b v I L. pose proof (cleanup_exact _ _ _ D) as Paid.
    rewrite Forall_forall in Paid. exact (Paid _ (field_holds _ _ _ I L)).
  - intros q b v Sep Q L. rewrite <- (Frame _ Sep) in Q.
    pose proof (field_holds _ _ _ (projected_field_in _ _ _ Q) L) as I.
    split; [exact Q|]. split.
    + pose proof (contents_permutation _ _ P) as B. rewrite contents_append in B.
      destruct (claims_permutation _ _ _ V B) as [_ [N _]].
      unfold origins_of in N. rewrite map_app in N.
      apply (cleanup_outside _ _ _ D). apply (apart _ _ N).
      exact (in_map origin_of _ _ I).
    + destruct R as [_ [_ T]]. rewrite Forall_forall in T. exact (T _ I).
Qed.

(* Follow a particular loan from an initial path. Its original bundle
   is indivisible, even when a surrounding product is consumed in parts. *)
Theorem lifetime_of_field w x r p b v :
  valid_aggregate w x -> field_balance w x r ->
  project p x = Some (Field b) -> In v (retained_views b) ->
  (In b (destroyed_fields r) /\ ~ In b (fields (returned_value r)) /\
   fulfills w (field_world r) v Release) \/
  (In b (fields (returned_value r)) /\ ~ In b (destroyed_fields r) /\
   fulfills w (field_world r) v ReturnLoan).
Proof.
  intros H B P V.
  pose proof (projected_field_in _ _ _ P) as I.
  pose proof (origins_unique _ _ _ B) as N. unfold origins_of in N. rewrite map_app in N.
  assert (Disjoint : In b (fields (returned_value r)) -> ~ In b (destroyed_fields r)).
  { intros K D. eapply (apart _ _ N (origin_of (HoldView v)));
      apply in_map; eapply field_holds; eassumption. }
  apply (Permutation_in _ (bundles_exact _ _ _ B)) in I. apply in_app_iff in I as [D|K].
  - left. split; [exact D|]. split; [tauto|].
    exact (proj1 (consumed_view _ _ _ _ H B (field_holds _ _ _ D V))).
  - right. split; [exact K|]. split; [exact (Disjoint K)|].
    exact (proj1 (surviving_view _ _ _ _ B (field_holds _ _ _ K V))).
Qed.

(* Only owned words count as resources in the allocation ledger.
   Ending a loan never pays for deallocating its source. *)
Definition word_ids (cs : list obligation) :=
  flat_map (fun c => match c with OwnWord p => [resource p] | HoldView _ => [] end) cs.

Theorem account_fields w x r :
  field_balance w x r ->
  funded w (field_world r) (word_ids (spent_claims r))
    (word_ids (inventory_of x)) (word_ids (returned_claims r)).
Proof.
  intros [P _ _ [S C _ D] _ _]. apply no_creation; [exact C|]. constructor.
  - exact S.
  - intros u U k I. apply in_flat_map in I as ([p|v] & H & I); [|contradiction].
    destruct I as [<-|[]]. rewrite Forall_forall in D. exact (D _ H u U).
  - pose proof (contents_permutation _ _ P) as B. rewrite contents_append in B.
    unfold word_ids. rewrite <- flat_map_app. now apply Permutation_flat_map.
Qed.

(* A component runs only on the tree it holds. A separate component,
   including another recipient's fields, can stay outside its input. *)
Theorem framed_aggregate_sound w x other p :
  valid_aggregate w (Product x other) -> check_fields (skeleton x) p = true ->
  forall choices, exists r,
    run_fields choices w x p = Some r /\ field_balance w x r /\
    valid_aggregate (field_world r) (Product (returned_value r) other) /\
    forall c, In c (inventory_of other) ->
      slots (field_world r) (origin_of c) = slots w (origin_of c).
Proof.
  intros V C choices.
  unfold valid_aggregate, inventory_of in V. cbn [fields] in V. rewrite contents_append in V.
  destruct (claims_split _ _ _ V) as [X _].
  destruct (aggregate_sound _ _ _ C X choices) as (r & Run & B).
  exists r. split; [exact Run|]. split; [exact B|].
  pose proof (contents_permutation _ _ (bundles_exact _ _ _ B)) as P.
  rewrite contents_append in P.
  pose proof (claims_permutation _ _ _ V (Permutation_app_tail _ P)) as Ready.
  rewrite <- app_assoc in Ready.
  destruct (cleanup_partition _ _ _ Ready) as (t & E & Done & R).
  fold (spent_claims r) in E. rewrite (cleanup_replay _ _ _ B) in E. injection E as <-.
  split.
  - unfold valid_aggregate, inventory_of. cbn [fields]. now rewrite contents_append.
  - intros c I. apply (cleanup_outside _ _ _ Done).
    destruct Ready as [_ [N _]]. unfold origins_of in N. rewrite map_app in N.
    apply (apart _ _ N). apply in_map, in_app_iff. now right.
Qed.
