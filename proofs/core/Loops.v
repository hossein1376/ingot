(* A structured loop tests a word through a handle on each visit.
   A zero word selects the exit continuation. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver.
Import ListNotations.
Open Scope nat_scope.

Record loop := While { guard : local; body : flow; after : flow }.
Record certificate := Checked { invariant : summary; exit_facts : summary }.

Definition check_loop b G p :=
  match infer b G (body p) with
  | Converged h =>
      let A := header b h in
      if allowed (A (guard p)) (on_ref readable)
      then option_map (Checked A) (rank_flow A (after p))
      else None
  | _ => None
  end.

Definition test_word w (r : registers) x :=
  match r x with
  | Some (Handle k a u) => read_word w k u a
  | _ => None
  end.

Inductive phase := AtHeader | Exited.

Lemma guard_sound D A w r x :
  rank_models D A w r -> allowed (A x) (on_ref readable) = true ->
  exists z, test_word w r x = Some z /\ i64 z.
Proof.
  intros (G & M & T) C.
  pose proof (back_allowed _ _ _ _ _ _ (on_ref readable) M T
    ltac:(prove_invariant_test) C) as B.
  destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & _ & V & Tail & F & R).
  pose proof (readable_tail _ _ Tail R) as U.
  unfold test_word. rewrite V. exact (frame_read _ _ _ _ _ _ F U).
Qed.

Definition facts_at cert where_ :=
  match where_ with AtHeader => invariant cert | Exited => exit_facts cert end.

(* Explicit and synthesized loan endings share the same observer.
   Neither evaluator reads a certificate or a liveness set. *)
Section Runner.
Context {Block : Type}.
Variable exec : world -> registers -> Block -> option (world * registers).
Variable test : local.
Variables trip finish : Block.

(* Observe at most k tests. Pausing is a successful finite observation.
   None means an illegal operation, including a denied guard read. *)
