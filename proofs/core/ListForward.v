(* Forward transfer depends only on the list length and the live
   binding summary. Offsets in the actual list stay in the concrete
   projection table. The checker tests offsets relative to a view. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings.
Import ListNotations.
Open Scope nat_scope.

Definition slice_ok e m i j :=
  (sharedb m || negb (sharedb (permission e))) &&
  ((0 <=? i) && (i <=? j) && (j <=? Z.of_nat (span e)))%Z.

Definition source_ok st a i writing :=
  match available st a with
  | Some e => (negb writing || negb (sharedb (permission e))) && index_inside i (span e)
  | None => false
  end.

Definition view_transfer len st op : option view_state :=
  match op with
  | OpenView d meth =>
      let m := method_mode meth in
      if share_allowed st m && index_ok len meth
      then Some (install st (sharedb m) d None m (view_length len meth))
      else None
  | SliceView d a m i j =>
      match available st a with
      | Some e => if slice_ok e m i j
                  then Some (install st (shared_tree st && sharedb m) d None m (Z.to_nat (j-i)))
                  else None
      | None => None
      end
  | CopyView d a =>
      match available st a with
      | Some e => if sharedb (permission e)
                  then Some (install st (shared_tree st) d None Shared (span e))
                  else None
      | None => None
      end
  | MoveView d a =>
      option_map (fun e => install st (shared_tree st) d (Some a) (permission e) (span e))
        (available st a)
  | ReadView a i => if source_ok st a i false then Some st else None
  | WriteView a i => if source_ok st a i true then Some st else None
  | WriteOwner i => if no_rows st && index_inside i len then Some st else None
  | PassView => Some st
  end.

Definition forward_node len st live op := view_transfer len (restrict_views live st) op.

Section Transfer.
Context {A : Type} (l : vector A) (b : receiver_state) (r : bindings) (st : view_state).
Hypothesis V : tree_ok l b.
Hypothesis H : describes_views b r st.
Hypothesis T : covered_tree b r.

Lemma source_locates a i writing :
  source_ok st a i writing = true ->
  exists h m j, r a = Some h /\ locate b h i = Some (m,j) /\
                (writing = true -> m = Exclusive).
Proof.
  unfold source_ok. destruct (available _ _) as [e|] eqn:E; [|discriminate].
  destruct (available_sound _ _ _ _ _ _ V H T E) as (h & q & F & R & W).
  rewrite andb_true_iff. intros [K J].
  exists h,(permission e),(first_slot q + Z.to_nat i).
  split; [exact F|]. split; [unfold locate; now rewrite R,W,J|].
  intros ->. now destruct (permission e).
Qed.

Lemma slice_progress a e m i j :
  available st a = Some e -> slice_ok e m i j = true ->
  exists h c, r a = Some h /\ reborrow b h m i j = Some c /\ tree_ok l c /\
    preserves_names b c /\
    (exists q, resolve c (next_ref b) = Some (m,q) /\ slot_count q = Z.to_nat (j-i)) /\
    (shared_tree st && sharedb m = true -> shared_book c).
Proof.
  intros E K. destruct (available_sound _ _ _ _ _ _ V H T E) as (h & q & F & R & W).
  unfold slice_ok in K. apply andb_true_iff in K as [D J].
  assert (L : fits_window q i j = true) by (unfold fits_window; now rewrite W).
  assert (M : m = Exclusive -> permission e = Exclusive).
  { intros ->. now destruct (permission e). }
  destruct (proj2 (reborrow_iff l b h m i j V)
    (ex_intro _ _ (ex_intro _ _ (conj R (conj (proj1 (fits_window_spec _ _ _) L) M)))))
    as [c C].
  exists h,c. split; [exact F|]. split; [exact C|].
  destruct (reborrow_sound _ _ _ _ _ _ _ V C) as (U & x & p & _ & _ & _ & Ext & _).
  destruct Ext as (_ & Frame & _ & _ & G).
  split; [exact U|]. split; [exact Frame|]. split; [eexists; split; [exact G|reflexivity]|].
  rewrite andb_true_iff. intros [S B]. unfold reborrow in C. rewrite R,L in C.
  exact (shared_descend _ _ _ _ _ C (sharing _ _ _ H S) B).
Qed.

Theorem transfer_simulates op t :
  view_transfer (used l) st op = Some t ->
  exists c s, check_action l b r op = Some (c,s) /\ describes_views c s t.
Proof.
  destruct op as [d meth|d a m i j|d a|d a|a i|a i|i|];
    cbn [view_transfer check_action target register_step check_access].
  - destruct (share_allowed _ _ && index_ok _ _) eqn:K; [|discriminate].
    intro E. injection E as <-. destruct (open_progress _ _ _ _ _ V H T K) as (c & F & S).
    rewrite F. destruct (tree_borrow _ _ _ _ _ V F) as (_ & U & _ & Frame & _ & _ & R).
    eexists. eexists. split; [reflexivity|].
    apply (install_sound l _ _ _ _ _ _ _ None _ _ _ H U Frame R); [|exact S].
    unfold method_window,view_length. now destruct (subscript meth).
  - destruct (available _ _) as [e|] eqn:J; [|discriminate].
    destruct (slice_ok _ _ _ _) eqn:K; [|discriminate]. intro E. injection E as <-.
    destruct (slice_progress _ _ _ _ _ J K) as (h & c & F & C & U & Frame & (q & R & W) & S).
    rewrite F,C. eexists. eexists. split; [reflexivity|].
    exact (install_sound l _ _ _ _ _ _ d None _ _ _ H U Frame R W S).
  - destruct (available _ _) as [e|] eqn:J; [|discriminate].
    destruct (available_sound _ _ _ _ _ _ V H T J) as (h & q & F & R & W).
    rewrite F,R. destruct (permission e); [|discriminate]. intro E. injection E as <-.
    eexists. eexists. split; [reflexivity|].
    exact (install_sound l _ _ _ _ _ _ d None _ _ _ H V
       (fun _ _ X => conj X eq_refl) R W (sharing _ _ _ H)).
  - destruct (available _ _) as [e|] eqn:J; [|discriminate].
    destruct (available_sound _ _ _ _ _ _ V H T J) as (h & q & F & R & W).
    rewrite F,R. intro E. injection E as <-. eexists. eexists. split; [reflexivity|].
    exact (install_sound l _ _ _ _ _ _ d (Some a) _ _ _ H V
       (fun _ _ X => conj X eq_refl) R W (sharing _ _ _ H)).
  - destruct (source_ok _ _ _ _) eqn:J; [|discriminate].
    destruct (source_locates _ _ _ J) as (h & m & j & F & L & _).
    rewrite F,L. intro E. injection E as <-. eauto.
  - destruct (source_ok _ _ _ _) eqn:J; [|discriminate].
    destruct (source_locates _ _ _ J) as (h & m & j & F & L & M).
    rewrite F,L,(M eq_refl). intro E. injection E as <-. eauto.
  - destruct (no_rows st && _) eqn:J; [|discriminate]. apply andb_true_iff in J as [K L].
    rewrite (empty_idle _ _ _ H T K),L. intro E. injection E as <-. exists b,r. auto.
  - intro E. injection E as <-. eauto.
Qed.
End Transfer.

Lemma check_ready {A} (l : vector A) b r op c s :
  ready l b r -> check_action l b r op = Some (c,s) -> ready l c s.
Proof.
  intro V. unfold check_action. destruct (target op).
  - intro E. exact (proj1 (register_sound _ _ _ _ _ _ V E)).
  - destruct (check_access _ _ _ _); [|discriminate]. intro E. now injection E as <- <-.
Qed.

Theorem node_simulates {A} (l : vector A) b r st D pc n t :
  ready l b r -> describes_views b r st ->
  forward_node (used l) st (at_pc D pc) (action n) = Some t ->
  exists c s, permissions l b r (node_plan D pc n) = Some (c,s) /\
              ready l c s /\ describes_views c s t.
Proof.
  intros V H F. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  destruct (trim_total b r (at_pc D pc) B) as (d & E & T).
  pose proof (cleanup_ready T l V) as U.
  pose proof (valid_tree _ _ _ U) as W.
  destruct (transfer_simulates _ _ _ _ W (restrict_sound _ _ _ _ _ _ W H T)
    (cleanup_covers _ _ _ _ _ V T) _ _ F) as (c & s & C & P).
  exists c,s. split.
  - cbn [node_plan permissions]. unfold prepare_views. rewrite E. cbn [option_map]. now rewrite C.
  - split; [exact (check_ready _ _ _ _ _ _ U C)|exact P].
Qed.
