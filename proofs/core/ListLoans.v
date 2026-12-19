(* Index-sensitive postconditions. Earlier entries retain their views
   on either outcome, including when the incoming item is returned. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames
  LoanContracts LoanBodies LoanParents AggregatePlaces AggregateMemory AggregateExit
  ListSlots ListLayout ListBuffer ListGrowth ListPush ListOwnership.
Import ListNotations.
Open Scope nat_scope.

Section Retention.
Context {A : Type} (describe : A -> aggregate bundle).
Implicit Types (l : vector A) (xs : list A) (x y : A) (r : push_result A).

Lemma live_entry w f l xs i y :
  represents w f l xs -> nth_error xs i = Some y ->
  nth_error (entries l) i = Some (Some y).
Proof.
  intros [_ N _ E _] I. rewrite E, (slot_at_index _ _ _ N).
  assert (B : i < length xs) by (apply nth_error_Some; congruence).
  now rewrite (proj2 (Nat.ltb_lt _ _) B), I.
Qed.

Theorem push_at_index offer w f l xs x r :
  push_post describe offer w f l xs x r ->
  (forall i y, nth_error xs i = Some y -> nth_error (entries (push_list r)) i = Some (Some y)) /\
  match alloc_fail r with
  | None => nth_error (entries (push_list r)) (length xs) = Some (Some x)
  | Some (_,y) => y = x /\ push_list r = l /\ push_world r = w
  end.
Proof.
  intros [O [_ V _] _ _ _ _]. unfold kept_items in V. unfold outcome_spec in O.
  split.
  - intros i y I. eapply live_entry; [exact V|].
    destruct (alloc_fail r); [exact I|].
    rewrite nth_error_app1; [exact I|apply nth_error_Some; congruence].
  - destruct (alloc_fail r) as [[e y]|]; [tauto|].
    eapply live_entry; [exact V|]. rewrite nth_error_app2 by lia.
    now rewrite Nat.sub_diag.
Qed.

(* The list is the named holder. Only the last argument may go back
   to the caller, and only when allocation fails. *)
Definition push_fate holder xs r i :=
  match alloc_fail r with
  | Some _ => if i =? length xs then ReturnLoan else Retain holder
  | None => Retain holder
  end.

Definition attached r i y d :=
  match d with
  | Retain _ => nth_error (entries (push_list r)) i = Some (Some y)
  | ReturnLoan => exists e, alloc_fail r = Some (e,y)
  | Release => False
  end.

Lemma push_route offer w f l xs x r holder i y :
  push_post describe offer w f l xs x r -> nth_error (xs ++ [x]) i = Some y ->
  attached r i y (push_fate holder xs r i).
Proof.
  intros P I. destruct (push_at_index _ _ _ _ _ _ _ P) as [Old Last].
  unfold push_fate. destruct (i <? length xs) eqn:B.
  - apply Nat.ltb_lt in B. rewrite nth_error_app1 in I by lia.
    destruct (alloc_fail r); [rewrite (proj2 (Nat.eqb_neq i (length xs)) ltac:(lia))|]; now apply Old.
  - apply Nat.ltb_ge in B. assert (i = length xs).
    { assert (i < length (xs ++ [x])) by (apply nth_error_Some; congruence).
      rewrite length_app in H. cbn in H. lia. }
    subst i. rewrite nth_error_app2, Nat.sub_diag in I by lia. injection I as <-.
    destruct (alloc_fail r) as [[e z]|] eqn:E; [|exact Last].
    rewrite Nat.eqb_refl. destruct Last as [-> _]. exists e. exact E.
Qed.

Theorem push_retained offer w f l xs x r holder i y path b v :
  push_post describe offer w f l xs x r ->
  nth_error (xs ++ [x]) i = Some y -> project path (describe y) = Some (Field b) ->
  In v (retained_views b) ->
  let d := push_fate holder xs r i in
  attached r i y d /\ fulfills w (push_world r) v d /\ current_view (push_world r) v /\
  (exists z, read_view (push_world r) v = Some z /\ i64 z) /\
  forall u a, perform (push_world r) (source_id v) u (Free a) = None.
Proof.
  intros P I Path View d. split; [exact (push_route _ _ _ _ _ _ _ holder _ _ P I)|].
  destruct P as [_ _ Order Ready _ Same].
  assert (M : In (HoldView v) (item_claims describe (xs ++ [x]))).
  { apply in_flat_map. exists y. split; [now apply nth_error_In in I|].
    exact (field_holds _ _ _ (projected_field_in _ _ _ Path) View). }
  rewrite Order in Ready. destruct Ready as [_ [S [_ L]] _]. rewrite Forall_forall in L.
  assert (Survives : escapes d = true).
  { unfold d, push_fate. destruct (alloc_fail r); [destruct (i =? length xs)|]; reflexivity. }
  split; [exact (fulfill_same _ _ v _ S (Same _ M) Survives)|].
  split; [exact (L _ M)|]. exact (escape_access _ _ v ReturnLoan (L _ M)
    (fulfill_same _ _ _ ReturnLoan S eq_refl eq_refl) eq_refl).
Qed.
End Retention.
