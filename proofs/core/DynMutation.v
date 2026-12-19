(* A structural transition needs an idle tree even when the operation
   fails, does nothing, or can grow the buffer in place. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph DynAccess DynInference.
Import ListNotations.
Open Scope nat_scope.

Lemma owner_permission b r st t :
  describes_views b r st -> covered_tree b r ->
  view_transfer 1 (erase_width st) (WriteOwner 0) = Some t ->
  idle_receiver b = true /\ erase_width st = t.
Proof.
  intros H C. cbn [view_transfer]. rewrite erase_empty.
  destruct (no_rows st) eqn:E; [|discriminate].
  intro T. split; [exact (empty_idle _ _ _ H C E)|now injection T].
Qed.

Lemma idle_ready {A} (l y : vector A) b r :
  ready l b r -> idle_receiver b = true -> ready y b r.
Proof.
  intros [[B _] Tr U] I. unfold idle_receiver in I. rewrite unborrowed_spec in I.
  constructor; [constructor; [assumption|]|assumption|assumption].
  intros x X N. contradiction (N (I x X)).
Qed.

Section Lengths.
Context {A} (describe : A -> aggregate bundle).
Implicit Types (l y : vector A) (xs ys : list A).

Lemma used_exact w f l xs : list_rep describe w f l xs -> used l = length xs.
Proof. intros [_ [L _ _ _ _] _]. exact L. Qed.

Theorem successor_safe w f l xs i :
  list_rep describe w f l xs -> (0 <= i < Z.of_nat (used l))%Z -> i64 (i+1).
Proof.
  intros [G [L Fits Cap _ _] _] I.
  destruct (capacity_bytes _ _ G Cap) as [_ Bound]. unfold i64,max_bytes in *. lia.
Qed.

Theorem push_length offer w f l xs x out :
  list_rep describe w f l xs -> push_post describe offer w f l xs x out ->
  used (push_list out) =
    match alloc_fail out with None => S (used l) | Some _ => used l end.
Proof.
  intros Rep P. rewrite (used_exact _ _ _ _ Rep),
    (used_exact _ _ _ _ (final_list _ _ _ _ _ _ _ _ P)).
  unfold kept_items. destruct (alloc_fail out); [reflexivity|].
  rewrite length_app. cbn. lia.
Qed.

Theorem push_evidence offer w f l xs x out bit i :
  list_rep describe w f l xs -> push_post describe offer w f l xs x out ->
  evidence bit i (used l) -> evidence bit i (used (push_list out)).
Proof.
  intros Rep P H E. specialize (H E). rewrite (push_length _ _ _ _ _ _ _ Rep P).
  destruct (alloc_fail out); lia.
Qed.

Theorem take_length w f l xs x y ys :
  list_rep describe w f l xs -> removal_post describe w f l xs x y ys ->
  used l = S (used y).
Proof.
  intros Rep [_ _ P R _]. apply Permutation_length in P. rewrite length_app in P.
  rewrite (used_exact _ _ _ _ Rep),(used_exact _ _ _ _ R). cbn in P. lia.
Qed.

(* The event exports the returned item. Keep the exact sequence effect
   as well as joint ownership of the item and the remaining vector. *)
Definition take_effect w f l xs (pos : option (removal * Z)) y ys (item : option A) :=
  match item with
  | None => pos = None /\ xs = [] /\ y = l /\ ys = []
  | Some x => removal_post describe w f l xs x y ys /\ used l = S (used y) /\
      match pos with
      | None => xs = ys ++ [x]
      | Some (how,i) => exists pre post, xs = pre ++ x::post /\
            length pre = Z.to_nat i /\ ys = pre ++ survivors how post
      end
  end.

Definition take_one b pos l :=
  match pos with
  | None => owner_pop b l
  | Some (how,i) => owner_take b how l i
  end.

Definition unpack (res : option (take_result A)) :=
  match res with
  | Some (Taken x y) => Some (y,Some x)
  | Some (EmptyPop y) => Some (y,None)
  | _ => None
  end.

Theorem take_progress b pos w f l xs :
  list_rep describe w f l xs -> idle_receiver b = true ->
  (match pos with None => True | Some (_,i) => (0 <= i < Z.of_nat (used l))%Z end) ->
  exists y item ys, unpack (take_one b pos l) = Some (y,item) /\
    list_rep describe w f y ys /\ take_effect w f l xs pos y ys item.
Proof.
  intros Rep Idle I. destruct pos as [[how i]|]; unfold take_one,owner_take,owner_pop,with_owner;
    rewrite Idle.
  - rewrite (used_exact _ _ _ _ Rep) in I.
    destruct (indexed_removal_sound _ how _ _ _ _ _ Rep I)
      as (pre & x & post & y & Seq & Idx & E & P).
    rewrite E. exists y,(Some x),(pre ++ survivors how post).
    split; [reflexivity|]. split; [exact (remaining_valid _ _ _ _ _ _ _ _ P)|].
    split; [exact P|]. split; [exact (take_length _ _ _ _ _ _ _ Rep P)|].
    exists pre,post. auto.
  - destruct xs using rev_ind.
    + rewrite (pop_empty _ _ _ _ Rep). exists l,None,[]. split; [reflexivity|]. split; [assumption|repeat split].
    + destruct (pop_sound _ _ _ _ _ _ Rep) as (y & E & P).
      rewrite E. exists y,(Some x),xs.
      split; [reflexivity|]. split; [exact (remaining_valid _ _ _ _ _ _ _ _ P)|].
      split; [exact P|]. split; [exact (take_length _ _ _ _ _ _ _ Rep P)|reflexivity].
Qed.
End Lengths.
