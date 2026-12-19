(* Strong updates replace the destination, also clearing a move
   source. The new front binding must resolve in the resulting book. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts.
Import ListNotations.
Open Scope nat_scope.

Definition other_name d (src : option local) a :=
  negb (a =? d) && match src with Some i => negb (a =? i) | None => true end.
Definition replace_view (r : bindings) d src h :=
  match src with
  | Some i => move_binding r i d h
  | None => set_local r d (Some h)
  end.
Definition install st share d src m count :=
  Views share (Row d m count :: prune (other_name d src) (rows st)).

Lemma replace_at r d src h : replace_view r d src h d = Some h.
Proof.
  destruct src; unfold replace_view,move_binding,set_local; destruct (Nat.eq_dec d d); congruence.
Qed.

Lemma replace_away r d src h a : d <> a ->
  replace_view r d src h a = if other_name d src a then r a else None.
Proof.
  intro N. unfold other_name. rewrite (proj2 (Nat.eqb_neq a d) ltac:(congruence)).
  destruct src as [i|]; unfold replace_view,move_binding,set_local;
    destruct (Nat.eq_dec a d); try congruence; cbn; try reflexivity.
  destruct (Nat.eq_dec a i) as [->|K]; [now rewrite Nat.eqb_refl|].
  now rewrite (proj2 (Nat.eqb_neq _ _) K).
Qed.

Definition preserves_names b c :=
  forall h x, held b h x -> held c h x /\ projection_at c (tag x) = projection_at b (tag x).

Theorem install_sound {A} (l : vector A) b r st c h q d src m count share :
  describes_views b r st -> tree_ok l c -> preserves_names b c ->
  resolve c h = Some (m,q) -> slot_count q = count -> (share = true -> shared_book c) ->
  describes_views c (replace_view r d src h) (install st share d src m count).
Proof.
  intros [O Cover _] V Frame R L Share. pose proof (book_ok _ _ V) as B.
  destruct (resolve_held _ _ _ _ B R) as (x & X & M & W & Eff).
  constructor; cbn [rows install].
  - apply (rows_cons _ _ _ _ x).
    + unfold denotes_row. cbn [name permission span]. rewrite W.
      split; [exists h; now rewrite replace_at|auto].
    + apply (prune_order l b r); [exact V|exact O|].
      intros a y K (k & E & Y). destruct (Frame _ _ Y) as [F G].
      assert (N : d <> a).
      { intros ->. unfold other_name in K. rewrite Nat.eqb_refl in K. discriminate. }
      split; [exists k; now rewrite replace_away,K by exact N|exact G].
    + intros H f y _ (k & E & _ & _ & Y & _).
      apply (effective_spec _ _ _ _ _ B) in Eff as (z & Z & T & G & I).
      exact (proj1 (idle_spec _ _) (I (eq_trans M H)) y Y).
  - intros a k E. cbn [map In]. destruct (Nat.eq_dec d a) as [J|J]; [now left|].
    right. rewrite replace_away in E by exact J. rewrite prune_member.
    destruct (other_name _ _ _) eqn:F; [eauto|discriminate].
  - exact Share.
Qed.

Lemma shared_descend b u m q c :
  descend b u m q = Some c -> shared_book b -> sharedb m = true -> shared_book c.
Proof.
  unfold descend. destruct (delegate _ _ _) eqn:D; [|discriminate].
  intro E. injection E as <-. destruct (delegate_inv _ _ _ _ D) as (p & _ & _ & _ & _ & ->).
  intros H K x [<-|I] N; [now destruct m|exact (H _ I N)].
Qed.

Definition share_allowed st m :=
  no_rows st || (shared_tree st && sharedb m).

(* The shared flag describes the entire non-owner book. A shared slice
   of an exclusive root alone does not permit a new shared root. *)
Lemma open_allowed {A} (l : vector A) b r st m :
  tree_ok l b -> describes_views b r st -> covered_tree b r -> share_allowed st m = true ->
  (exists C, delegate (self_book b) 0 (self_grant m) = Some C) /\ shared_book b.
Proof.
  intros [B _] H T K.
  assert (P : forall x, In x (loans (self_book b)) -> tag x <> 0 ->
               access (region x) = Shared /\ m = Shared).
  { intros x X N. unfold share_allowed in K. rewrite orb_true_iff,andb_true_iff in K.
    destruct K as [K|[F J]].
    - pose proof (empty_idle _ _ _ H T K) as I. unfold idle_receiver in I.
      rewrite unborrowed_spec in I. contradiction (N (I _ X)).
    - split; [exact (sharing _ _ _ H F _ X N)|now destruct m]. }
  split; [|intros x X N; exact (proj1 (P x X N))].
  assert (Fit : fits (self_book b) (owner 0 1) (self_grant m) = true).
  { unfold fits. rewrite andb_true_iff,subsetb_spec,forallb_forall.
    split; [unfold subset,owner,self_grant; cbn; intuition lia|].
    intros x X. rewrite orb_true_iff,below_spec,compatibleb_spec.
    destruct (Nat.eq_dec (tag x) 0) as [Z|N].
    - left. now left.
    - right. right. right. exact (P _ X N). }
  unfold delegate. pose proof (get_exact _ _ _ _ B (has_owner _ _ _ B)) as G.
  change (get (self_book b) 0 = Some (owner 0 1)) in G.
  rewrite G,Fit. eexists. reflexivity.
Qed.

Definition index_ok len op :=
  match subscript op with Some i => index_inside i len | None => true end.
Definition view_length len op :=
  match subscript op with Some _ => 1 | None => len end.

Lemma open_progress {A} (l : vector A) b r st op :
  tree_ok l b -> describes_views b r st -> covered_tree b r ->
  share_allowed st (method_mode op) && index_ok (used l) op = true ->
  exists c, borrow_list b l op = Some (BorrowedRef c (next_ref b)) /\
            (sharedb (method_mode op) = true -> shared_book c).
Proof.
  intros V H T K. apply andb_true_iff in K as [J L].
  destruct (open_allowed _ _ _ _ _ V H T J) as [[C D] S].
  exists (add_window b (method_window l op) C). split.
  - unfold borrow_list,issue_ref,index_ok in *. rewrite D. cbn [option_map].
    destruct (subscript op); [now rewrite L|reflexivity].
  - apply (shared_descend b 0 _ (method_window l op)); [unfold descend; now rewrite D|exact S].
Qed.
