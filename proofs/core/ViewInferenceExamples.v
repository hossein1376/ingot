(* No caller-supplied bounds, tags or header assertions. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference ListRemovalExamples ListBorrowExamples ListLoopExamples.
Import ListNotations.
Open Scope nat_scope.

Definition accepted len p :=
  match infer_views len p with Finished _ => true | _ => false end.
Definition failure_point len p :=
  match infer_views len p with Refused (pc,_) => Some pc | _ => None end.

Example previous_graphs :
  map (accepted 3) [alias_loop;renewed_loop;choose_arm;siblings;joined_views] =
    [true;true;true;true;true] /\ failure_point 3 bad_loop = Some 4.
Proof. vm_compute. auto. Qed.

(* The local is overwritten by its own child. Each back edge adds a
   concrete ancestor, yet only one alternative is needed at node 1. *)
Definition deepen : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (SliceView 0 0 Exclusive 0 3) [1;2];
   Node (WriteView 0 2) []].

Example deep_fixed :
  let st := Views false [Row 0 Exclusive 3] in
  infer_views 3 deepen = Finished [(2,st);(1,st);first_point].
Proof. vm_compute. reflexivity. Qed.

Example deep_history :
  match simulate_views deepen [0;1;1;1;1] with
  | Some (_,b,r) => map tag (loans (self_book b)) = [5;4;3;2;1;0] /\
                    r 0 = Some (ListRef 7 5) /\ resolve b parent_ref = None
  | None => False
  end.
Proof. vm_compute. auto. Qed.

Lemma deep_schedule n :
  exists plan, schedule deepen (1::repeat 1 n ++ [2]) = Some plan.
Proof.
  induction n as [|n [plan P]].
  - eexists. reflexivity.
  - change (exists code, option_map (app (node_plan (live_views deepen) 1
      (Node (SliceView 0 0 Exclusive 0 3) [1;2])))
      (schedule deepen (1::repeat 1 n ++ [2])) = Some code).
    rewrite P. eexists. reflexivity.
Qed.

Theorem arbitrary_nesting n :
  exists plan z c s,
    schedule deepen (0::1::repeat 1 n ++ [2]) = Some plan /\
    execute_views (set_to 99) sample start_book no_views plan = Some (z,c,s) /\
    ready z c s /\ preserves_slots (describe:=plain) vacant (Layout 0 1) sample [10;20;30] z.
Proof.
  destruct (deep_schedule n) as [tail H].
  set (prefix := node_plan (live_views deepen) 0 (Node (OpenView 0 ItemsMut) [1])).
  assert (P : schedule deepen (0::1::repeat 1 n ++ [2]) = Some (prefix ++ tail)).
  { change (option_map (app prefix) (schedule deepen (1::repeat 1 n ++ [2])) = Some (prefix ++ tail)).
    now rewrite H. }
  destruct (automatic_collection_paths (set_to 99) sample deepen _ 7 _ _ _
    deep_fixed token_rep _ _ P) as (z & c & s & Run & V & Claim & _).
  exists (prefix ++ tail),z,c,s. auto.
Qed.

(* First trip permits the read. The second arrives with a narrower
   window at the same program point and must be checked again. *)
Definition shrinking : graph :=
  [Node (OpenView 0 ItemsMut) [1];
   Node (ReadView 0 2) [2;3];
   Node (SliceView 0 0 Exclusive 0 1) [1];
   Node PassView []].

Example reject_later_trip :
  infer_views 3 shrinking = Refused (1,Views false [Row 0 Exclusive 1]) /\
  (exists y b r, simulate_views shrinking [0;1;2] = Some (y,b,r)) /\
  simulate_views shrinking [0;1;2;1] = None.
Proof. vm_compute. split; [reflexivity|]. split; [repeat eexists|reflexivity]. Qed.

(* Only the receiver's original mode differs. At the second open, the
   root binding is dead but the shared child's parent is still held. *)
Definition hidden_parent meth : graph :=
  [Node (OpenView 0 meth) [1];
   Node (SliceView 1 0 Shared 1 3) [2];
   Node (OpenView 2 (Get 0)) [3];
   Node (ReadView 1 0) [4];
   Node (ReadView 2 0) []].

Example suspended_ancestor :
  accepted 3 (hidden_parent Items) = true /\
  failure_point 3 (hidden_parent ItemsMut) = Some 2 /\
  simulate_views (hidden_parent ItemsMut) [0;1;2] = None.
Proof. vm_compute. auto. Qed.

Definition differing_views arms op : graph :=
  [Node PassView arms;
   Node (OpenView 0 Items) [3];
   Node (OpenView 0 (GetMut 0)) [3];
   Node op []].

Example every_predecessor :
  accepted 3 (differing_views [1;2] (ReadView 0 0)) = true /\
  failure_point 3 (differing_views [1;2] (ReadView 0 1)) = Some 3 /\
  failure_point 3 (differing_views [2;1] (ReadView 0 1)) = Some 3 /\
  failure_point 3 (differing_views [2;1] (WriteView 0 0)) = Some 3.
Proof. vm_compute. repeat split. Qed.

Example moves_and_missing_bindings :
  let moved := [Node (OpenView 0 ItemsMut) [1]; Node (MoveView 1 0) [2]] in
  accepted 3 (moved ++ [Node (WriteView 1 2) []]) = true /\
  failure_point 3 (moved ++ [Node (ReadView 0 0) []]) = Some 2 /\
  failure_point 3 [Node (OpenView 0 ItemsMut) [1];Node (CopyView 1 0) []] = Some 1 /\
  failure_point 3 [Node PassView [8]] = Some 8 /\ failure_point 3 [] = Some 0.
Proof. vm_compute. repeat split. Qed.
