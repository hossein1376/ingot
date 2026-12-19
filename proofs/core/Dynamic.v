(* One structured loop with allocation in the entry, body and exit.
   Only the local demands and the finite header facts are loop invariants.
   Concrete allocation identities and the layout witness may change. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Machine Frames CoreValues Checker
  JoinFacts JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit Linear
  Creation Funding Regions.
Import ListNotations.
Open Scope nat_scope.


Record dynamic (B : Type) := Dynamic {
  enter : region B;
  flag : local;
  trip : region B;
  finish_loop : region B
}.
Arguments Dynamic {B}.
Arguments enter {B}.
Arguments flag {B}.
Arguments trip {B}.
Arguments finish_loop {B}.

Definition erase_dynamic (q : dynamic block) :=
  Dynamic (erase_region (enter q)) (flag q) (erase_region (trip q)) (erase_region (finish_loop q)).

Definition future (p : dynamic flow) back :=
  flag p :: needs (finish_loop p) [] ++ needs (trip p) back.
Definition live_at_test p := nodup Nat.eq_dec (future p []).

Lemma needs_through p live x :
  (In x (needs p []) -> In x (needs p live)) /\
  (In x (needs p live) -> In x (needs p []) \/ In x live).
Proof.
  induction p as [tail|e|p r IH|y l L r R|d z l L r R]; cbn [needs].
  - rewrite !before_exact. cbn [In]. tauto.
  - tauto.
  - rewrite !before_exact. tauto.
  - cbn [In]. rewrite !in_app_iff. tauto.
  - assert (K : forall ys : list local,
       In x (remove Nat.eq_dec d ys) <-> In x ys /\ x <> d).
    { intro ys. split; [apply in_remove|]. intros [I N]. apply in_in_remove; congruence. }
    rewrite !in_app_iff, !K. tauto.
Qed.

Theorem future_fixed p x : In x (live_at_test p) <-> In x (future p (live_at_test p)).
Proof.
  pose proof (needs_through (trip p) (live_at_test p) x) as H.
  unfold future at 1. cbn [In]. rewrite in_app_iff.
  assert (K : In x (live_at_test p) <-> flag p = x \/
    In x (needs (finish_loop p) []) \/ In x (needs (trip p) [])).
  { unfold live_at_test, future. rewrite nodup_In. cbn [In]. now rewrite in_app_iff. }
  tauto.
Qed.

Theorem future_least p back : incl (future p back) back -> incl (live_at_test p) back.
Proof.
  intros Sub x I. apply Sub. unfold live_at_test in I. rewrite nodup_In in I.
  unfold future in *. cbn [In] in *. rewrite in_app_iff in I |- *.
  pose proof (needs_through (trip p) back x). tauto.
Qed.

Definition required count (p : dynamic flow) :=
  match demands_of (finish_loop p) None with
  | Some head =>
      match demands_of (trip p) (Some head), demands_of (enter p) (Some head) with
      | Some back, Some start =>
          if agree head back && agree (seq 0 count) start then Some head else None
      | _, _ => None
      end
  | None => None
  end.

Lemma required_spec count p head :
  required count p = Some head ->
  demands_of (finish_loop p) None = Some head /\
  exists back start, demands_of (trip p) (Some head) = Some back /\
    demands_of (enter p) (Some head) = Some start /\
    agree head back = true /\ agree (seq 0 count) start = true.
Proof.
  unfold required. destruct (demands_of _ _) as [h|]; [|discriminate].
  destruct (demands_of (trip _) _) as [back|] eqn:B; [|discriminate].
  destruct (demands_of (enter _) _) as [start|] eqn:S; [|discriminate].
  destruct (_ && _) eqn:E; [|discriminate]. intro C. injection C as <-.
  split; [reflexivity|]. exists back,start.
  split; [exact B|]. split; [exact S|]. now apply andb_true_iff.
Qed.

Definition region_pass b p A :=
  option_map snd (analyze_region b (live_at_test p) A (trip p)).

Definition check_dynamic b count p : option (dynamic block * demands) :=
  let live := live_at_test p in
  if (count <=? width b) && (flag p <? width b) then
    match required count p, analyze_region b live (inputs count) (enter p) with
    | Some head, Some (start,G) =>
        match infer_with (region_pass b p) b G with
        | Converged h =>
            let A := header b h in
            if allowed (A (flag p)) (on_ref readable) then
              match analyze_region b live A (trip p), analyze_region b [] A (finish_loop p) with
              | Some (body,_), Some (last,_) => Some (Dynamic start (flag p) body last,head)
              | _, _ => None
              end
            else None
        | _ => None
        end
    | _, _ => None
    end
  else None.

Definition resume (result : option observation) (next : world -> registers -> option observation) :=
  match result with
  | Some (Paused t v ids) => option_map (prepend_ids ids) (next t v)
  | _ => result
  end.

Fixpoint visits offer k w r (q : dynamic block) :=
  match k with
  | O => Some (Paused w r [])
  | S n =>
      match test_word w r (flag q) with
      | Some z =>
          if Z.eqb z 0 then run_region offer w r (finish_loop q)
          else resume (run_region offer w r (trip q)) (fun t v => visits offer n t v q)
      | None => None
      end
  end.

Definition run_dynamic offer k w r q :=
  resume (run_region offer w r (enter q)) (fun t v => visits offer k t v q).

(* A continuing arm supplies the next header. Early exits bypass it. *)
Definition executes out A w xs (result : option observation) :=
  exists obs, result = Some obs /\ region_ok out A w xs obs.

Lemma resume_sound b h B w xs head result next :
  incl (collect b B) h ->
  executes (Some head) B w xs result ->
  (forall D m v, rank_models D (header b h) m v ->
     executes (Some head) (header b h) m (inventory v head) (next m v)) ->
  executes (Some head) (header b h) w xs (resume result next).
Proof.
  intros Sub ([t r ids|rep] & -> & OK) Step.
  - destruct OK as (ys & D & E & M & Paid). injection E as <-.
    destruct (Step _ _ _ (collect_header _ _ _ _ _ _ M Sub)) as (obs & Run & H).
    cbn [resume]. rewrite Run. eexists. split; [reflexivity|].
    exact (region_prepend _ _ _ _ _ _ _ _ Paid H).
  - now exists (Completed rep).
Qed.

Lemma execute_as offer b live p out xs ys A q B D w r :
  demands_of p out = Some ys -> agree xs ys = true ->
  analyze_region b live A p = Some (q,B) ->
  rank_models D A w r ->
  executes out B w (inventory r xs) (run_region offer w r q).
Proof.
  intros Req Same C M.
  destruct (region_sound offer _ _ _ _ _ _ _ _ _ _ _ Req C M) as (obs & E & OK).
  exists obs. split; [exact E|].
  eapply region_extend; [intros x f I; exact I| |exact OK]. now apply inventory_perm.
Qed.

Lemma visits_sound offer b h p head back start body last T L :
  demands_of (finish_loop p) None = Some head ->
  demands_of (trip p) (Some head) = Some back -> agree head back = true ->
  allowed (header b h (flag p)) (on_ref readable) = true ->
  analyze_region b (live_at_test p) (header b h) (trip p) = Some (body,T) ->
  incl (collect b T) h ->
  analyze_region b [] (header b h) (finish_loop p) = Some (last,L) ->
  forall k D w r, rank_models D (header b h) w r ->
    executes (Some head) (header b h) w (inventory r head)
      (visits offer k w r (Dynamic start (flag p) body last)).
Proof.
  intros Last Body Same Guard Trip Sub Exit.
  induction k as [|k IH]; intros D w r M; cbn [visits trip finish_loop flag].
  - eexists. split; [reflexivity|]. exists head,D. split; [reflexivity|].
    split; [exact M|]. apply no_creation; [reflexivity|]. apply no_release. constructor.
  - destruct (guard_sound _ _ _ _ _ M Guard) as (z & Z & _). rewrite Z.
    destruct (Z.eqb z 0).
    + destruct (region_sound offer _ _ _ _ _ _ _ _ _ _ _ Last Exit M)
        as ([t v ids|rep] & E & OK).
      * destruct OK as (ys & F & Bad & _). discriminate.
      * now exists (Completed rep).
    + eapply resume_sound; [exact Sub| |exact IH].
      exact (execute_as _ _ _ _ _ _ _ _ _ _ _ _ _ Body Same Trip M).
Qed.

Definition dynamic_observation D count head w obs :=
  match obs with
  | Paused t v ids =>
      safe t /\ funded w t ids (input_ids D count) (inventory v head) /\
      total_account D count w t (ids ++ inventory v head)
  | Completed rep =>
      safe (final_world rep) /\
      closed_report w (supplied D count w (final_world rep)) rep /\
      total_account D count w (final_world rep) (dispositions rep)
  end.

Lemma observe_funded D count head w A obs :
  inputs_ready D count w ->
  region_ok (Some head) A w (input_ids D count) obs ->
  dynamic_observation D count head w obs.
Proof.
  intros Ready. destruct obs as [t v ids|rep].
  - intros (ys & F & E & M & H). injection E as <-.
    exact (conj (rank_safe _ _ _ _ M) (conj H (funded_exact _ _ _ _ _ _ Ready H))).
  - intros [H V]. split; [exact (steps_safe _ _ (proj1 Ready) (legal _ _ _ _ _ H))|].
    exact (conj (conj H V) (funded_exact _ _ _ _ _ _ Ready H)).
Qed.

Theorem dynamic_from_registers b count p q head :
  check_dynamic b count p = Some (q,head) ->
  erase_dynamic q = p /\ required count p = Some head /\
  forall offer D w r, rank_models D (inputs count) w r -> forall k,
    exists A, executes (Some head) A w (inventory r (seq 0 count))
      (run_dynamic offer k w r q).
Proof.
  unfold check_dynamic. destruct (_ && _); [|discriminate].
  destruct (required _ _) as [xs|] eqn:Req; [|discriminate].
  destruct (analyze_region _ _ _ (enter _)) as [[start G]|] eqn:Entry; [|discriminate].
  destruct (infer_with _ _ _) as [h| | |] eqn:C; try discriminate.
  destruct (allowed _ _) eqn:Guard; [|discriminate].
  destruct (analyze_region _ _ _ (trip _)) as [[body T]|] eqn:Trip; [|discriminate].
  destruct (analyze_region _ _ _ (finish_loop _)) as [[last L]|] eqn:Exit; [|discriminate].
  intro E. injection E as <- <-. split.
  - unfold erase_dynamic. cbn [enter flag trip finish_loop].
    rewrite (region_erases _ _ _ _ _ _ Entry), (region_erases _ _ _ _ _ _ Trip),
      (region_erases _ _ _ _ _ _ Exit). now destruct p.
  - split; [reflexivity|]. intros offer D w r M k.
    destruct (required_spec _ _ _ Req) as (Last & back & pre & Body & Pre & Same & Init).
    destruct (infer_with_fixed _ _ _ _ C) as (Seed & B & Pass & Sub).
    unfold region_pass in Pass. rewrite Trip in Pass. injection Pass as <-.
    pose proof (execute_as offer _ _ _ _ _ _ _ _ _ _ _ _ Pre Init Entry M) as Begin.
    exists (header b h). exact (resume_sound _ _ _ _ _ _ _ _ Seed Begin
      (visits_sound offer b h p xs back start body last T L Last Body Same Guard Trip Sub Exit k)).
Qed.

Theorem dynamic_sound b count p q head :
  check_dynamic b count p = Some (q,head) ->
  erase_dynamic q = p /\ required count p = Some head /\
  forall offer D w, inputs_ready D count w -> forall k,
    exists obs, run_dynamic offer k w (initial_regs D count) q = Some obs /\
                dynamic_observation D count head w obs.
Proof.
  intro C. destruct (dynamic_from_registers _ _ _ _ _ C) as (Erase & Req & Run).
  split; [exact Erase|]. split; [exact Req|]. intros offer D w Ready k.
  destruct (Run offer _ _ _ (initial_rank _ _ _ Ready) k) as (A & obs & E & OK).
  rewrite initial_inventory in OK.
  exists obs. split; [exact E|exact (observe_funded _ _ _ _ _ _ Ready OK)].
Qed.

Corollary every_creation_once b count p q head offer D w k rep :
  check_dynamic b count p = Some (q,head) ->
  inputs_ready D count w ->
  run_dynamic offer k w (initial_regs D count) q = Some (Completed rep) ->
  (forall id, fresh w <= id < fresh (final_world rep) ->
     count_occ Nat.eq_dec (dispositions rep) id = 1) /\
  gone_forever (final_world rep) (consumed rep) /\
  Forall (deliverable (final_world rep)) (outgoing rep).
Proof.
  intros C Ready E.
  destruct (dynamic_sound _ _ _ _ _ C) as [_ [_ Sound]].
  destruct (Sound offer D w Ready k) as (obs & Run & H).
  rewrite E in Run. injection Run as <-.
  destruct H as (_ & [[_ Gone _] Live] & _ & Member & Count).
  split; [|exact (conj Gone Live)]. intros id I. apply Count. now apply Member; right.
Qed.

(* Closed acyclic regions also cover constructors with zero inputs. *)
Definition check_constructor b count p :=
  match demands_of p None with
  | Some xs =>
      if (count <=? width b) && agree (seq 0 count) xs then
        option_map fst (analyze_region b [] (inputs count) p)
      else None
  | None => None
  end.

Theorem constructor_from_registers b count p q :
  check_constructor b count p = Some q ->
  erase_region q = p /\
  forall offer D w r, rank_models D (inputs count) w r ->
    exists rep, run_region offer w r q = Some (Completed rep) /\
      closed_report w (inventory r (seq 0 count) ++ created w (final_world rep)) rep.
Proof.
  unfold check_constructor.
  destruct (demands_of _ _) as [xs|] eqn:Req; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [_ Init].
  destruct (analyze_region _ _ _ _) as [[code H]|] eqn:C; [|discriminate].
  intro E. injection E as <-. split; [exact (region_erases _ _ _ _ _ _ C)|].
  intros offer D w r M.
  pose proof (execute_as offer _ _ _ _ _ _ _ _ _ _ _ _ Req Init C M) as Run.
  destruct Run as ([t v ids|rep] & R & Proof).
  - destruct Proof as (ys & F & Bad & _). discriminate.
  - now exists rep.
Qed.

Theorem constructor_sound b count p q :
  check_constructor b count p = Some q ->
  erase_region q = p /\
  forall offer D w, inputs_ready D count w ->
    exists rep, run_region offer w (initial_regs D count) q = Some (Completed rep) /\
      safe (final_world rep) /\ closed_report w (supplied D count w (final_world rep)) rep /\
      total_account D count w (final_world rep) (dispositions rep).
Proof.
  intro C. destruct (constructor_from_registers _ _ _ _ C) as [Erase Run].
  split; [exact Erase|]. intros offer D w Ready.
  destruct (Run offer _ _ _ (initial_rank _ _ _ Ready)) as (rep & E & H).
  rewrite initial_inventory in H. exists rep. split; [exact E|].
  exact (observe_funded D count [] w unreachable (Completed rep) Ready H).
Qed.
