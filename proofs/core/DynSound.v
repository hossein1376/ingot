(* One-step simulation at the actual length. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph DynAccess DynInference DynMutation DynStep.
Import ListNotations.
Open Scope nat_scope.

Lemma fresh_evidence i len : evidence false i len.
Proof. discriminate. Qed.

Lemma indexed_evidence k len b r i j bit :
  evidence bit i len -> indexed_fault len b r k i j = None ->
  evidence (after_index (Indexed k) bit) i len.
Proof.
  intros H F. destruct k; try exact H; apply checked_bounds,within_spec in F;
    intros _; exact F.
Qed.

Section Preservation.
Context {A} {describe : A -> aggregate bundle} (edit : payload_update describe).

Theorem perform_sound f w l b r i n u xs st bit t :
  concrete_ok (describe:=describe) f (Running w l b r i) xs st bit ->
  covered_tree b r ->
  inputs_ok (describe:=describe) f (Running w l b r i) n u xs ->
  permitted_index n bit = true ->
  view_transfer 1 (erase_width st) (action (project_node n)) = Some t ->
  dyn_fault (used l) b r n i (supplied u) = None ->
  exists z ev ys s, perform_op edit f (Running w l b r i) n u = Some (z,ev) /\
    concrete_ok (describe:=describe) f z ys s (out_bit n bit i (used l)) /\
    erase_width s = t /\ effect (describe:=describe) f (Running w l b r i) xs n u z ys ev /\
    (forall h, stale b h -> stale (loans_of z) h).
Proof.
  intros (Rep & Word & V & H & B) C Input Permit T F.
  cbn [heap_of vector_of loans_of locals_of cursor] in *.
  destruct n as [[k| | |how| | |] qs|yes no];
    cbn [project_node action projected_op] in T; cbn [perform_op inputs_ok heap_of vector_of] in *.
  - destruct (checked_indexed edit _ _ _ _ _ k i (supplied u) _ _ _ V H C Rep T F)
      as (y & c & a & s & E & W & D & Eq & (Header & ys & R & Items) & Old).
    rewrite E. exists (Running w y c a i),Ordinary,ys,s. split; [reflexivity|].
    split.
    + split; [exact R|]. split; [exact Word|]. split; [exact W|]. split; [exact D|].
      cbn [cursor vector_of]. rewrite <- (proj1 (proj2 Header)).
      exact (indexed_evidence k _ _ _ _ _ _ B F).
    + split; [exact Eq|]. split; [cbn [effect]; auto|exact Old].
  - destruct (owner_permission _ _ _ _ H C T) as [Idle Eq].
    destruct Input as (x & Arg & Input). rewrite Arg.
    destruct (push_or_return_sound _ (offer_of u) _ _ _ _ _ Input)
      as ([v y spent failed] & E & P).
    unfold owner_push,with_owner. rewrite Idle,E.
    exists (Running v y b r i),(Pushed spent failed),
      (kept_items xs x (PushResult v y spent failed)),st.
    split; [reflexivity|]. split.
    + split; [exact (final_list _ _ _ _ _ _ _ _ P)|]. split; [exact Word|].
      split; [exact (idle_ready _ _ _ _ V Idle)|]. split; [exact H|].
      exact (push_evidence _ _ _ _ _ _ _ _ _ _ Rep P B).
    + split; [exact Eq|]. split; [|auto]. cbn [effect].
      split; [exact Idle|]. split; [reflexivity|]. exists x. split; [exact Arg|]. split; [exact P|].
      split; [reflexivity|exact (push_length _ _ _ _ _ _ _ _ Rep P)].
  - destruct (owner_permission _ _ _ _ H C T) as [Idle Eq].
    destruct (take_progress _ _ None _ _ _ _ Rep Idle I) as (y & item & ys & E & R & Eff).
    rewrite E. exists (Running w y b r i),(Extracted item),ys,st. split; [reflexivity|].
    split.
    + split; [exact R|]. split; [exact Word|]. split; [exact (idle_ready _ _ _ _ V Idle)|].
      split; [exact H|apply fresh_evidence].
    + split; [exact Eq|]. split; [cbn [effect]; auto|auto].
  - destruct (owner_permission _ _ _ _ H C T) as [Idle Eq].
    apply checked_bounds,within_spec in F.
    destruct (take_progress _ _ (Some (how,i)) _ _ _ _ Rep Idle F)
      as (y & item & ys & E & R & Eff).
    rewrite E. exists (Running w y b r i),(Extracted item),ys,st. split; [reflexivity|].
    split.
    + split; [exact R|]. split; [exact Word|]. split; [exact (idle_ready _ _ _ _ V Idle)|].
      split; [exact H|apply fresh_evidence].
    + split; [exact Eq|]. split; [cbn [effect]; auto|auto].
  - injection T as <-. eexists _,_,xs,st. split; [reflexivity|].
    split; [unfold concrete_ok; cbn; auto 6 using fresh_evidence|].
    split; [reflexivity|]. split; [repeat split|auto].
  - injection T as <-. eexists _,_,xs,st. split; [reflexivity|].
    pose proof (successor_safe _ _ _ _ _ _ Rep (B Permit)) as Safe.
    split; [unfold concrete_ok; cbn; auto 6 using fresh_evidence|].
    split; [reflexivity|]. split; [repeat split|auto].
  - injection T as <-. eexists _,_,xs,st. split; [reflexivity|].
    split; [unfold concrete_ok; cbn; auto 6|].
    split; [reflexivity|]. split; [repeat split|auto].
  - destruct (owner_permission _ _ _ _ H C T) as [Idle Eq]. rewrite Idle.
    eexists _,_,xs,st. split; [reflexivity|]. split.
    + split; [exact Rep|]. split; [exact Word|]. split; [exact V|]. split; [exact H|].
      exact (proj1 (index_inside_spec _ _)).
    + split; [exact Eq|]. split; [repeat split|auto].
Qed.
End Preservation.