Fixpoint observe k w r : option (phase * world * registers) :=
  match k with
  | 0 => Some (AtHeader,w,r)
  | S n =>
      match test_word w r test with
      | Some z =>
          if Z.eqb z 0 then
            option_map (fun '(t,v) => (Exited,t,v)) (exec w r finish)
          else
            match exec w r trip with
            | Some (t,v) => observe n t v
            | None => None
            end
      | None => None
      end
  end.

Definition authorized_by D A q B :=
  forall w r, rank_models D A w r ->
    exists t v, exec w r q = Some (t,v) /\ steps w t /\ rank_models D B t v.

Definition observed D cert k w r :=
  exists phase' t v,
    observe k w r = Some (phase',t,v) /\ steps w t /\ safe t /\
    rank_models D (facts_at cert phase') t v.

Lemma rank_safe D A w r : rank_models D A w r -> safe w.
Proof. intros (G & [S _] & _). exact S. Qed.

Theorem observe_sound D cert :
  authorized_by D (invariant cert) trip (invariant cert) ->
  allowed (invariant cert test) (on_ref readable) = true ->
  authorized_by D (invariant cert) finish (exit_facts cert) ->
  forall k w r, rank_models D (invariant cert) w r -> observed D cert k w r.
Proof.
  intros Step Test Exit.
  induction k as [|k IH]; intros w r A; unfold observed; cbn [observe].
  - exists AtHeader,w,r. split; [reflexivity|]. split; [constructor|].
    exact (conj (rank_safe _ _ _ _ A) A).
  - destruct (guard_sound _ _ _ _ _ A Test) as (z & Z & _). rewrite Z.
    destruct (Z.eqb z 0).
    + destruct (Exit _ _ A) as (t & v & R & S & V). rewrite R.
      exists Exited,t,v. exact (conj eq_refl (conj S (conj (rank_safe _ _ _ _ V) V))).
    + destruct (Step _ _ A) as (t & v & R & S & V). rewrite R.
      destruct (IH _ _ V) as (ph & u & a & Run & T & Safe).
      exists ph,u,a. exact (conj Run (conj (steps_compose _ _ _ S T) Safe)).
Qed.

End Runner.

Definition run_loop k w r p := observe run_flow (guard p) (body p) (after p) k w r.
Definition authorized := authorized_by run_flow.
Definition safe_observation D cert k w r p :=
  observed run_flow (guard p) (body p) (after p) D cert k w r.

(* Entry, preservation, safe test, and exit from the very same invariant.
   The body proof is independent of the test value. *)
Theorem loop_invariant D b G p cert :
  check_loop b G p = Some cert ->
  let A := invariant cert in
  (forall w r, rank_models D G w r -> rank_models D A w r) /\
  authorized D A (body p) A /\
  allowed (A (guard p)) (on_ref readable) = true /\
  authorized D A (after p) (exit_facts cert).
Proof.
  unfold check_loop. destruct (infer _ _ _) as [h| | |] eqn:I; try discriminate.
  destruct (allowed _ _) eqn:C; [|discriminate].
  destruct (rank_flow _ _) as [B|] eqn:E; [|discriminate].
  intro X. injection X as <-. cbn [invariant exit_facts].
  destruct (infer_fixed _ _ _ _ I) as [Seed (T & Pass & Sub)].
  split.
  - intros w r M. exact (collect_header _ _ _ _ _ _ M Seed).
  - split.
    + intros w r M.
      destruct (rank_flow_sound _ _ _ _ _ _ M Pass) as (t & v & R & S & V).
      exists t,v. exact (conj R (conj S (collect_header _ _ _ _ _ _ V Sub))).
    + split; [exact C|]. intros w r M. exact (rank_flow_sound _ _ _ _ _ _ M E).
Qed.

Theorem loop_sound D b G p cert :
  check_loop b G p = Some cert ->
  forall k w r, rank_models D G w r -> safe_observation D cert k w r p.
Proof.
  intro E. destruct (loop_invariant D _ _ _ _ E) as (Enter & Step & Test & Exit).
  intros k w r M. exact (observe_sound _ _ _ _ _ _ Step Test Exit k w r (Enter w r M)).
Qed.

(* Start from ordinary owner inputs and an exact acyclic preheader.
   No loop invariant, concrete loan number or execution bound is supplied
   to the checker. *)
Corollary multi_loop_sound count pre G b p cert :
  analyze (inputs count) pre = Some G ->
  check_loop b (compress G) p = Some cert ->
  forall D w, inputs_ready D count w ->
  exists t v, run_flow w (initial_regs D count) pre = Some (t,v) /\
    steps w t /\ forall k, safe_observation D cert k t v p.
Proof.
  intros P C D w Ready.
  destruct (multi_sound _ _ _ P D w Ready) as (t & v & R & S & _ & M).
  exists t,v. split; [exact R|]. split; [exact S|].
  intro k. exact (loop_sound D _ _ _ _ C k _ _ (represent_compress _ _ _ _ M)).
Qed.

(* Reusing a rank cannot revive an already revoked concrete handle,
   even if intervening code or the loop issues new loans. *)
Corollary revoked_across_loop D b G p cert w0 i u m w r :
  safe w0 -> perform w0 i u EndLoan = Some m -> steps m w ->
  check_loop b G p = Some cert -> rank_models D G w r ->
  forall k, exists ph t v,
    run_loop k w r p = Some (ph,t,v) /\
    (forall a, read_word t i u a = None) /\
    (forall op, perform t i u op = None).
Proof.
  intros S End Before C M k.
  destruct (loop_sound _ _ _ _ _ C k _ _ M) as (ph & t & v & R & Steps & Safe & _).
  pose proof (revoked_forever _ _ _ _ _ S End (steps_compose _ _ _ Before Steps)) as Dead.
  exists ph,t,v. split; [exact R|]. split.
  - intro a. now apply invalid_no_read.
  - intro op. now apply invalid_no_operation.
Qed.
