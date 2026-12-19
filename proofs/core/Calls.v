(* Independently checked procedures compose in continuation-passing form.
   The first n owners move into the callee. The rest stay with the caller.
   A return or failure selects exactly one continuation. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Machine LinearExit Funding CallInputs Contracts CallFrames.
Import ListNotations.
Open Scope nat_scope.

Definition compatible_exit outer next committed_ports why :=
  match ports next why with
  | None => true
  | Some ds => permits_exit outer why (ds ++ committed_ports)
  end.

Definition compatible_arm outer sub (branches : exit_kind -> contract) why :=
  match ports sub why with
  | None => true
  | Some ds =>
      let next := branches why in
      let xs := external_ports ds in
      (arity next =? length (filter to_caller ds) + (arity outer - arity sub)) &&
      compatible_exit outer next xs Success && compatible_exit outer next xs Failure
  end.

Definition linkable outer sub branches :=
  (arity sub <=? arity outer) &&
  compatible_arm outer sub branches Success && compatible_arm outer sub branches Failure.

Definition boundary outer next (ps : list packet) :=
  forall why ds, ports next why = Some ds ->
    ports outer why = Some (ds ++ map receiver ps).

Lemma link_arity outer sub branches :
  linkable outer sub branches = true -> arity sub <= arity outer.
Proof. unfold linkable. rewrite !andb_true_iff, Nat.leb_le. tauto. Qed.

Lemma arm_checked outer sub branches rep keep :
  linkable outer sub branches = true ->
  length keep = arity outer - arity sub ->
  ports sub (reason rep) = Some (map receiver (outgoing rep)) ->
  length (resume_args rep keep) = arity (branches (reason rep)) /\
  boundary outer (branches (reason rep)) (committed rep).
Proof.
  unfold linkable. rewrite !andb_true_iff. intros [[_ L] R] Len P.
  assert (C : compatible_arm outer sub branches (reason rep) = true)
    by (destruct (reason rep); assumption).
  unfold compatible_arm in C. rewrite P, !andb_true_iff, Nat.eqb_eq in C.
  destruct C as [[Size A] B]. destruct (split_receivers (outgoing rep)) as [T U].
  split.
  - unfold resume_args. rewrite length_app, Len, Size, <- T. now rewrite length_map.
  - intros why ds E. unfold committed. rewrite U. apply permits_spec.
    assert (X : compatible_exit outer (branches (reason rep))
      (external_ports (map receiver (outgoing rep))) why = true)
      by (destruct why; assumption).
    unfold compatible_exit in X. now rewrite E in X.
Qed.

(* Committed packets follow the continuation's own packets in the
   enclosing report. Internal returns are not recorded a second time. *)
Definition join_reports first last :=
  Report (reason last) (final_world last) (consumed first ++ consumed last)
    (outgoing last ++ committed first).

Definition finish_call rep a :=
  match a with
  | Waiting t used pending =>
      Waiting t (consumed rep ++ used) (pending ++ ids (committed rep))
  | Finished last => Finished (join_reports rep last)
  end.

Definition invoke n (f : procedure) (next : exit_kind -> procedure) : procedure :=
  fun offer k w ps =>
    let args := firstn n ps in
    let keep := skipn n ps in
    match f offer k w args with
    | None => None
    | Some (Waiting t used pending) => Some (Waiting t used (pending ++ ids keep))
    | Some (Finished rep) => option_map (finish_call rep)
        (next (reason rep) offer k (final_world rep) (resume_args rep keep))
    end.

Lemma pending_call outer sub w args keep t used pending :
  respects sub w args (Waiting t used pending) ->
  respects outer w (args ++ keep) (Waiting t used (pending ++ ids keep)).
Proof.
  intros [B F _]. constructor.
  - rewrite ids_app. exact (funded_frame _ _ _ _ _ _ B).
  - intros j J N. rewrite ids_app, in_app_iff in N. apply F; tauto.
  - exact I.
Qed.

Lemma finish_funded sub next w args keep rep a :
  respects sub w args (Finished rep) ->
  respects next (final_world rep) (resume_args rep keep) a ->
  funded w (after_call (finish_call rep a)) (spent_ids (finish_call rep a))
    (ids (args ++ keep)) (live_ids (finish_call rep a)).
Proof.
  intros H [B _ _].
  pose proof (funded_compose _ _ _ _ _ _ _ _ (call_funds _ _ _ keep _ H)
    (funded_frame _ _ _ _ _ (ids (committed rep)) B)) as Paid.
  destruct a as [t used pending|last]; [exact Paid|].
  cbn [finish_call live_ids join_reports outgoing]. rewrite (ids_app (outgoing last)). exact Paid.
Qed.

Theorem finish_sound outer sub next w args keep rep a :
  safe w -> owned w (args ++ keep) ->
  respects sub w args (Finished rep) ->
  boundary outer next (committed rep) ->
  respects next (final_world rep) (resume_args rep keep) a ->
  respects outer w (args ++ keep) (finish_call rep a).
Proof.
  intros S Own Call Bounds K. constructor.
  - exact (finish_funded _ _ _ _ _ _ _ Call K).
  - pose proof (outside_compose _ _ _ _ _ _ Call (separate _ _ _ _ K)) as F.
    now destruct a.
  - pose proof (outcome_safe _ _ _ _ (outcome_safe _ _ _ _ S Call) K) as Safe.
    pose proof (saved_owners _ _ _ _ Safe (separate _ _ _ _ K)
      (return_ready _ _ _ _ _ S Own Call)) as T.
    destruct a as [t used pending|last]; [exact I|].
    destruct K as [_ _ [Shape D]]. cbn [delivers finish_call join_reports outgoing reason].
    rewrite map_app, Forall_app. exact (conj (Bounds _ _ Shape) (conj D T)).
Qed.

Definition handlers sub (branches : exit_kind -> contract) (next : exit_kind -> procedure) :=
  forall why ds, ports sub why = Some ds -> implements (branches why) (next why).

(* The proof uses the public contract of each component. No premises
   mention its code, successful execution, or a choice of caller branch. *)
Theorem invoke_sound outer sub branches f next :
  linkable outer sub branches = true ->
  implements sub f -> handlers sub branches next ->
  implements outer (invoke (arity sub) f next).
Proof.
  intros Link Callee Arms offer k w ps S Own Len.
  pose proof (link_arity _ _ _ Link) as Bound.
  unfold invoke.
  set (args := firstn (arity sub) ps). set (keep := skipn (arity sub) ps).
  assert (Split : args ++ keep = ps) by apply firstn_skipn.
  assert (Argc : length args = arity sub) by (apply firstn_length_le; lia).
  assert (Saved : length keep = arity outer - arity sub).
  { unfold keep. now rewrite length_skipn, Len. }
  rewrite <- Split in Own |- *.
  destruct (Callee offer k w args S (proj1 (owned_split _ _ _ Own)) Argc)
    as ([t used pending|rep] & Run & Call); rewrite Run.
  - eexists. split; [reflexivity|]. exact (pending_call _ _ _ _ _ _ _ _ Call).
  - destruct (results _ _ _ _ Call) as [Shape _].
    destruct (arm_checked _ _ _ _ _ Link Saved Shape) as [Count Match].
    pose proof (return_ready _ _ _ _ _ S Own Call) as Ready.
    destruct (Arms _ _ Shape offer k _ _ (outcome_safe _ _ _ _ S Call)
      (proj1 (owned_split _ _ _ Ready)) Count) as (a & K & OK).
    cbn [after_call] in K. rewrite K. eexists. split; [reflexivity|].
    exact (finish_sound _ _ _ _ _ _ _ _ S Own Call Match OK).
Qed.

Definition link outer sub branches f next :=
  if linkable outer sub branches then Some (invoke (arity sub) f next) else None.

Corollary link_sound outer sub branches f next g :
  link outer sub branches f next = Some g ->
  implements sub f -> handlers sub branches next -> implements outer g.
Proof.
  unfold link. destruct (linkable _ _ _) eqn:L; [|discriminate].
  intro E. injection E as <-. exact (invoke_sound _ _ _ _ _ L).
Qed.
