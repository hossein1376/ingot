From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Elision Storage Slices ExportSyntax ExportExec.
Import ListNotations.
Open Scope nat_scope.

(* Sole T01 site in this experiment. The trace also preserves its position. *)
Definition observe (r : option outcome) :=
  match r with
  | None => Stuck
  | Some (T01 j n) => Trapped (6,7) j n
  | Some out => Completed out
  end.

(* Compute all concrete slot transitions, keeping the two signed comparisons
   and byte read symbolic. No assumption on the success of any of the three. *)
Ltac replay_paths h u s i :=
  lazy -[Z.ltb Z.leb count element_load];
  rewrite (eq_refl true : (-9223372036854775808 <=? 0)%Z = true),
          (eq_refl true : (0 <? 9223372036854775808)%Z = true);
  destruct (i <? 0)%Z; [reflexivity|];
  destruct (count s <=? i)%Z; [reflexivity|];
  destruct (element_load h u s i); reflexivity.

Definition is_access e :=
  match e with Checking _ _ _ | Loading _ _ _ => true | _ => false end.

Definition expected_accesses mode s i :=
  if outside s i then [] else
  (match mode with KeepBounds => [Checking (6,7) s i] | OmitBounds => [] end)
  ++ [Loading (6,9) s i].

(* The trace lemma in each instance proves the antecedent by following the
   guards, including in OmitBounds mode. No successful probe is a premise. *)
Definition authorized h u s i e : Prop :=
  match e with
  | Checking _ view j | Loading _ view j =>
      view = s /\ j = i /\ (0 <= j < count view)%Z /\
      exists k b v, provenance (data view) = Some k /\ live h k = Some b /\
        address (element view j) = (address (data view) + 8 * j)%Z /\
        within64 b (address (element view j)) = true /\
        permits b u Shared (address (element view j)) 8 = true /\
        element_load h u view j = Some v
  | _ => True
  end.

Lemma accesses_safe mode h u s xs i trace :
  represents h u s xs ->
  filter is_access trace = expected_accesses mode s i ->
  Forall (authorized h u s i) trace.
Proof.
  intros Rep Trace. apply Forall_forall. intros e InE.
  destruct (is_access e) eqn:Access.
  2: { destruct e; try discriminate; exact I. }
  assert (In e (expected_accesses mode s i)).
  { rewrite <- Trace. apply filter_In. auto. }
  unfold expected_accesses, outside in H.
  destruct (i <? 0)%Z eqn:Lo; [contradiction|].
  destruct (count s <=? i)%Z eqn:Hi; [contradiction|].
  apply Z.ltb_ge in Lo. apply Z.leb_gt in Hi.
  assert (Range : in_range xs i).
  { unfold in_range. rewrite <- (length_ok _ _ _ _ Rep). auto. }
  destruct (element_address _ _ _ _ _ Rep Range) as [Addr _].
  destruct (checked_in_range _ _ Range) as (v & _ & Pos).
  pose proof (element_load_correct _ _ _ _ _ _ Rep Pos) as Load.
  destruct (load_needs_authority _ _ _ _ Load) as (k & b & Id & Live & Ext & Perm).
  unfold element in Id. rewrite offset_keeps_identity in Id.
  destruct mode; cbn in H; repeat destruct H as [H|H]; try contradiction;
    subst e; cbn [authorized]; repeat split; try assumption; exists k,b,v; auto 8.
Qed.

(* A total defined result together with all local memory obligations. *)
Definition implements g h u s xs i :=
  execute_graph g h u s i = Completed (run xs i read_at) /\
  contract xs i (run xs i read_at) /\
  (forall v, run xs i read_at = Returned v -> i64 v) /\
  Forall (authorized h u s i) (fst (replay g h u s i)).

Theorem from_memory g mode h u s xs i :
  represents h u s xs -> i64 i ->
  execute_graph g h u s i = observe (mem_run mode h u s i read_at) ->
  filter is_access (fst (replay g h u s i)) = expected_accesses mode s i ->
  implements g h u s xs i.
Proof.
  intros Rep Signed Match Trace.
  rewrite (execution_refines mode h u s xs i read_at Rep
    (fun _ => read_at_loads_valid xs i)) in Match.
  assert (Valid : valid xs i).
  { unfold valid. rewrite <- (length_ok _ _ _ _ Rep).
    exact (conj (values_ok _ _ _ _ Rep) (conj (count_ok _ _ _ _ Rep) Signed)). }
  destruct (read_at_i64 _ _ Valid) as [Post Fit].
  unfold implements. split.
  - rewrite Match. destruct (run xs i read_at); [reflexivity|reflexivity|contradiction].
  - split; [exact Post|]. split; [exact Fit|]. eapply accesses_safe; eassumption.
Qed.

Theorem defined_equivalence a b h u s xs i :
  implements a h u s xs i -> implements b h u s xs i ->
  exists out, execute_graph a h u s i = Completed out /\
              execute_graph b h u s i = Completed out /\ contract xs i out.
Proof.
  intros [A [Post _]] [B _]. exists (run xs i read_at). auto.
Qed.
