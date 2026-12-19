(* The continuation owns only returned arguments. Replay its dispositions
   into the matching original positions. Commitments to other holders
   and releases remain fixed even when the continuation fails. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Machine Frames LinearExit LoanContracts LoanBodies LoanRouting.
Import ListNotations.
Open Scope nat_scope.

Fixpoint compose_actions ds es : option (list fate) :=
  match ds with
  | [] => match es with [] => Some [] | _ => None end
  | ReturnLoan::tail =>
      match es with
      | [] => None
      | e::rest => option_map (cons e) (compose_actions tail rest)
      end
  | d::tail => option_map (cons d) (compose_actions tail es)
  end.

(* The continuation's frame protects every argument it did not
   receive. Distinct allocation IDs make the two cases disjoint. *)
Lemma compose_exact w m t vs ds es fs :
  steps m t -> safe t ->
  Forall2 (fulfills w m) vs ds ->
  Forall2 (fulfills m t) (receive Caller vs ds) es ->
  (forall v d, In (v,d) (combine vs ds) -> routed Caller d = false ->
    slots t (source_id v) = slots m (source_id v)) ->
  compose_actions ds es = Some fs ->
  Forall2 (fulfills w t) vs fs.
Proof.
  intros P S F. revert es fs. induction F as [|v d vs ds H F IH];
    intros es fs G Outside E.
  - destruct es; [injection E as <-; constructor|discriminate].
  - assert (Tail : forall u e, In (u,e) (combine vs ds) -> routed Caller e = false ->
      slots t (source_id u) = slots m (source_id u)).
    { intros u e I. apply Outside. now right. }
    destruct d; cbn [compose_actions] in E; cbn [receive routed] in G.
    + destruct (compose_actions _ _) eqn:C; [|discriminate]. injection E as <-.
      constructor; [|exact (IH _ _ G Tail C)].
      exact (fulfill_after _ _ _ _ _ P S (Outside _ _ (or_introl eq_refl) eq_refl) H).
    + inversion G as [|? e ? rest V T]; subst.
      destruct (compose_actions _ _) eqn:C; [|discriminate]. injection E as <-.
      constructor; [exact (fulfill_then _ _ _ _ _ H V)|exact (IH _ _ T Tail C)].
    + destruct (compose_actions _ _) eqn:C; [|discriminate]. injection E as <-.
      constructor; [|exact (IH _ _ G Tail C)].
      exact (fulfill_after _ _ _ _ _ P S (Outside _ _ (or_introl eq_refl) eq_refl) H).
Qed.

Lemma pair_position (vs : list view) (ds : list fate) v d :
  In (v,d) (combine vs ds) ->
  exists i, nth_error vs i = Some v /\ nth_error ds i = Some d.
Proof.
  revert ds. induction vs as [|u vs IH]; intros [|e ds] I; try contradiction.
  destruct I as [E|I].
  - injection E as -> ->. now exists 0.
  - destruct (IH _ I) as (i & V & D). now exists (S i).
Qed.

Theorem compose_balances w m t vs ds es fs :
  ready_views w vs -> loan_balance w m vs ds ->
  loan_balance m t (receive Caller vs ds) es ->
  compose_actions ds es = Some fs ->
  loan_balance w t vs fs.
Proof.
  intros [S [N _]] [P A F V] [Q B G H] E.
  pose proof (steps_compose _ _ _ P Q) as Run. constructor.
  - exact Run.
  - congruence.
  - intros j J. rewrite G; [exact (F _ J)|].
    rewrite receive_map. intros I. apply J. exact (receive_in _ _ _ _ I).
  - eapply compose_exact; [exact Q|exact (steps_safe _ _ S Run)|exact V|exact H| |exact E].
    intros v d I R. apply G. destruct (pair_position _ _ _ _ I) as (i & X & D).
    rewrite (receive_exact _ _ _ _ _ _ N X D), <- routed_spec. congruence.
Qed.

Definition mode_eq (m n : mode) : {m = n} + {m <> n}.
Proof. decide equality. Defined.

Definition same_modes ms ns := if list_eq_dec mode_eq ms ns then true else false.
Lemma same_modes_spec ms ns : same_modes ms ns = true <-> ms = ns.
Proof. unfold same_modes. destruct (list_eq_dec _ _ _); intuition congruence. Qed.

Definition final_effects outer ds next why :=
  match effects next why with
  | None => true
  | Some es =>
      match compose_actions ds es with
      | Some fs => permits_loans outer why fs
      | None => false
      end
  end.

Definition loan_arm outer sub (branches : exit_kind -> loan_contract) why :=
  match effects sub why with
  | None => true
  | Some ds =>
      let next := branches why in
      same_modes (receive Caller (parameters sub) ds) (parameters next) &&
        final_effects outer ds next Success && final_effects outer ds next Failure
  end.

Definition loan_linkable outer sub branches :=
  same_modes (parameters outer) (parameters sub) &&
    loan_arm outer sub branches Success && loan_arm outer sub branches Failure.

Definition call_with_loans (callee : loan_proc) (next : exit_kind -> loan_proc) : loan_proc :=
  fun w vs =>
    match callee w vs with
    | Some first =>
        match next (outcome first) (loan_world first) (receive Caller vs (actions first)) with
        | Some last =>
            option_map (LoanReport (loan_world last) (outcome last))
              (compose_actions (actions first) (actions last))
        | None => None
        end
    | None => None
    end.

Theorem loan_call_rule outer sub branches callee next :
  loan_linkable outer sub branches = true ->
  checks_loans sub callee ->
  (forall why ds, effects sub why = Some ds -> checks_loans (branches why) (next why)) ->
  checks_loans outer (call_with_loans callee next).
Proof.
  unfold loan_linkable. rewrite !andb_true_iff, same_modes_spec.
  intros [[Params L] R] Call K w vs Ready Modes. rewrite Params in Modes.
  destruct (Call _ _ Ready Modes) as (first & Run & Shape & Bill).
  assert (Arm : loan_arm outer sub branches (outcome first) = true)
    by (destruct (outcome first); assumption).
  unfold loan_arm in Arm. rewrite Shape, !andb_true_iff, same_modes_spec in Arm.
  destruct Arm as [[Bind A] B].
  pose proof (receive_ready Caller _ _ _ _ Ready Bill) as Ret.
  rewrite <- Modes, <- receive_map in Bind.
  destruct (K _ _ Shape _ _ Ret Bind) as (last & Eval & End & Paid).
  assert (X : final_effects outer (actions first) (branches (outcome first))
              (outcome last) = true) by (destruct (outcome last); assumption).
  unfold final_effects in X. rewrite End in X.
  destruct (compose_actions _ _) as [fs|] eqn:F; [|discriminate].
  apply permits_loans_spec in X.
  unfold call_with_loans. rewrite Run, Eval, F.
  eexists. split; [reflexivity|]. split; [exact X|].
  exact (compose_balances _ _ _ _ _ _ _ Ready Bill Paid F).
Qed.
