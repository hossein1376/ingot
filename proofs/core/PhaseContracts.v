From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Storage Loans AggregatePlaces AggregateMemory
  ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListRemoval ListGuard ListReborrow PhaseSyntax PhaseExec.
Import ListNotations.
Open Scope nat_scope.

Definition scalar (_ : Z) := Field (Bundle [] []).
Definition represented w l xs :=
  list_rep scalar w (Layout 8 8) l xs /\ Forall i64 xs.
Definition outside xs i := (i < 0 \/ lengthZ xs <= i)%Z.
Definition initial_view := ListRef 0 1.
Definition projected_book (l : words) :=
  add_window (new_receiver 0) (method_window l Items)
    (issue (initial 0 1) (owner 0 1) (self_grant Shared)).

Lemma view_valid l :
  receiver_ok l (projected_book l) /\
  resolve (projected_book l) initial_view = Some (Shared,method_window l Items).
Proof.
  destruct (borrow_sound (new_receiver 0) l Items (projected_book l) initial_view
    (receiver_init l 0) eq_refl) as (V & H & _). auto.
Qed.

(* Delegation can introduce a fresh shared sibling while direct use of
   the busy exclusive owner is denied. No global idle precondition. *)
Theorem shared_count_allowed (l : words) b h q :
  receiver_ok l b -> resolve b h = Some (Shared,q) ->
  idle_receiver b = false /\ effective (self_book b) 0 = None /\
  exists c, issue_ref b Shared (method_window l Items) = Some c /\
    receiver_ok l c /\ resolve c h = Some (Shared,q) /\
    read_count l c (next_ref b) = Some (used l) /\ next_ref b <> h.
Proof.
  intros Valid Handle. destruct (live_blocks_owner _ _ _ _ _ Valid Handle) as [Busy Owner].
  split; [exact Busy|]. split; [exact Owner|].
  destruct (proj2 (shared_only b l Items h Shared q Valid Handle)
    (conj eq_refl eq_refl)) as [a Run].
  unfold borrow_list in Run. cbn [method_mode subscript] in Run.
  destruct (issue_ref b Shared (method_window l Items)) as [c|] eqn:E; [|discriminate].
  assert (Q : in_list l (method_window l Items)) by (split; [reflexivity|apply Nat.le_refl]).
  destruct (issue_sound _ _ _ _ _ Valid Q E) as (Ok & Fresh & Preserve & New).
  exists c. split; [reflexivity|]. split; [exact Ok|].
  split; [now apply Preserve|]. split.
  - unfold read_count. now rewrite Fresh.
  - congruence.
Qed.

Theorem suspended_count_denied (l : words) b h q i j c :
  tree_ok l b -> resolve b h = Some (Exclusive,q) ->
  reborrow b h Shared i j = Some c ->
  read_count l c h = None /\ read_count l c (next_ref b) = Some (used l).
Proof.
  intros T R Run. destruct (reborrow_sound _ _ _ _ _ _ _ T Run)
    as (_ & x & p & _ & Prev & _ & Ext & _ & Now).
  destruct Ext as (_ & _ & _ & _ & Fresh). rewrite R in Prev.
  injection Prev as M _. unfold read_count. rewrite Now, <- M, Fresh. auto.
Qed.

(* Exact computed prefix, including both predecessors of the Boolean join.
   The book contains the length reader, the view, and the suspended root. *)
Definition guarded (l : words) i body :=
  let low := less i 0%Z in
  let high := geq i (Z.of_nat (used l)) in
  let reject := Trace (Enter 2) (Done (-1)%Z l) in
  Trace (Enter 0) (Trace (Enter 1) (Trace (Test (1,11) low)
    (if low then Trace (Enter 5) (Trace (Enter 6) (Trace (Test (6,2) true) reject))
     else Trace (Enter 4) (Trace (LengthRead (ListRef 0 2) [2;1;0] (used l))
       (Trace (Enter 7) (Trace (Enter 6) (Trace (Test (6,2) high)
         (if high then reject else Trace (Enter 3) (Trace (Enter 8) body))))))))).

Definition indexed (l : words) i (k : Z -> run) :=
  Trace (Bounds (8,7) initial_view i (used l))
    (if bad i (used l) then Trap (8,7) i (used l) else
     Trace (Load (8,9) initial_view i (used l))
       (match read_ref (projected_book l) initial_view l i with
        | Some z => k z | None => Stuck end)).

Lemma guard_cases w l xs i body :
  represented w l xs ->
  (outside xs i /\ observe (guarded l i body) = Done (-1)%Z l) \/
  (in_range xs i /\ observe (guarded l i body) = observe body).
Proof.
  intros [Rep _]. pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ Rep)) as Len.
  unfold guarded,less,geq,outside,in_range,lengthZ. rewrite Len.
  destruct (i <? 0)%Z eqn:L; [apply Z.ltb_lt in L; left; auto|].
  apply Z.ltb_ge in L. destruct (Z.of_nat (length xs) <=? i)%Z eqn:H.
  - apply Z.leb_le in H. left. auto.
  - apply Z.leb_gt in H. right. auto.
Qed.

Theorem actual_read w l xs i k :
  represented w l xs -> in_range xs i ->
  exists v, at_position xs i v /\ i64 v /\
    locate (projected_book l) initial_view i = Some (Shared,Z.to_nat i) /\
    indexed l i k = Trace (Bounds (8,7) initial_view i (length xs))
      (Trace (Load (8,9) initial_view i (length xs)) (k v)).
Proof.
  intros [Rep Words] Range.
  pose proof (length_exact _ _ _ _ (array_rep _ _ _ _ _ Rep)) as Len.
  destruct (view_valid l) as [V H].
  assert (Loc : locate (projected_book l) initial_view i = Some (Shared,Z.to_nat i)).
  { apply locate_spec. exists (method_window l Items). split; [exact H|].
    change ((0 <= i < Z.of_nat (used l))%Z /\ Z.to_nat i = Z.to_nat i).
    rewrite Len. auto. }
  destruct (read_ref_exact _ _ _ _ _ _ _ _ _ _ Rep V Loc) as [_ [Read _]].
  destruct (index_exists _ _ Range) as [v E]. destruct Range as [Lo Hi].
  exists v. split.
  - exists (Z.to_nat i). split; [now apply Z2Nat.id|exact E].
  - split; [exact (proj1 (Forall_forall _ _) Words v (nth_error_In _ _ E))|].
    split; [exact Loc|]. unfold indexed,bad. unfold lengthZ in Hi.
    rewrite Len, (proj2 (Z.ltb_ge _ _) Lo), (proj2 (Z.leb_gt _ _) Hi), Read,E.
    reflexivity.
Qed.
