(* Synthesize a disjunction of whole alternatives at each program
   point. The solver uses only the graph and the initial list length. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace.
Import ListNotations.
Open Scope nat_scope.

Definition row_dec (x y : view_row) : {x = y} + {x <> y}.
Proof. decide equality; try apply Nat.eq_dec. decide equality. Defined.
Definition state_dec (x y : view_state) : {x = y} + {x <> y}.
Proof. decide equality; [apply list_eq_dec, row_dec|apply Bool.bool_dec]. Defined.
Definition point_dec (x y : view_point) : {x = y} + {x <> y}.
Proof. decide equality; [apply state_dec|apply Nat.eq_dec]. Defined.

Definition successors_of len p := expand_view len p (live_views p).
Definition infer_views len p :=
  saturate point_dec (successors_of len p) first_point (view_factors p).

Theorem inference_result len p :
  match infer_views len p with
  | Searching _ _ => False
  | Finished points =>
      NoDup points /\ closed_points (successors_of len p) first_point points /\
      (forall x, In x points -> discovered_point (successors_of len p) first_point x)
  | Refused x =>
      discovered_point (successors_of len p) first_point x /\ successors_of len p x = None
  end.
Proof.
  exact (saturate_ok point_dec _ first_point _ (view_universe len p)
    (covers_point len p (live_views p)) (room_for_closure len p)).
Qed.

Theorem inference_terminates len p seen todo :
  infer_views len p <> Searching seen todo.
Proof. intro E. pose proof (inference_result len p) as R. now rewrite E in R. Qed.

Theorem inferred_least len p points :
  infer_views len p = Finished points ->
  closed_points (successors_of len p) first_point points /\
  forall other, closed_points (successors_of len p) first_point other -> incl points other.
Proof.
  intro E. pose proof (inference_result len p) as R. rewrite E in R.
  destruct R as (_ & C & Reach). split; [exact C|].
  intros other H x I. exact (least_points _ _ _ H _ (Reach _ I)).
Qed.

(* No predecessor can be hidden by a successful one. A failed reachable
   check rules out every closed table for these transfer rules. *)
Theorem refusal_no_closure len p point :
  infer_views len p = Refused point ->
  forall points, ~ closed_points (successors_of len p) first_point points.
Proof.
  intro E. pose proof (inference_result len p) as R. rewrite E in R.
  intros points C. destruct R as [Reach Invalid].
  destruct (proj2 C point (least_points _ _ _ C _ Reach)) as (ys & Step & _). congruence.
Qed.

Definition invariant_at {A} (l : vector A) (points : list view_point) : view_invariant :=
  fun pc b r => ready l b r /\ exists st, In (pc,st) points /\ describes_views b r st.

Theorem closed_inductive {A} (l : vector A) p points :
  closed_points (successors_of (used l) p) first_point points ->
  inductive_views l p (invariant_at l points).
Proof.
  intros [_ Closed] pc b r (V & st & I & M).
  destruct (Closed _ I) as (ys & Step & Sub).
  unfold successors_of,expand_view in Step.
  destruct (nth_error p pc) as [n|] eqn:N; [|discriminate].
  destruct (forward_node _ _ _ _) as [t|] eqn:F; [|discriminate]. injection Step as <-.
  destruct (node_simulates _ _ _ _ _ _ _ _ V M F) as (c & s & Run & W & T).
  exists n,c,s. split; [reflexivity|]. split; [exact Run|]. split.
  - intros q Q. split; [exact W|]. exists t. split; [|exact T].
    apply Sub. apply in_map_iff. exists q. auto.
  - intros _. destruct (return_restores _ _ _ W) as (d & v & Exit & _). eauto.
Qed.

Theorem inferred_invariant {A} (l : vector A) p points :
  infer_views (used l) p = Finished points ->
  (forall id, invariant_at l points 0 (new_receiver id) no_views) /\
  inductive_views l p (invariant_at l points).
Proof.
  intro E. pose proof (proj1 (inferred_least _ _ _ E)) as C.
  split; [|now apply closed_inductive]. intro id. split; [apply empty_ready|].
  exists blank_views. split; [exact (proj1 C)|apply describe_empty].
Qed.

(* Every transition to a successor preserves the inferred invariant,
   including back edges whose concrete counters have grown. *)
Theorem inferred_edge {A} (l : vector A) p points pc b r n c s q :
  infer_views (used l) p = Finished points -> invariant_at l points pc b r ->
  nth_error p pc = Some n -> In q (edges n) ->
  permissions l b r (node_plan (live_views p) pc n) = Some (c,s) ->
  invariant_at l points q c s.
Proof.
  intros E H N Q Run.
  destruct (proj2 (inferred_invariant l _ _ E) pc b r H) as (m & d & v & M & F & Next & _).
  rewrite N in M. injection M as <-. rewrite Run in F. injection F as <- <-. auto.
Qed.

Theorem automatic_collection_paths {A} {describe : A -> aggregate bundle}
    (edit : payload_update describe) l p points id w f xs :
  infer_views (used l) p = Finished points -> list_rep describe w f l xs ->
  forall pcs plan, schedule p (0::pcs) = Some plan ->
  exists y c s, execute_views edit l (new_receiver id) no_views plan = Some (y,c,s) /\
    ready y c s /\ preserves_slots (describe:=describe) w f l xs y /\
    (forall h, stale (new_receiver id) h -> stale c h).
Proof.
  intros E Rep. destruct (inferred_invariant l _ _ E) as [Start Closed].
  exact (collection_paths edit l _ _ 0 _ _ _ _ _ (empty_ready l id) Rep Closed (Start id)).
Qed.
