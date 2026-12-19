(* Product of the permission abstraction and one relational fact:
   the current cursor is in [0, len). A false bit means unknown. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph.
Import ListNotations.
Open Scope nat_scope.

Definition evidence bit (i : Z) len :=
  bit = true -> (0 <= i < Z.of_nat len)%Z.

Definition full_index op :=
  match op with Indexed (Element _ _ | StoreAt) | RemoveAt _ => true | _ => false end.

Definition after_index op bit :=
  match op with
  | Indexed _ => if full_index op then true else bit
  | AppendOne | SkipIndex => bit
  | PopLast | RemoveAt _ | NextIndex | LoadIndex => false
  end.

Definition permitted_index n bit :=
  match n with DoList NextIndex _ => bit | _ => true end.

Definition index_edges n bit :=
  match n with
  | TestIndex yes no => [(yes,true);(no,false)]
  | DoList op qs => map (fun q => (q,after_index op bit)) qs
  end.

Definition taken_edges n i len :=
  match n with
  | TestIndex yes no => [if index_inside i len then yes else no]
  | DoList _ qs => qs
  end.

Lemma projected_edge n bit q k :
  In (q,k) (index_edges n bit) -> In q (edges (project_node n)).
Proof.
  destruct n as [op qs|yes no]; cbn [index_edges project_node edges].
  - rewrite in_map_iff. intros (a & E & I). now injection E as -> _.
  - intros [E|[E|[]]]; injection E as ->; cbn; auto.
Qed.

Definition dynamic_point := (view_point * bool)%type.
Definition dyn_start : dynamic_point := (first_point,false).
Definition dyn_dec (a b : dynamic_point) : {a=b}+{a<>b}.
Proof. decide equality; [apply Bool.bool_dec|apply point_dec]. Defined.

Definition dyn_expand (p : dyn_graph) D (pt : dynamic_point) : option (list dynamic_point) :=
  let '((pc,st),bit) := pt in
  match nth_error p pc with
  | None => None
  | Some n =>
      if permitted_index n bit then
        match forward_node 1 st (at_pc D pc) (action (project_node n)) with
        | None => None
        | Some t => Some (map (fun edge => ((fst edge,t),snd edge)) (index_edges n bit))
        end
      else None
  end.

Definition dyn_next p := dyn_expand p (live_views (project_graph p)).
Definition dyn_factors p := 2 :: view_factors (project_graph p).
Definition infer_dynamic p := saturate dyn_dec (dyn_next p) dyn_start (dyn_factors p).

Lemma discovery_projects p x :
  discovered_point (dyn_next p) dyn_start x ->
  discovered_point (successors_of 1 (project_graph p)) first_point (fst x).
Proof.
  intro R. induction R as [|[[pc st] bit] ys y R IH E I]; [constructor|].
  unfold dyn_next,dyn_expand in E.
  destruct (nth_error p pc) as [n|] eqn:N; [|discriminate].
  destruct (permitted_index n bit); [|discriminate].
  destruct (forward_node _ _ _ _) as [t|] eqn:F; [|discriminate]. injection E as <-.
  apply in_map_iff in I as ([q k] & <- & J).
  eapply follow_point; [exact IH| |].
  - cbn [fst]. unfold successors_of,expand_view,project_graph. rewrite nth_error_map,N.
    unfold project_graph in F. cbn [option_map]. rewrite F. reflexivity.
  - apply in_map_iff. exists q. split; [reflexivity|exact (projected_edge _ _ _ _ J)].
Qed.

Theorem dynamic_result p :
  match infer_dynamic p with
  | Searching _ _ => False
  | Finished points => NoDup points /\ closed_points (dyn_next p) dyn_start points /\
                        (forall x, In x points -> discovered_point (dyn_next p) dyn_start x)
  | Refused x => discovered_point (dyn_next p) dyn_start x /\ dyn_next p x = None
  end.
Proof.
  unfold infer_dynamic. apply (saturate_ok _ _ _ _
    (list_prod (view_universe 1 (project_graph p)) [false;true])).
  - intros [x k] H. apply in_prod_iff. split; [|destruct k; cbn; auto].
    exact (covers_point _ _ _ _ (discovery_projects _ _ H)).
  - rewrite length_prod. pose proof (room_for_closure 1 (project_graph p)).
    unfold dyn_factors,product in *. cbn [fold_right length]. lia.
Qed.

Theorem dynamic_terminates p seen pending :
  infer_dynamic p <> Searching seen pending.
Proof. intro E. pose proof (dynamic_result p) as R. now rewrite E in R. Qed.

Theorem dynamic_least p points :
  infer_dynamic p = Finished points ->
  closed_points (dyn_next p) dyn_start points /\
  forall other, closed_points (dyn_next p) dyn_start other -> incl points other.
Proof.
  intro E. pose proof (dynamic_result p) as R. rewrite E in R.
  destruct R as (_ & Closed & Reach). split; [exact Closed|].
  intros other C x I. exact (least_points _ _ _ C _ (Reach _ I)).
Qed.

(* Elide a full-list guard only if every arriving alternative proves
   it. The bound for an independent slice is always checked separately. *)
Definition proven_at (points : list dynamic_point) pc :=
  forallb (fun pt => negb (fst (fst pt) =? pc) || snd pt) points.
Lemma proven_at_sound points pc st bit i len :
  In ((pc,st),bit) points -> evidence bit i len ->
  proven_at points pc = true -> index_inside i len = true.
Proof.
  intros I H. unfold proven_at. rewrite forallb_forall. intro P.
  specialize (P _ I). cbn [fst snd] in P. rewrite Nat.eqb_refl in P. now apply index_inside_spec,H.
Qed.

Definition fast_fault proved len b r n i j :=
  match n with
  | DoList op _ => if proved && full_index op then None else dyn_fault len b r n i j
  | TestIndex _ _ => None
  end.

Theorem guard_refines points pc st bit i len b r n j :
  In ((pc,st),bit) points -> evidence bit i len ->
  fast_fault (proven_at points pc) len b r n i j = dyn_fault len b r n i j.
Proof.
  intros I E. destruct n as [op qs|]; [|reflexivity].
  unfold fast_fault. destruct (proven_at points pc) eqn:P; [|reflexivity].
  pose proof (proven_at_sound _ _ _ _ _ _ I E P) as H.
  destruct op as [[| | | | | | |]| | | | | |]; try reflexivity;
    cbn [full_index dyn_fault indexed_fault]; symmetry; now apply checked_bounds.
Qed.
