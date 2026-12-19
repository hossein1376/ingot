(* A finite graph of list operations. Edges preserve local names.
   Successors are alternative control choices, including back edges.
   No successors means return with no escaping views. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders Backward.
Import ListNotations.
Open Scope nat_scope.

Inductive view_op :=
| OpenView (d : local) (op : list_method)
| SliceView (d a : local) (m : mode) (i j : Z)
| CopyView (d a : local)
| MoveView (d a : local)
| ReadView (a : local) (i : Z)
| WriteView (a : local) (i : Z)
| WriteOwner (i : Z)
| PassView.

Definition view_operands op :=
  match op with
  | OpenView _ _ | WriteOwner _ | PassView => []
  | SliceView _ a _ _ _ | CopyView _ a | MoveView _ a | ReadView a _ | WriteView a _ => [a]
  end.
Definition target op :=
  match op with
  | OpenView d _ | SliceView d _ _ _ _ | CopyView d _ | MoveView d _ => Some d
  | _ => None
  end.
Record view_node := Node { action : view_op; edges : list nat }.
Definition graph := list view_node.
Definition demands := list (list local).
Definition at_pc (D : demands) pc := nth pc D [].
Definition transfer_views D n :=
  nodup Nat.eq_dec (live_inputs (view_operands (action n)) (target (action n))
                     (flat_map (at_pc D) (edges n))).
Fixpoint iterate_views (p : graph) fuel : demands :=
  match fuel with
  | 0 => []
  | S count => let D := iterate_views p count in map (transfer_views D) p
  end.
Definition live_views p := iterate_views p (length p).

(* A witness ends at a use. It may revisit the same branch or loop
   header any number of times without first replacing the value. *)
Inductive route (p : graph) (a : local) : nat -> list nat -> Prop :=
| at_use pc n : nth_error p pc = Some n -> In a (view_operands (action n)) -> route p a pc [pc]
| via_edge pc n next path :
    nth_error p pc = Some n -> target (action n) <> Some a ->
    In next (edges n) -> route p a next path -> route p a pc (pc::path).

Definition view_use p pc a := exists path, route p a pc path.

Lemma route_suffix p a pc path q :
  route p a pc path -> NoDup path -> In q path ->
  exists tail, route p a q tail /\ NoDup tail.
Proof.
  intro R. induction R as [pc n E U|pc n next path E K I R IH]; intros N [<-|J].
  - exists [pc]. eauto using at_use.
  - contradiction.
  - exists (pc::path). eauto using via_edge.
  - inversion N; subst. auto.
Qed.

Lemma simple_route p a pc path :
  route p a pc path -> exists short, route p a pc short /\ NoDup short.
Proof.
  intro R. induction R as [pc n E U|pc n next path E K I R IH].
  - exists [pc]. split; [eauto using at_use|constructor; [simpl; tauto|constructor]].
  - destruct IH as (s & H & N). destruct (in_dec Nat.eq_dec pc s) as [J|J].
    + exact (route_suffix _ _ _ _ _ H N J).
    + exists (pc::s). split; [eauto using via_edge|now constructor].
Qed.

Lemma route_bound p a pc path :
  route p a pc path -> NoDup path -> length path <= length p.
Proof.
  intros R N. rewrite <- (length_seq (length p) 0).
  apply NoDup_incl_length; [exact N|]. intros q I. apply in_seq.
  destruct (route_suffix _ _ _ _ _ R N I) as (s & H & _).
  assert (J : nth_error p q <> None) by (inversion H; subst; congruence).
  apply nth_error_Some in J. lia.
Qed.

Lemma step_demand p D pc a :
  In a (at_pc (map (transfer_views D) p) pc) <->
  exists n, nth_error p pc = Some n /\
    (In a (view_operands (action n)) \/
     (target (action n) <> Some a /\ exists q, In q (edges n) /\ In a (at_pc D q))).
Proof.
  unfold at_pc at 1. revert pc. induction p as [|n p IH]; intros [|pc]; cbn [map nth nth_error].
  - split; [contradiction|intros [? [E _]]; discriminate].
  - split; [contradiction|intros [? [E _]]; discriminate].
  - unfold transfer_views. rewrite nodup_In, live_inputs_spec, in_flat_map. split.
    + intro H. exists n. auto.
    + intros [y [E H]]. now injection E as ->.
  - apply IH.
Qed.

Theorem iteration_exact p fuel pc a :
  In a (at_pc (iterate_views p fuel) pc) <->
  exists path, route p a pc path /\ length path <= fuel.
Proof.
  revert pc. induction fuel as [|fuel IH]; intro pc.
  - split; [destruct pc; contradiction|]. intros (s & R & L). inversion R; subst; cbn in L; lia.
  - cbn [iterate_views]. rewrite step_demand. split.
    + intros (n & E & [U|[K [q [I H]]]]).
      * exists [pc]. split; [eauto using at_use|cbn; lia].
      * apply IH in H as (s & R & L). exists (pc::s). split; [eauto using via_edge|cbn; lia].
    + intros (s & R & L). inversion R as [j n E U|j n q path E K I H]; subst.
      * exists n. auto.
      * exists n. split; [exact E|]. right. split; [exact K|]. exists q. split; [exact I|].
        apply IH. exists path. cbn in L. split; [exact H|lia].
Qed.

Theorem demand_exact p pc a : In a (at_pc (live_views p) pc) <-> view_use p pc a.
Proof.
  unfold live_views,view_use. rewrite iteration_exact. split.
  - intros (s & R & _). eauto.
  - intros [s R]. destruct (simple_route _ _ _ _ R) as (t & H & N).
    exists t. split; [exact H|eapply route_bound; eassumption].
Qed.

Theorem demand_fixed p pc n a :
  nth_error p pc = Some n ->
  (In a (at_pc (live_views p) pc) <->
   In a (view_operands (action n)) \/
   (target (action n) <> Some a /\ exists q, In q (edges n) /\ In a (at_pc (live_views p) q))).
Proof.
  intro E. rewrite demand_exact. split.
  - intros [s R]. inversion R; subst; try congruence.
    + replace n0 with n in * by congruence. auto.
    + replace n0 with n in * by congruence. right. split; [assumption|].
      exists next. rewrite demand_exact. unfold view_use. eauto.
  - intros [U|[K [q [I H]]]].
    + exists [pc]. eauto using at_use.
    + apply demand_exact in H as [s R]. exists (pc::s). eauto using via_edge.
Qed.
