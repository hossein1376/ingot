(* A closed invocation includes an acyclic preheader, one structured
   loop and a tree of terminal continuations. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit.
Import ListNotations.
Open Scope nat_scope.

Record program := ProgramBody {
  prefix : flow;
  cycle : loop;
  terminals : exits flow
}.
Record executable := Compiled {
  main_plan : plan;
  last_blocks : exits block
}.

Definition strip code :=
  let '(pre,p) := erase_plan (main_plan code) in
  ProgramBody pre p (erase_exits (last_blocks code)).

Definition check_linear b count prog : option (executable * demands) :=
  let e := terminals prog in
  let pre := prefix prog in
  let p := cycle prog in
  match require_exits e with
  | None => None
  | Some out =>
      match require_loop count pre p out with
      | None => None
      | Some head =>
          match automatic b count pre p (exit_needs e) with
          | Some (q,cert) =>
              match check_exits (width b) (exit_facts cert) e with
              | Some final => Some (Compiled q final, head)
              | None => None
              end
          | None => None
          end
      end
  end.

Inductive observation :=
| Paused (w : world) (r : registers) (spent : list alloc_id)
| Completed (rep : report).

Definition append_releases ids rep :=
  Report (reason rep) (final_world rep) (ids ++ consumed rep) (outgoing rep).

Definition run_linear k w r code :=
  let q := main_plan code in
  let ids := plan_releases k w r q in
  match run_plan k w r q with
  | None => None
  | Some (AtHeader,t,v) => Some (Paused t v ids)
  | Some (Exited,t,v) =>
      option_map (fun rep => Completed (append_releases ids rep))
                 (run_exits t v (last_blocks code))
  end.

Definition dispositions rep := consumed rep ++ map resource (outgoing rep).

(* Multiplicity matters. One entry per actual input allocation, with
   no additional allocation, including from the surrounding heap. *)
Definition exactly_once D count rep :=
  NoDup (dispositions rep) /\
  (forall i, i < count ->
     count_occ Nat.eq_dec (dispositions rep) (slot D i) = 1) /\
  (forall k, In k (dispositions rep) -> exists i, i < count /\ slot D i = k).

Lemma inputs_unique D count : NoDup (input_ids D count).
Proof.
  apply Finite.Injective_map_NoDup; [exact (distinct D)|apply seq_NoDup].
Qed.

Theorem discharge_count D count w rep :
  closed_report w (input_ids D count) rep -> exactly_once D count rep.
Proof.
  intros [[_ _ P] _]. change (Permutation (input_ids D count) (dispositions rep)) in P.
  pose proof (Permutation_NoDup P (inputs_unique D count)) as N.
  split; [exact N|]. split.
  - intros i I. apply (proj1 (NoDup_count_occ' Nat.eq_dec _) N).
    apply (Permutation_in _ P). unfold input_ids. apply in_map. apply in_seq. lia.
  - intros k K. apply (Permutation_in _ (Permutation_sym P)) in K.
    unfold input_ids in K. apply in_map_iff in K as (i & E & I).
    apply in_seq in I. exists i. split; [lia|exact E].
Qed.

Definition linear_observation D count head w obs :=
  match obs with
  | Paused t v ids =>
      accounted w t ids (input_ids D count) (inventory v head) /\ safe t
  | Completed rep =>
      closed_report w (input_ids D count) rep /\
      safe (final_world rep) /\ exactly_once D count rep
  end.

Lemma complete_account D count w t r xs ids rep :
  safe t ->
  accounted w t ids (input_ids D count) (inventory r xs) ->
  closed_report t (inventory r xs) rep ->
  closed_report w (input_ids D count) (append_releases ids rep) /\
  safe (final_world rep) /\ exactly_once D count (append_releases ids rep).
Proof.
  intros Safe P [B H].
  assert (Full : closed_report w (input_ids D count) (append_releases ids rep)).
  { split; [exact (combine _ _ _ _ _ _ _ _ P B)|exact H]. }
  split; [exact Full|]. split.
  - exact (steps_safe _ _ Safe (legal _ _ _ _ _ B)).
  - exact (discharge_count D count w _ Full).
Qed.

Theorem linear_sound b count prog code head :
  check_linear b count prog = Some (code,head) ->
  strip code = prog /\
  forall D w, inputs_ready D count w -> forall k,
    exists obs, run_linear k w (initial_regs D count) code = Some obs /\
                linear_observation D count head w obs.
Proof.
  destruct prog as [pre p e]. unfold check_linear. cbn [prefix cycle terminals].
  destruct (require_exits e) as [out|] eqn:Req; [|discriminate].
  destruct (require_loop _ _ _ _) as [hdr|] eqn:Loop; [|discriminate].
  destruct (automatic _ _ _ _ _) as [[q cert]|] eqn:A; [|discriminate].
  destruct (check_exits _ _ _) as [final|] eqn:C; [|discriminate].
  intro E. injection E as <- <-.
  destruct (automatic_sound _ _ _ _ _ _ _ A) as [Erase Run]. split.
  - unfold strip. cbn [main_plan last_blocks]. now rewrite Erase, (exits_erase _ _ _ _ C).
  - intros D w Ready k.
    destruct (Run D w Ready k) as (ph & t & v & P & S & Safe & M).
    pose proof (account_plan _ _ _ _ _ _ _ _ _ _ _ _ Erase Loop (proj1 Ready) P) as Paid.
    unfold run_linear. cbn [main_plan last_blocks]. rewrite P. destruct ph.
    + eexists. split; [reflexivity|]. exact (conj Paid Safe).
    + destruct (exits_sound _ _ _ _ _ _ _ _ M Req C) as (rep & R & Bill).
      rewrite R. eexists. split; [reflexivity|].
      exact (complete_account _ _ _ _ _ _ _ _ Safe Paid Bill).
Qed.

Corollary every_exit_exactly_once b count prog code head D w k rep :
  check_linear b count prog = Some (code,head) ->
  inputs_ready D count w ->
  run_linear k w (initial_regs D count) code = Some (Completed rep) ->
  exactly_once D count rep /\
  (forall id, In id (consumed rep) -> slots (final_world rep) id = None) /\
  Forall (deliverable (final_world rep)) (outgoing rep).
Proof.
  intros C Ready R.
  destruct (proj2 (linear_sound _ _ _ _ _ C) D w Ready k) as (obs & Run & Proof).
  rewrite R in Run. injection Run as <-.
  destruct Proof as [[[S Gone P] Live] [_ Once]].
  exact (conj Once (conj (Gone _ (unchanged _)) Live)).
Qed.

(* Acyclic functions can use the same terminal rules directly. *)
Definition check_direct width count pre e :=
  match require_exits e with
  | Some out =>
      match require_flow pre out with
      | Some entry =>
          if (count <=? width) && agree (seq 0 count) entry then
            match schedule width pre (exit_needs e) (inputs count) with
            | Some (q,G) => option_map (pair q) (check_exits width G e)
            | None => None
            end
          else None
      | None => None
      end
  | None => None
  end.

Definition run_direct w r q final :=
  match run_block w r q with
  | Some (t,v) => option_map (append_releases (releases w r q)) (run_exits t v final)
  | None => None
  end.

Theorem direct_sound width count pre e q final :
  check_direct width count pre e = Some (q,final) ->
  source q = pre /\ erase_exits final = e /\
  forall D w, inputs_ready D count w ->
    exists rep, run_direct w (initial_regs D count) q final = Some rep /\
      closed_report w (input_ids D count) rep /\ safe (final_world rep) /\ exactly_once D count rep.
Proof.
  unfold check_direct.
  destruct (require_exits _) as [out|] eqn:Req; [|discriminate].
  destruct (require_flow _ _) as [entry|] eqn:Pre; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [_ Init].
  destruct (schedule _ _ _ _) as [[code G]|] eqn:S; [|discriminate].
  destruct (check_exits _ _ _) eqn:C; [|discriminate]. intro E. injection E as <- <-.
  pose proof (schedule_erases _ _ _ _ _ _ S) as Erase.
  split; [exact Erase|]. split; [exact (exits_erase _ _ _ _ C)|].
  intros D w Ready.
  destruct (schedule_sound D _ _ _ _ _ _ S _ _ (initial_rank _ _ _ Ready)) as (t & v & Run & T & M).
  destruct (exits_sound _ _ _ _ _ _ _ _ M Req C) as (rep & R & Bill).
  rewrite <- Erase in Pre.
  pose proof (account_reorder _ _ _ _ _ _ _ Init
    (account_block _ _ _ _ _ _ _ (proj1 Ready) Pre Run)) as P.
  rewrite initial_inventory in P. unfold run_direct. rewrite Run, R.
  eexists. split; [reflexivity|]. exact (complete_account _ _ _ _ _ _ _ _ (rank_safe _ _ _ _ M) P Bill).
Qed.
