(* First compute future uses. Then solve the forward loop invariant
   with cleanup on both incoming edges. Only the schedule recomputed
   from the converged header is used for execution. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops Backward Endings Scheduled.
Import ListNotations.
Open Scope nat_scope.

Record plan := Plan {
  setup : block;
  condition : local;
  iteration : block;
  continuation : block
}.

Definition erase_plan q :=
  (source (setup q), While (condition q) (source (iteration q)) (source (continuation q))).

Definition scheduled_pass b p live A :=
  option_map snd (schedule (width b) (body p) live A).

Definition solve_live b p live G := infer_with (scheduled_pass b p live) b G.

Theorem solve_live_terminates b p live G : solve_live b p live G <> Exhausted.
Proof. apply infer_with_terminates. Qed.

Definition automatic b count pre p out : option (plan * certificate) :=
  let live := live_header p out in
  if (count <=? width b) && (guard p <? width b) &&
     forallb (fun x => x <? width b) out then
    match schedule (width b) pre live (inputs count) with
    | Some (start,G) =>
        match solve_live b p live G with
        | Converged h =>
            let A := header b h in
            if allowed (A (guard p)) (on_ref readable) then
              match schedule (width b) (body p) live A,
                    schedule (width b) (after p) out A with
              | Some (trip,_), Some (finish,B) =>
                  Some (Plan start (guard p) trip finish,Checked A B)
              | _, _ => None
              end
            else None
        | _ => None
        end
    | None => None
    end
  else None.

Definition run_plan k w r q :=
  match run_block w r (setup q) with
  | Some (t,v) => observe run_block (condition q) (iteration q) (continuation q) k t v
  | None => None
  end.

Lemma initial_rank D count w :
  inputs_ready D count w -> rank_models D (inputs count) w (initial_regs D count).
Proof.
  intro Ready. eapply represent; [exact (inputs_model _ _ _ Ready)|].
  intros x f I. unfold inputs in *. destruct (x <? count);
    destruct I as [<-|[]]; now left.
Qed.

Lemma live_fixed b p live G h trip T :
  solve_live b p live G = Converged h ->
  schedule (width b) (body p) live (header b h) = Some (trip,T) ->
  incl (collect b G) h /\ incl (collect b T) h.
Proof.
  intros C E. unfold solve_live in C.
  destruct (infer_with_fixed _ _ _ _ C) as [Entry (B & Pass & Sub)].
  unfold scheduled_pass in Pass. rewrite E in Pass. now injection Pass as <-.
Qed.

(* The inferred code has exactly the original commands, order, branches
   and guard. Every observed prefix executes permitted memory steps.
   There is no premise about the success of any inserted loan ending. *)
Theorem automatic_sound b count pre p out q cert :
  automatic b count pre p out = Some (q,cert) ->
  erase_plan q = (pre,p) /\
  forall D w, inputs_ready D count w -> forall k,
    exists ph t v, run_plan k w (initial_regs D count) q = Some (ph,t,v) /\
      steps w t /\ safe t /\ rank_models D (facts_at cert ph) t v.
Proof.
  unfold automatic. destruct (_ && _) eqn:Bounds; [|discriminate].
  set (live := live_header p out).
  destruct (schedule _ pre _ _) as [[start G]|] eqn:Start; [|discriminate].
  destruct (solve_live _ _ _ _) as [h| | |] eqn:C; try discriminate.
  destruct (allowed _ _) eqn:Guard; [|discriminate].
  destruct (schedule _ (body p) _ _) as [[trip T]|] eqn:Trip; [|discriminate].
  destruct (schedule _ (after p) _ _) as [[finish B]|] eqn:Exit; [|discriminate].
  intro E. injection E as <- <-. split.
  - unfold erase_plan. cbn [setup condition iteration continuation].
    rewrite (schedule_erases _ _ _ _ _ _ Start), (schedule_erases _ _ _ _ _ _ Trip),
            (schedule_erases _ _ _ _ _ _ Exit). now destruct p.
  - intros D w Ready k. destruct (live_fixed _ _ _ _ _ _ _ C Trip) as [Entry Back].
    destruct (schedule_sound D _ _ _ _ _ _ Start _ _ (initial_rank _ _ _ Ready))
      as (u & a & Run & S & M).
    pose proof (collect_header _ _ _ _ _ _ M Entry) as I.
    assert (Step : authorized_by run_block D (header b h) trip (header b h)).
    { intros m r R. destruct (schedule_sound D _ _ _ _ _ _ Trip _ _ R)
        as (v & z & L & J & V).
      exists v,z. exact (conj L (conj J (collect_header _ _ _ _ _ _ V Back))). }
    destruct (observe_sound run_block (guard p) trip finish D (Checked (header b h) B)
      Step Guard (schedule_sound D _ _ _ _ _ _ Exit) k u a I)
      as (ph & t & v & Obs & P & V).
    exists ph,t,v. split.
    + unfold run_plan. cbn [setup condition iteration continuation]. now rewrite Run.
    + exact (conj (steps_compose _ _ _ S P) V).
Qed.
