(* A borrower receives a fresh child, never the caller's parent handle.
   The original parent may itself be a loan. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames Creation Isolation LinearExit LoanContracts.
Import ListNotations.
Open Scope nat_scope.

Definition grant_at w k u :=
  match slots w k with Some c => effective (ledger c) u | None => None end.

Lemma exclusive_parent_busy a n v p :
  sound_book a (a+8)%Z (canonical a n (leaf v p)) ->
  kind p = Exclusive ->
  effective (canonical a n (leaf v p)) (key p) = None.
Proof.
  intros H K. unfold effective.
  change (key p) with (tag (node a p)).
  assert (I : In (node a p) (loans (canonical a n (leaf v p)))).
  { right. apply head_in. }
  rewrite (get_exact _ _ _ _ H I).
  assert (B : busy (canonical a n (leaf v p)) (tag (node a p)) = true).
  { apply existsb_exists. exists (node a (leaf v p)). split; [apply head_in|].
    apply below_spec. change (In (key p) (lineage p)).
    rewrite <- (lineage_nodes a p).
    change (In (tag (node a p)) (map tag (nodes a p))). apply in_map. apply head_in. }
  rewrite B. cbn [node region interval access]. now rewrite K.
Qed.

(* Exclusive access is suspended exactly while the child survives.
   A shared parent remains readable throughout. *)
Theorem parent_permission w t v d n p :
  active w v n p -> fulfills w t v d ->
  grant_at t (source_id v) (key p) =
    if escapes d && negb (sharedb (kind p)) then None
    else Some (interval (view_base v) (kind p)).
Proof.
  intros H [F _]. specialize (F _ _ H).
  destruct (content _ _ _ _ _ F) as (z & _ & Slot).
  pose proof (framed_book _ _ _ _ _ F) as B.
  unfold grant_at. rewrite Slot. cbn [ledger cell_at].
  unfold remaining in *. destruct (escapes d) eqn:E.
  - destruct (kind p) eqn:K.
    + cbn [sharedb negb andb]. rewrite <- K. apply usable_grant; [exact B|].
      right. split; [exact K|]. now exists [(loan_id v,view_mode v)].
    + exact (exclusive_parent_busy _ _ _ _ B K).
  - exact (usable_grant _ _ _ _ B (or_introl eq_refl)).
Qed.

Definition lend_view w k a u m :=
  match acquire w k a u m with
  | Some (t,j) => Some (t,ViewArg k a j m)
  | None => None
  end.

Lemma lend_view_sound w k a n p m :
  frame w k a n p -> (m = Exclusive -> kind p = Exclusive) ->
  exists t, lend_view w k a (key p) m = Some (t,ViewArg k a n m) /\
    active t (ViewArg k a n m) (S n) p /\ steps w t /\ fresh t = fresh w /\
    forall j, j <> k -> slots t j = slots w j.
Proof.
  intros F M. destruct (frame_lend _ _ _ _ _ _ F M) as (t & A & H & R).
  exists t. split; [unfold lend_view; now rewrite A|].
  split; [exact H|]. split; [exact R|].
  unfold acquire in A. destruct (slots w k); [|discriminate].
  destruct (perform _ _ _ _) eqn:P; [|discriminate]. injection A as <- _.
  split; [exact (perform_counter _ _ _ _ _ P)|]. intros j J. exact (op_outside _ _ _ _ _ _ P J).
Qed.

Definition lend_and_call (f : loan_proc) w k a u m :=
  match lend_view w k a u m with
  | Some (t,v) => option_map (pair v) (f t [v])
  | None => None
  end.

Theorem lend_and_call_sound c f w k a n p m :
  checks_loans c f -> parameters c = [m] ->
  frame w k a n p -> (m = Exclusive -> kind p = Exclusive) ->
  exists rep d,
    lend_and_call f w k a (key p) m = Some (ViewArg k a n m,rep) /\
    effects c (outcome rep) = Some [d] /\ actions rep = [d] /\
    steps w (loan_world rep) /\ fresh (loan_world rep) = fresh w /\
    (forall j, j <> k -> slots (loan_world rep) j = slots w j) /\
    frame (loan_world rep) k a (S n) (remaining (ViewArg k a n m) d p) /\
    (d = Release -> invalid (loan_world rep) k n) /\
    grant_at (loan_world rep) k (key p) =
      if escapes d && negb (sharedb (kind p)) then None else Some (interval a (kind p)).
Proof.
  intros Valid Args F M.
  destruct (lend_view_sound _ _ _ _ _ _ F M) as (t & E & H & P & K & G).
  assert (Ready : ready_views t [ViewArg k a n m]).
  { split; [exact (frame_safe _ _ _ _ _ H)|]. split.
    - constructor; [intro I; inversion I|constructor].
    - constructor; [now exists (S n),p|constructor]. }
  destruct (Valid _ _ Ready (eq_sym Args)) as (rep & Run & Shape & [Q L U B]).
  destruct (actions rep) as [|d [|e ds]] eqn:D; try (apply Forall2_length in B; discriminate).
  inversion B as [|? ? ? ? A _]; subst.
  exists rep,d. unfold lend_and_call. rewrite E, Run.
  split; [reflexivity|]. split; [exact Shape|]. split; [exact D|].
  split; [exact (steps_compose _ _ _ P Q)|]. split; [congruence|].
  split.
  - intros j J. rewrite U; [exact (G _ J)|]. cbn [map source_id In]. intuition congruence.
  - exact (conj (proj1 A _ _ H) (conj (proj2 (proj2 A)) (parent_permission _ _ _ _ _ _ H A))).
Qed.

(* An escaping loan still authorizes a read. Even a valid owner handle
   cannot free the storage while that loan is present. *)
Theorem escape_access w t v d :
  current_view w v -> fulfills w t v d -> escapes d = true ->
  (exists z, read_word t (source_id v) (loan_id v) (view_base v) = Some z /\ i64 z) /\
  (forall u a, perform t (source_id v) u (Free a) = None).
Proof.
  intros V H X. destruct (still_live _ _ _ _ V H X) as (n & p & F).
  split; [exact (frame_read _ _ _ _ _ _ F (or_introl eq_refl))|].
  intros u a. destruct (content _ _ _ _ _ F) as (z & _ & K).
  unfold perform. rewrite K.
  pose proof (framed_book _ _ _ _ _ F) as B.
  pose proof (head_in (view_base v) (leaf v p)) as L.
  assert (Old : 0 < loan_id v).
  { apply (older _ _ _ B _ 0 L). change (In 0 (lineage p)).
    unfold lineage. apply in_app_iff. now right; left. }
  cbn [edit]. destruct (unborrowed _) eqn:E; [|now rewrite andb_false_r].
  pose proof (proj1 (unborrowed_spec _) E _ L) as Zero.
  change (loan_id v = 0) in Zero. lia.
Qed.
