(* Executable regressions use the same inferred graph for different
   lengths, cursor inputs and allocation outcomes. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph DynAccess DynInference DynMutation DynStep DynSound DynPaths LoanBodies LoanCallExamples ListExamples ListRemovalExamples ListBorrowExamples ListLoopExamples.
Import ListNotations.
Open Scope nat_scope.

Definition rejects_at p :=
  match infer_dynamic p with Refused ((pc,_),_) => Some pc | _ => None end.
Definition guards p pcs :=
  match infer_dynamic p with
  | Finished points => Some (map (proven_at points) pcs)
  | _ => None
  end.

Definition growth_loop : dyn_graph :=
  [TestIndex 1 6;
   DoList (Indexed (Element 0 Shared)) [2];
   DoList AppendOne [3];
   DoList (Indexed StoreAt) [4];
   DoList NextIndex [5];
   DoList SkipIndex [0];
   DoList SkipIndex []].

Example growth_guards :
  guards growth_loop [0;1;2;3;4;5;6] = Some [false;true;true;true;true;false;false] /\
  taken_edges (TestIndex 1 6) (-1) 3 = [6] /\
  taken_edges (TestIndex 1 6) 3 3 = [6] /\ taken_edges (TestIndex 1 6) 3 4 = [1].
Proof. vm_compute. repeat split. Qed.

Definition merge_after op qs : dyn_graph :=
  [DoList (Indexed StoreAt) qs;
   DoList op [2];
   DoList (Indexed (Element 0 Shared)) []].

Example all_alternatives :
  guards (merge_after AppendOne [1;2]) [2] = Some [true] /\
  guards (merge_after (RemoveAt SwapLast) [2;1]) [2] = Some [false] /\
  guards (merge_after PopLast [1;2]) [2] = Some [false] /\
  guards (merge_after LoadIndex [2;1]) [2] = Some [false] /\
  rejects_at [DoList NextIndex []] = Some 0 /\
  rejects_at [TestIndex 1 2; DoList NextIndex [1]; DoList SkipIndex []] = Some 1.
Proof. vm_compute. repeat split. Qed.

Definition nested_loop op edge : dyn_graph :=
  [DoList (Indexed (Elements 0 Exclusive)) [1];
   DoList (Indexed (Subrange 1 0 Shared)) [2];
   DoList (Indexed (AliasOf 2 1)) [3];
   DoList (Indexed (ReadSlot 2)) [4];
   DoList op edge].

Example alias_on_back_edge :
  rejects_at (nested_loop AppendOne [3]) = Some 4 /\
  rejects_at (nested_loop (RemoveAt ShiftDown) [3]) = Some 4 /\
  rejects_at (nested_loop PopLast [3]) = Some 4 /\
  rejects_at (nested_loop (Indexed StoreAt) [3]) = Some 4 /\
  guards (nested_loop AppendOne [0]) [4] = Some [false].
Proof. vm_compute. repeat split. Qed.

(* Run the chosen path, checking each actual branch. Stop at the first
   trap. A missing edge or a stuck instruction would produce None. *)
Fixpoint trace_nodes {A} {describe : A -> aggregate bundle} (edit : payload_update describe)
    f p points (u : stimulus A) pc rest a : option (dyn_outcome A) :=
  match nth_error p pc with
  | None => None
  | Some n =>
      let result := advance_node edit f p points pc a n u in
      match rest,result with
      | q::tail,Some (Advanced z _) =>
          if in_dec Nat.eq_dec q (destinations a n) then trace_nodes edit f p points u q tail z
          else None
      | _,_ => result
      end
  end.

Definition trial {A} {describe : A -> aggregate bundle} (edit : payload_update describe)
    f p u rest a :=
  match infer_dynamic p with
  | Finished points => trace_nodes edit f p points u 0 rest a
  | _ => None
  end.

Definition tokens_trial p i j rest :=
  trial (set_to 99) (Layout 0 1) p (Input (Some 42) (Offer false None) j) rest
    (Running vacant sample start_book no_views i).

Example two_growth_trips :
  match tokens_trial growth_loop 1 0 [1;2;3;4;5;0;1;2;3;4;5;0;1] with
  | Some (Advanced z Ordinary) =>
      cursor z = 3%Z /\ vector_of z = tokens [10;99;99;42;42] /\
      resolve (loans_of z) parent_ref = None /\ resolve (loans_of z) child_ref = None /\
      locals_of z 0 = Some (ListRef 7 3)
  | _ => False
  end.
Proof. vm_compute. repeat split. Qed.

Example current_prefix_only :
  tokens_trial (merge_after PopLast [1]) 2 0 [1;2] = Some (BoundsTrap (ScalarBound 2 2)) /\
  tokens_trial [DoList (RemoveAt ShiftDown) []] (-1) 0 [] =
    Some (BoundsTrap (ScalarBound (-1) 3)) /\
  match tokens_trial [DoList (RemoveAt SwapLast) []] 0 0 [] with
  | Some (Advanced z (Extracted (Some 10))) => vector_of z = tokens [30;20]
  | _ => False
  end.
Proof. vm_compute. repeat split. Qed.

(* A full-list check of 1 succeeds. Neither an empty slice nor a
   one-element child admits a relative read at 1. *)
Definition short_window : dyn_graph :=
  DoList (Indexed StoreAt) [1] ::
  [DoList (Indexed (Elements 0 Exclusive)) [2];
   DoList (Indexed (Subrange 1 0 Shared)) [3];
   DoList (Indexed (AliasOf 2 1)) [4];
   DoList (Indexed (ReadSlot 2)) []].

Example relative_bounds :
  guards short_window [4] = Some [true] /\
  tokens_trial short_window 1 0 [1;2] = Some (BoundsTrap (SliceBound 1 0 3)) /\
  tokens_trial short_window 1 4 [1;2] = Some (BoundsTrap (SliceBound 1 4 3)) /\
  tokens_trial short_window 1 1 [1;2;3;4] = Some (BoundsTrap (ScalarBound 1 0)) /\
  tokens_trial short_window 1 2 [1;2;3;4] = Some (BoundsTrap (ScalarBound 1 1)).
Proof. vm_compute. repeat split. Qed.

(* The same program, cursor and two retained element loans. Ending
   the first element reference before push allows all three outcomes. *)
Definition retained_trial offer rest :=
  match pair_loans 9 with
  | Some (w,[a;b]) =>
      trial (@PayloadUpdate (aggregate bundle) id id (fun _ => eq_refl)) view_layout
        growth_loop (Input (Some (view_item b)) offer 0) rest
        (Running (with_buffer w) (single_view w a) start_book no_views 0)
  | _ => None
  end.

Example relocation_and_refusal :
  match retained_trial (Offer false (Some 128%Z)) [1;2],
        retained_trial (Offer true None) [1;2],
        retained_trial (Offer false None) [1;2] with
  | Some (Advanced z (Pushed [2] None)),Some (Advanced y (Pushed [] None)),
    Some (Advanced t (Pushed [] (Some (OutOfMemory,x)))) =>
      storage_ref (vector_of z) = Some (Backing 3 128) /\ list_size z = 2 /\
      resolve (loans_of z) parent_ref = None /\ slots (heap_of z) 2 = None /\
      read_view (heap_of z) v_first = Some 9%Z /\ read_view (heap_of z) v_last = Some 77%Z /\
      storage_ref (vector_of y) = Some (Backing 2 64) /\ list_size y = 2 /\
      storage_ref (vector_of t) = Some (Backing 2 64) /\ list_size t = 1 /\ x = view_item v_last
  | _,_,_ => False
  end.
Proof. vm_compute. repeat split. Qed.

Example next_trip_after_relocation :
  match retained_trial (Offer false (Some 128%Z)) [1;2;3;4;5;0;1],
        retained_trial (Offer false None) [1;2;3;4;5;0;6] with
  | Some (Advanced z Ordinary),Some (Advanced t Ordinary) =>
      cursor z = 1%Z /\ cursor t = 1%Z /\
      resolve (loans_of z) parent_ref = None /\
      resolve (loans_of z) child_ref = Some (Shared,Window (Some (Backing 3 128)) 1 1) /\
      read_ref (loans_of z) child_ref (vector_of z) 0 = Some (view_item v_last) /\
      idle_receiver (loans_of t) = true
  | _,_ => False
  end.
Proof. vm_compute. repeat split. Qed.

(* The loop writes within a proper subrange before shortening the
   vector. A new exclusive view sees the reduced length next time. *)
Definition edit_and_pop : dyn_graph :=
  [DoList (Indexed (Elements 0 Exclusive)) [1];
   DoList (Indexed (Subrange 1 0 Exclusive)) [2];
   DoList (Indexed (WriteSlot 1)) [3];
   DoList PopLast [0]].

Example update_then_shrink :
  tokens_trial edit_and_pop 1 3 [1;2;3;0;1] = Some (BoundsTrap (SliceBound 1 3 2)) /\
  match tokens_trial edit_and_pop 1 3 [1;2;3] with
  | Some (Advanced z (Extracted (Some 99))) =>
      vector_of z = tokens [10;20] /\ idle_receiver (loans_of z) = true
  | _ => False
  end.
Proof. vm_compute. repeat split. Qed.

(* No dummy element is needed to pop or test an empty collection. *)
Example empty_uninhabited :
  let describe := fun _ : Empty_set => Field (Bundle [] []) in
  let edit := @PayloadUpdate Empty_set describe id (fun _ => eq_refl) in
  let a := Running vacant (@Vector Empty_set None 0 0 []) start_book no_views (-1) in
  let input := @Input Empty_set None (Offer false None) 0 in
  trial edit (Layout 0 1) [TestIndex 0 1; DoList PopLast []] input [1] a =
    Some (Advanced a (Extracted None)).
Proof. vm_compute. reflexivity. Qed.

Definition shrink_loop : dyn_graph :=
  [TestIndex 1 2; DoList PopLast [0]; DoList SkipIndex []].
Definition shrink_points :=
  match infer_dynamic shrink_loop with Finished ps => ps | _ => [] end.
Example shrink_table : infer_dynamic shrink_loop = Finished shrink_points.
Proof. vm_compute. reflexivity. Qed.

(* A single inferred table works for any initial list and any
   nonnegative signed cursor. Construct the actual path to the exit. *)
Theorem shrink_to_cursor {A} {describe : A -> aggregate bundle}
    (edit : payload_update describe) f w id i xs l :
  list_rep describe w f l xs -> i64 i -> (0 <= i)%Z ->
  exists y ys, list_rep describe w f y ys /\
    used y = Nat.min (used l) (Z.to_nat i) /\
    dyn_prefix edit f shrink_loop shrink_points 0 (Running w l (new_receiver id) no_views i)
      2 (Running w y (new_receiver id) no_views i).
Proof.
  set (u := @Input A None (Offer false None) 0).
  intros Rep Word Nonneg. revert l Rep.
  induction xs as [|x xs IH] using rev_ind; intros l Rep;
    pose proof (used_exact _ _ _ _ _ Rep) as Len;
    destruct (index_inside i (used l)) eqn:B.
  - apply index_inside_spec in B. cbn in Len. lia.
  - exists l,[]. split; [exact Rep|]. split; [cbn in Len; lia|].
    eapply follow_edge with (n:=TestIndex 1 2)
      (z:=Running w l (new_receiver id) no_views i) (u:=u) (q:=2);
      [reflexivity|intros args valid; exact I|reflexivity| |constructor].
    unfold destinations,list_size. cbn [taken_edges cursor vector_of]. rewrite B. now left.
  - destruct (pop_sound _ _ _ _ _ _ Rep) as (y & E & P).
    pose proof (take_length _ _ _ _ _ _ _ _ Rep P) as Short.
    destruct (IH _ (remaining_valid _ _ _ _ _ _ _ _ P)) as (z & zs & R & L & Run).
    exists z,zs. split; [exact R|]. split; [apply index_inside_spec in B; lia|].
    eapply follow_edge with (n:=TestIndex 1 2)
      (z:=Running w l (new_receiver id) no_views i) (u:=u) (q:=1);
      [reflexivity|intros args valid; exact I|reflexivity| |].
    + unfold destinations,list_size. cbn [taken_edges cursor vector_of]. rewrite B. now left.
    + eapply follow_edge with (n:=DoList PopLast [0]) (u:=u) (q:=0) (ev:=Extracted (Some x));
        [reflexivity|intros args valid; exact I| |now left|exact Run].
      cbn -[pop].
      rewrite E. reflexivity.
  - assert (Z.to_nat i >= used l).
    { rewrite <- not_true_iff_false,index_inside_spec in B. lia. }
    exists l,(xs ++ [x]). split; [exact Rep|]. split; [lia|].
    eapply follow_edge with (n:=TestIndex 1 2)
      (z:=Running w l (new_receiver id) no_views i) (u:=u) (q:=2);
      [reflexivity|intros args valid; exact I|reflexivity| |constructor].
    unfold destinations,list_size. cbn [taken_edges cursor vector_of]. rewrite B. now left.
Qed.
