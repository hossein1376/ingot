(* Executable dynamics after last-use cleanup. The environment supplies
   a signed operand and the resources of any attempted push. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph DynAccess DynInference DynMutation.
Import ListNotations.
Open Scope nat_scope.

Record running (A : Type) := Running {
  heap_of : world;
  vector_of : vector A;
  loans_of : receiver_state;
  locals_of : bindings;
  cursor : Z
}.
Arguments Running {A}.
Arguments heap_of {A}.
Arguments vector_of {A}.
Arguments loans_of {A}.
Arguments locals_of {A}.
Arguments cursor {A}.

Record stimulus (A : Type) := Input {
  argument : option A;
  offer_of : proposal;
  supplied : Z
}.
Arguments Input {A}.
Arguments argument {A}.
Arguments offer_of {A}.
Arguments supplied {A}.

Inductive event (A : Type) :=
| Ordinary
| Pushed (spent : list alloc_id) (failure : option (alloc_error * A))
| Extracted (item : option A).
Arguments Ordinary {A}.
Arguments Pushed {A}.
Arguments Extracted {A}.

Definition out_bit n bit i len :=
  match n with
  | DoList op _ => after_index op bit
  | TestIndex _ _ => index_inside i len
  end.

Lemma edge_sound n bit i len q :
  In q (taken_edges n i len) -> In (q,out_bit n bit i len) (index_edges n bit).
Proof.
  destruct n; cbn [taken_edges out_bit index_edges].
  - intro I. apply in_map_iff. exists q. auto.
  - intros [<-|[]]. destruct (index_inside i len); cbn; auto.
Qed.

Definition fault_spec len b r n i j fault :=
  match n with
  | DoList (Indexed k) _ => appropriate_fault len b r k i j fault
  | DoList (RemoveAt _) _ => fault = ScalarBound i len /\ ~ legal_bounds fault
  | _ => False
  end.

Theorem fault_sound {A} (l : vector A) b r st n t i j fault :
  ready l b r -> describes_views b r st -> covered_tree b r ->
  view_transfer 1 (erase_width st) (action (project_node n)) = Some t ->
  dyn_fault (used l) b r n i j = Some fault ->
  fault_spec (used l) b r n i j fault.
Proof.
  intros V H C T. destruct n as [[k| | |how| | |] qs|]; try discriminate.
  - exact (indexed_trap _ _ _ _ (valid_tree _ _ _ V) H C k t i j fault T).
  - intro E. apply exact_trap in E as [-> Bad]. split; [reflexivity|assumption].
Qed.

Section Run.
Context {A} {describe : A -> aggregate bundle}.
Implicit Types (a z : running A) (u : stimulus A).

Definition inputs_ok f a n u xs :=
  match n with
  | DoList AppendOne _ =>
      exists x, argument u = Some x /\ push_input describe (heap_of a) f (vector_of a) xs x
  | DoList LoadIndex _ | DoList (Indexed (Subrange _ _ _)) _ => i64 (supplied u)
  | _ => True
  end.

Definition perform_op (edit : payload_update describe) f a n u : option (running A * event A) :=
  let '(Running w l b r i) := a in
  match n with
  | DoList (Indexed k) _ =>
      match run_action edit l b r (instantiate k i (supplied u)) with
      | Some (y,c,s) => Some (Running w y c s i,Ordinary)
      | None => None
      end
  | DoList AppendOne _ =>
      match argument u with
      | Some x =>
          match owner_push b (offer_of u) w f l x with
          | Some out => Some (Running (push_world out) (push_list out) b r i,
                              Pushed (retired_buffers out) (alloc_fail out))
          | None => None
          end
      | None => None
      end
  | DoList ((PopLast | RemoveAt _) as op) _ =>
      let pos := match op with RemoveAt how => Some (how,i) | _ => None end in
      match unpack (take_one b pos l) with
      | Some (y,item) => Some (Running w y b r i,Extracted item)
      | None => None
      end
  | DoList LoadIndex _ => Some (Running w l b r (supplied u),Ordinary)
  | DoList NextIndex _ => Some (Running w l b r (i+1),Ordinary)
  | DoList SkipIndex _ => Some (a,Ordinary)
  | TestIndex _ _ => if idle_receiver b then Some (a,Ordinary) else None
  end.

Definition effect f a xs n u z ys ev :=
  let '(Running w l b _ i) := a in
  let '(Running v y c _ _) := z in
  match n,ev with
  | DoList AppendOne _,Pushed spent failed =>
      idle_receiver b = true /\ c = b /\
      exists x, argument u = Some x /\
      push_post describe (offer_of u) w f l xs x (PushResult v y spent failed) /\
      ys = kept_items xs x (PushResult v y spent failed) /\
      used y = match failed with None => S (used l) | Some _ => used l end
  | DoList ((PopLast | RemoveAt _) as op) _,Extracted item =>
      let pos := match op with RemoveAt how => Some (how,i) | _ => None end in
      idle_receiver b = true /\ c = b /\ v = w /\ take_effect describe w f l xs pos y ys item
  | DoList (Indexed _) _,Ordinary =>
      v = w /\ same_header l y /\ item_claims describe ys = item_claims describe xs
  | (DoList (LoadIndex | NextIndex | SkipIndex) _ | TestIndex _ _),Ordinary =>
      v = w /\ y = l /\ c = b /\ ys = xs
  | _,_ => False
  end.

Definition concrete_ok f a xs st bit :=
  list_rep describe (heap_of a) f (vector_of a) xs /\ i64 (cursor a) /\
  ready (vector_of a) (loans_of a) (locals_of a) /\
  describes_views (loans_of a) (locals_of a) st /\ evidence bit (cursor a) (used (vector_of a)).
End Run.
