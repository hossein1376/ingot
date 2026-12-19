(* A graph with one signed cursor. LoadIndex replaces the cursor from
   the environment. A slice uses [cursor, supplied_end). TestIndex
   selects an edge by testing the cursor against the current length. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference.
Import ListNotations.
Open Scope nat_scope.

Inductive indexed_op :=
| Element (d : local) (m : mode)
| Elements (d : local) (m : mode)
| Subrange (d a : local) (m : mode)
| AliasOf (d a : local)
| MoveFrom (d a : local)
| ReadSlot (a : local)
| WriteSlot (a : local)
| StoreAt.

Inductive dyn_op :=
| Indexed (op : indexed_op)
| AppendOne | PopLast | RemoveAt (how : removal)
| LoadIndex | NextIndex | SkipIndex.

Inductive dyn_node :=
| DoList (op : dyn_op) (next : list nat)
| TestIndex (yes no : nat).
Definition dyn_graph := list dyn_node.

Definition instantiate op (i j : Z) :=
  match op with
  | Element d m => OpenView d (match m with Shared => Get i | Exclusive => GetMut i end)
  | Elements d m => OpenView d (match m with Shared => Items | Exclusive => ItemsMut end)
  | Subrange d a m => SliceView d a m i j
  | AliasOf d a => CopyView d a
  | MoveFrom d a => MoveView d a
  | ReadSlot a => ReadView a i
  | WriteSlot a => WriteView a i
  | StoreAt => WriteOwner i
  end.

(* The permission graph gives each view one abstract slot. Structural
   operations and the length test require the receiver to be idle.
   No dummy slot is ever accessed by the dynamic evaluator. *)
Definition projected_op op :=
  match op with
  | Indexed k => instantiate k 0 1
  | AppendOne | PopLast | RemoveAt _ => WriteOwner 0
  | LoadIndex | NextIndex | SkipIndex => PassView
  end.
Definition project_node n :=
  match n with
  | DoList op qs => Node (projected_op op) qs
  | TestIndex yes no => Node (WriteOwner 0) [yes;no]
  end.
Definition project_graph := map project_node.
Definition demand_at p pc := at_pc (live_views (project_graph p)) pc.

(* Equality of abstract widths does not imply equality of physical
   windows. Keep the exact windows in the concrete receiver. *)
Definition unit_row e := Row (name e) (permission e) 1.
Definition erase_width st := Views (shared_tree st) (map unit_row (rows st)).

Lemma erase_prune keep es :
  prune keep (map unit_row es) = map unit_row (prune keep es).
Proof.
  unfold prune. induction es as [|e es IH]; [reflexivity|].
  cbn [filter map unit_row name]. destruct (keep (name e)); cbn [map]; now rewrite IH.
Qed.

Lemma erase_restrict live st :
  restrict_views live (erase_width st) = erase_width (restrict_views live st).
Proof.
  unfold restrict_views,erase_width. cbn [rows shared_tree]. now rewrite erase_prune.
Qed.

Lemma erase_install st bit d src m n :
  erase_width (install st bit d src m n) = install (erase_width st) bit d src m 1.
Proof.
  unfold erase_width,install. cbn [rows shared_tree map]. now rewrite erase_prune.
Qed.

Lemma erase_available st a :
  available (erase_width st) a = option_map unit_row (available st a).
Proof.
  unfold available,erase_width. cbn [rows]. destruct (rows st) as [|e tail]; [reflexivity|].
  cbn [map unit_row name]. destruct (name e =? a); [reflexivity|].
  induction tail as [|f tail IH]; [reflexivity|].
  cbn [map find unit_row name permission].
  destruct ((name f =? a) && sharedb (permission f)); [reflexivity|exact IH].
Qed.

Lemma erase_empty st : no_rows (erase_width st) = no_rows st.
Proof. unfold no_rows,erase_width. cbn [rows]. now destruct (rows st). Qed.

Lemma erase_share st m : share_allowed (erase_width st) m = share_allowed st m.
Proof. unfold share_allowed. rewrite erase_empty. reflexivity. Qed.

(* Both scalar accesses and slices carry their actual failing operands. *)
Inductive bounds_request :=
| ScalarBound (i : Z) (n : nat)
| SliceBound (i j : Z) (n : nat).

Definition within req :=
  match req with
  | ScalarBound i n => index_inside i n
  | SliceBound i j n => ((0 <=? i) && (i <=? j) && (j <=? Z.of_nat n))%Z
  end.
Definition legal_bounds req :=
  match req with
  | ScalarBound i n => (0 <= i < Z.of_nat n)%Z
  | SliceBound i j n => (0 <= i /\ i <= j <= Z.of_nat n)%Z
  end.
Lemma within_spec req : within req = true <-> legal_bounds req.
Proof.
  destruct req; cbn [within legal_bounds]; [apply index_inside_spec|].
  rewrite !andb_true_iff,!Z.leb_le. tauto.
Qed.

Definition check_request req := if within req then None else Some req.
Theorem exact_trap req fault :
  check_request req = Some fault <-> fault = req /\ ~ legal_bounds req.
Proof.
  unfold check_request. rewrite <- within_spec. destruct (within req); intuition congruence.
Qed.
Lemma checked_bounds req : check_request req = None <-> within req = true.
Proof. unfold check_request. destruct (within req); intuition congruence. Qed.

Definition view_size b (r : bindings) a :=
  match r a with
  | Some h => match resolve b h with Some (_,q) => slot_count q | None => 0 end
  | None => 0
  end.
Definition indexed_fault len b r op i j :=
  match op with
  | Element _ _ | StoreAt => check_request (ScalarBound i len)
  | ReadSlot a | WriteSlot a => check_request (ScalarBound i (view_size b r a))
  | Subrange _ a _ => check_request (SliceBound i j (view_size b r a))
  | _ => None
  end.
Definition dyn_fault len b r n i j :=
  match n with
  | DoList (Indexed op) _ => indexed_fault len b r op i j
  | DoList (RemoveAt _) _ => check_request (ScalarBound i len)
  | _ => None
  end.
