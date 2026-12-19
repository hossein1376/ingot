(* Progress and preservation for any finite prefix, including visits
   to the same PC with different lists, cursors, allocations and tags. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph DynAccess DynInference DynMutation DynStep DynSound.
Import ListNotations.
Open Scope nat_scope.

Definition structural n :=
  match n with DoList (AppendOne | PopLast | RemoveAt _) _ => true | _ => false end.

Lemma structural_expires {A} {describe : A -> aggregate bundle}
    f w l b r i xs live c n u z ys ev :
  ready l b r -> trimmed b r live c -> structural n = true ->
  effect (describe:=describe) f (Running w l c (forget_dead r live) i) xs n u z ys ev ->
  forall h x, held b h x -> stale (loans_of z) h.
Proof.
  intros V T S Eff h x X. destruct z as [v y d a j].
  assert (Idle : idle_receiver c = true /\ d = c).
  { destruct n as [[| | | | | |]|]; try discriminate; destruct ev;
      cbn [effect] in Eff; tauto. }
  destruct Idle as [I ->]. unfold idle_receiver in I. rewrite unborrowed_spec in I.
  apply (trim_expires T h x (book_ok _ _ (valid_tree _ _ _ V)) X).
  destruct X as (_ & N & Y & E).
  destruct (mark _ _ _) eqn:M; [|reflexivity].
  specialize (I x (proj2 (remaining_tags _ _ _ _ T x) (conj Y M))). congruence.
Qed.

Inductive dyn_outcome (A : Type) :=
| BoundsTrap (fault : bounds_request)
| Advanced (z : running A) (ev : event A).
Arguments BoundsTrap {A}.
Arguments Advanced {A}.

Section Paths.
Context {A} {describe : A -> aggregate bundle} (edit : payload_update describe)
    (f : element_layout) (p : dyn_graph) (points : list dynamic_point).
Implicit Types (a z : running A).

Definition list_size a := used (vector_of a).
Definition destinations a n := taken_edges n (cursor a) (list_size a).

Definition advance_node pc a n u :=
  match prepare_views (loans_of a) (locals_of a) (demand_at p pc) with
  | None => None
  | Some (b,r) =>
      match fast_fault (proven_at points pc) (list_size a) b r n (cursor a) (supplied u) with
      | Some fault => Some (BoundsTrap fault)
      | None => option_map (fun result => Advanced (fst result) (snd result))
                  (perform_op edit f (Running (heap_of a) (vector_of a) b r (cursor a)) n u)
      end
  end.

Definition dyn_invariant pc a :=
  exists xs st bit, concrete_ok (describe:=describe) f a xs st bit /\
                    In ((pc,erase_width st),bit) points.

Definition admissible_input a n u :=
  forall xs, list_rep describe (heap_of a) f (vector_of a) xs ->
    inputs_ok (describe:=describe) f a n u xs.

Definition finishable a :=
  exists c s, permissions (vector_of a) (loans_of a) (locals_of a) [Cleanup []] = Some (c,s) /\
    idle_receiver c = true /\ (forall d, s d = None) /\
    (forall h x, held (loans_of a) h x -> stale c h).

Definition step_spec pc a n u result :=
  exists b r,
    prepare_views (loans_of a) (locals_of a) (demand_at p pc) = Some (b,r) /\
    ready (vector_of a) b r /\
    match result with
    | BoundsTrap fault => fault_spec (list_size a) b r n (cursor a) (supplied u) fault
    | Advanced z ev =>
        dyn_fault (list_size a) b r n (cursor a) (supplied u) = None /\
        (exists xs ys, list_rep describe (heap_of a) f (vector_of a) xs /\
          effect (describe:=describe) f (Running (heap_of a) (vector_of a) b r (cursor a))
            xs n u z ys ev /\ list_rep describe (heap_of z) f (vector_of z) ys) /\
        i64 (cursor z) /\ ready (vector_of z) (loans_of z) (locals_of z) /\
        (forall h, stale (loans_of a) h -> stale (loans_of z) h) /\
        (structural n = true -> forall h x, held (loans_of a) h x -> stale (loans_of z) h) /\
        (forall q, In q (destinations a n) -> dyn_invariant q z) /\
        finishable z
    end.

Hypothesis Inferred : infer_dynamic p = Finished points.

Theorem dynamic_entry w l xs id i :
  list_rep describe w f l xs -> i64 i ->
  dyn_invariant 0 (Running w l (new_receiver id) no_views i).
Proof.
  intros Rep Word. exists xs,blank_views,false. split.
  - split; [exact Rep|]. split; [exact Word|]. split; [apply empty_ready|].
    split; [apply describe_empty|apply fresh_evidence].
  - exact (proj1 (proj1 (dynamic_least _ _ Inferred))).
Qed.

Theorem dynamic_progress pc a :
  dyn_invariant pc a ->
  exists n, nth_error p pc = Some n /\
    forall u, admissible_input a n u ->
      exists result, advance_node pc a n u = Some result /\ step_spec pc a n u result.
Proof.
  destruct a as [w l b r i]. intros (xs & st & bit & OK & Member).
  destruct OK as (Rep & Word & V & D & B).
  cbn [heap_of vector_of loans_of locals_of cursor] in *.
  destruct (proj2 (proj1 (dynamic_least _ _ Inferred)) _ Member) as (out & E & Sub).
  unfold dyn_next,dyn_expand in E.
  destruct (nth_error p pc) as [n|] eqn:N; [|discriminate].
  destruct (permitted_index n bit) eqn:P; [|discriminate].
  destruct (forward_node _ _ _ _) as [t|] eqn:F; [|discriminate]. injection E as <-.
  unfold forward_node in F. rewrite erase_restrict in F. fold (demand_at p pc) in F.
  exists n. split; [reflexivity|]. intros u U.
  destruct (trim_total b r (demand_at p pc) (book_ok _ _ (valid_tree _ _ _ V)))
    as (c & Trim & T).
  set (s := forget_dead r (demand_at p pc)).
  assert (Clean : prepare_views b r (demand_at p pc) = Some (c,s)).
  { unfold prepare_views. now rewrite Trim. }
  destruct (prepare_sound _ _ _ _ _ _ V Clean) as (_ & _ & W & Old).
  pose proof (restrict_sound _ _ _ _ _ _ (valid_tree _ _ _ W) D T) as H.
  pose proof (cleanup_covers _ _ _ _ _ V T) as C.
  unfold advance_node. cbn [list_size heap_of vector_of loans_of locals_of cursor].
  rewrite Clean,(guard_refines _ _ _ _ _ _ _ _ _ _ Member B).
  destruct (dyn_fault _ _ _ _ _ _) as [fault|] eqn:G.
  - exists (BoundsTrap fault). split; [reflexivity|]. exists c,s.
    split; [exact Clean|]. split; [exact W|].
    exact (fault_sound _ _ _ _ _ _ _ _ _ W H C F G).
  - assert (Ok : concrete_ok (describe:=describe) f (Running w l c s i) xs
                     (restrict_views (demand_at p pc) st) bit).
    { split; [exact Rep|]. split; [exact Word|]. split; [exact W|]. now split. }
    assert (Input : inputs_ok (describe:=describe) f (Running w l c s i) n u xs).
    { specialize (U xs Rep). destruct n as [[| | | | | |]|]; exact U. }
    destruct (perform_sound edit _ _ _ _ _ _ _ _ _ _ _ _ Ok C Input P F G)
      as (z & ev & ys & state & Run & Zok & Eq & Eff & Keep).
    rewrite Run. exists (Advanced z ev). split; [reflexivity|].
    exists c,s. split; [exact Clean|]. split; [exact W|].
    split; [exact G|]. destruct Zok as (R & J & Ready & Desc & Evidence).
    split; [exists xs,ys; auto|]. split; [exact J|]. split; [exact Ready|].
    split; [intros h X; exact (Keep h (Old h X))|].
    split.
    + intro Struct. exact (structural_expires _ w _ _ _ i xs _ _ _ u _ ys _ V T Struct Eff).
    + split; [|exact (return_restores _ _ _ Ready)].
      intros q Q. exists ys,state,(out_bit n bit i (used l)). split.
      * unfold concrete_ok. auto 6.
      * rewrite Eq. apply Sub. apply in_map_iff.
        exists (q,out_bit n bit i (used l)). split; [reflexivity|now apply edge_sound].
Qed.

(* No invariant annotations or static length assumptions occur in the
   path relation. Each visit takes its own operands and allocator offer. *)
Inductive dyn_prefix : nat -> running A -> nat -> running A -> Prop :=
| stop_here pc a : dyn_prefix pc a pc a
| follow_edge pc a n u z ev q target final :
    nth_error p pc = Some n -> admissible_input a n u ->
    advance_node pc a n u = Some (Advanced z ev) -> In q (destinations a n) ->
    dyn_prefix q z target final -> dyn_prefix pc a target final.

Theorem prefix_sound pc a q z :
  dyn_prefix pc a q z -> dyn_invariant pc a ->
  dyn_invariant q z /\ (forall h, stale (loans_of a) h -> stale (loans_of z) h).
Proof.
  intros Run. induction Run as [|pc a n u y ev q target final N U E Edge Rest IH];
    intro H; [auto|].
  destruct (dynamic_progress _ _ H) as (m & M & Total). rewrite N in M. injection M as <-.
  destruct (Total _ U) as (result & R & Spec). rewrite E in R. injection R as <-.
  destruct Spec as (b & r & _ & _ & _ & _ & _ & _ & Old & _ & Step & _).
  destruct (IH (Step _ Edge)) as [Inv Later]. split; [exact Inv|auto].
Qed.

Theorem dynamic_paths w l xs id i pc a :
  list_rep describe w f l xs -> i64 i ->
  dyn_prefix 0 (Running w l (new_receiver id) no_views i) pc a ->
  dyn_invariant pc a /\
  exists n, nth_error p pc = Some n /\
    forall u, admissible_input a n u ->
      exists result, advance_node pc a n u = Some result /\ step_spec pc a n u result.
Proof.
  intros Rep Word Run.
  pose proof (proj1 (prefix_sound _ _ _ _ Run (dynamic_entry _ _ _ _ _ Rep Word))) as Inv.
  split; [exact Inv|now apply dynamic_progress].
Qed.

Theorem no_revival pc a n u z ev q target final h x :
  dyn_invariant pc a -> nth_error p pc = Some n -> structural n = true ->
  admissible_input a n u -> advance_node pc a n u = Some (Advanced z ev) ->
  In q (destinations a n) -> dyn_prefix q z target final -> held (loans_of a) h x ->
  resolve (loans_of final) h = None /\ end_ref (loans_of final) h = None.
Proof.
  intros Inv N S U E Edge Run X.
  destruct (dynamic_progress _ _ Inv) as (m & M & Total). rewrite N in M. injection M as <-.
  destruct (Total _ U) as (result & R & Spec). rewrite E in R. injection R as <-.
  destruct Spec as (b & r & _ & _ & _ & _ & _ & _ & _ & Dead & Step & _).
  apply stale_denied. exact (proj2 (prefix_sound _ _ _ _ Run (Step _ Edge)) h (Dead S h x X)).
Qed.
End Paths.
