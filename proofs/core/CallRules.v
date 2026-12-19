(* An ordered destination list cannot say which input was returned.
   Relational postconditions can name particular IDs, bytes and effects. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Machine LinearExit CallInputs Contracts CallFrames Calls.
Import ListNotations.
Open Scope nat_scope.

Definition postcondition := world -> list packet -> report -> Prop.

Definition specifies c f (P : postcondition) :=
  implements c f /\
  forall offer k w ps rep, safe w -> owned w ps -> length ps = arity c ->
    f offer k w ps = Some (Finished rep) -> P w ps rep.

Lemma base_spec c f : implements c f -> specifies c f (fun _ _ _ => True).
Proof. intro H. split; [exact H|auto]. Qed.

Lemma weaken_post c f P (Q : postcondition) :
  specifies c f P -> (forall w ps rep, P w ps rep -> Q w ps rep) ->
  specifies c f Q.
Proof.
  intros [OK Post] Sub. split; [exact OK|].
  intros offer k w ps rep S Own Len Run. apply Sub. exact (Post _ _ _ _ _ S Own Len Run).
Qed.

(* Hide the two intermediate reports. Keep the actual outcome and the
   exact argument lists, including the caller's retained suffix. *)
Definition through_call sub (branches : exit_kind -> contract)
    (P : postcondition) (Q : exit_kind -> postcondition) : postcondition :=
  fun w ps final =>
    let args := firstn (arity sub) ps in
    let keep := skipn (arity sub) ps in
    exists first last,
      let why := reason first in
      let m := final_world first in
      let resumed := resume_args first keep in
      respects sub w args (Finished first) /\ P w args first /\
      respects (branches why) m resumed (Finished last) /\ Q why m resumed last /\
      final = join_reports first last.

Theorem call_rule outer sub branches f next P Q :
  linkable outer sub branches = true ->
  specifies sub f P ->
  (forall why ds, ports sub why = Some ds -> specifies (branches why) (next why) (Q why)) ->
  specifies outer (invoke (arity sub) f next) (through_call sub branches P Q).
Proof.
  intros Link [Callee First] Arms. split.
  - eapply invoke_sound; [exact Link|exact Callee|].
    intros why ds E. exact (proj1 (Arms _ _ E)).
  - intros offer k w ps rep S Own Len E.
    set (args := firstn (arity sub) ps). set (keep := skipn (arity sub) ps).
    assert (Argc : length args = arity sub).
    { apply firstn_length_le. rewrite Len. exact (link_arity _ _ _ Link). }
    assert (Saved : length keep = arity outer - arity sub).
    { unfold keep. now rewrite length_skipn, Len. }
    rewrite <- (firstn_skipn (arity sub) ps) in Own. fold args keep in Own.
    pose proof (proj1 (owned_split _ _ _ Own)) as A.
    destruct (Callee offer k w args S A Argc) as ([t used pending|first] & Run & Call);
      unfold invoke in E; fold args keep in E; rewrite Run in E; [discriminate|].
    destruct (results _ _ _ _ Call) as [Shape _].
    destruct (arm_checked _ _ _ _ _ Link Saved Shape) as [Count _].
    pose proof (proj1 (owned_split _ _ _ (return_ready _ _ _ _ _ S Own Call))) as Ready.
    pose proof (outcome_safe _ _ _ _ S Call) as Safe. cbn [after_call] in Safe.
    destruct (Arms _ _ Shape) as [Handler Last].
    destruct (Handler offer k _ _ Safe Ready Count) as ([t used pending|last] & K & H);
      rewrite K in E; [discriminate|].
    injection E as <-. exists first,last.
    exact (conj Call (conj (First _ _ _ _ _ S A Argc Run)
      (conj H (conj (Last _ _ _ _ _ Safe Ready Count K) eq_refl)))).
Qed.
