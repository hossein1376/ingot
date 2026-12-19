(* One alternative at a program point. Order bindings newest first.
   An exclusive row has no descendant in its suffix. Shared rows need
   no relative ordering. Neither tags nor path lengths enter the key. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths.
Import ListNotations.
Open Scope nat_scope.

Record view_row := Row { name : local; permission : mode; span : nat }.
Record view_state := Views { shared_tree : bool; rows : list view_row }.
Definition blank_views := Views true [].

Definition names_loan b (r : bindings) a x :=
  exists h, r a = Some h /\ held b h x.
Definition denotes_row b r e x :=
  names_loan b r (name e) x /\ access (region x) = permission e /\
  slot_count (projection_at b (tag x)) = span e.

Inductive ordered_rows b r : list view_row -> Prop :=
| rows_nil : ordered_rows b r []
| rows_cons e tail x :
    denotes_row b r e x -> ordered_rows b r tail ->
    (permission e = Exclusive -> forall f y, In f tail ->
      names_loan b r (name f) y -> ~ In (tag x) (ancestors y)) ->
    ordered_rows b r (e::tail).

Definition shared_book b :=
  forall x, In x (loans (self_book b)) -> tag x <> 0 -> access (region x) = Shared.

Record describes_views b r st : Prop := {
  ordered : ordered_rows b r (rows st);
  represented : forall a h, r a = Some h -> In a (map name (rows st));
  sharing : shared_tree st = true -> shared_book b
}.

Lemma describe_empty id : describes_views (new_receiver id) no_views blank_views.
Proof.
  constructor; [constructor|intros; discriminate|].
  intros _ x [<-|[]] N. now exfalso.
Qed.

Lemma named_unique {A} (l : vector A) b r a x y :
  tree_ok l b -> names_loan b r a x -> names_loan b r a y -> x = y.
Proof.
  intros T (h & E & X) (k & F & Y). replace k with h in Y by congruence.
  exact (held_unique _ _ _ _ _ T X Y).
Qed.

Lemma row_witness b r es e :
  ordered_rows b r es -> In e es -> exists x, denotes_row b r e x.
Proof.
  intro R. induction R as [|d tail x H T IH K]; [contradiction|].
  intros [<-|I]; eauto.
Qed.

Definition prune (keep : local -> bool) es := filter (fun e => keep (name e)) es.
Lemma prune_member keep es a :
  In a (map name (prune keep es)) <-> In a (map name es) /\ keep a = true.
Proof.
  unfold prune. rewrite !in_map_iff. split.
  - intros (e & <- & H). apply filter_In in H as [I K]. split; [exists e; auto|exact K].
  - intros [(e & <- & I) K]. exists e. rewrite filter_In. auto.
Qed.

(* Restriction and rebinding preserve order for the surviving names.
   Nothing is required of a removed binding, even if its loan survives. *)
Lemma prune_order {A} (l : vector A) b r es c s keep :
  tree_ok l c -> ordered_rows b r es ->
  (forall a x, keep a = true -> names_loan b r a x ->
    names_loan c s a x /\ projection_at c (tag x) = projection_at b (tag x)) ->
  ordered_rows c s (prune keep es).
Proof.
  intros V H Frame. induction H as [|e tail x (X & M & W) T IH K]; [constructor|].
  unfold prune in *. cbn [filter]. destruct (keep (name e)) eqn:J; [|exact IH].
  destruct (Frame _ _ J X) as [Y P]. apply (rows_cons _ _ _ _ x).
  - unfold denotes_row. now rewrite P.
  - exact IH.
  - intros B f y I F. apply filter_In in I as [I L].
    destruct (row_witness _ _ _ _ T I) as (z & Z & _).
    rewrite (named_unique _ _ _ _ _ _ V F (proj1 (Frame _ _ L Z))).
    exact (K B f z I Z).
Qed.

Definition live_name live a := if in_dec Nat.eq_dec a live then true else false.
Definition restrict_views live st :=
  Views (shared_tree st) (prune (live_name live) (rows st)).
Lemma live_name_spec live a : live_name live a = true <-> In a live.
Proof. unfold live_name. destruct (in_dec _ _ _); intuition discriminate. Qed.

Lemma restrict_sound {A} (l : vector A) b r st live c :
  tree_ok l c -> describes_views b r st -> trimmed b r live c ->
  describes_views c (forget_dead r live) (restrict_views live st).
Proof.
  intros V [O Cover Share] T. constructor; cbn [restrict_views rows shared_tree].
  - apply (prune_order l b r); [exact V|exact O|].
    intros a x K (h & E & X). apply live_name_spec in K.
    destruct (live_alias T _ _ _ K E X) as (R & Y & W).
    split; [exists h; auto|exact W].
  - intros a h E. apply forget_exact in E as [I E].
    rewrite prune_member, live_name_spec. split; [eauto|exact I].
  - intros B x X. apply Share; [exact B|exact (proj1 (proj1 (remaining_tags _ _ _ _ T x) X))].
Qed.

(* After automatic cleanup every busy tag is protected by a bound
   descendant, even when the intermediate bindings were forgotten. *)
Definition covered_tree b (r : bindings) :=
  (forall u, busy (self_book b) u = true ->
    exists a y, names_loan b r a y /\ In u (ancestors y)) /\
  ((forall a, r a = None) -> idle_receiver b = true).

Lemma cleanup_covers {A} (l : vector A) b r live c :
  ready l b r -> trimmed b r live c -> covered_tree c (forget_dead r live).
Proof.
  intros V T. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  split.
  - intros u H. apply (busy_exact T _ B) in H as (y & Y & I & D).
    apply root_exact in I as (a & h & J & E & K).
    destruct (all_tracked _ _ _ V _ _ E) as (x & Id & N & _).
    assert (X : held b h y) by (unfold held; intuition congruence).
    destruct (live_alias T _ _ _ J E X) as (F & G & _).
    exists a,y. split; [exists h; auto|exact D].
  - intro H. apply (owner_available T (all_tracked _ _ _ V)).
    intros a I. specialize (H a). unfold forget_dead in H. destruct (in_dec _ _ _); tauto.
Qed.

(* Only the first position permits exclusive access. A shared
   binding can be used from any position. *)
Definition available st a :=
  match rows st with
  | [] => None
  | e::tail => if name e =? a then Some e else
      find (fun f => (name f =? a) && sharedb (permission f)) tail
  end.

Definition accessible b (r : bindings) a e :=
  exists h q, r a = Some h /\ resolve b h = Some (permission e,q) /\ slot_count q = span e.

Theorem available_sound {A} (l : vector A) b r st a e :
  tree_ok l b -> describes_views b r st -> covered_tree b r ->
  available st a = Some e -> accessible b r a e.
Proof.
  intros V [O Cover _] [Busy _]. pose proof (book_ok _ _ V) as B.
  unfold available. destruct (rows st) as [|d tail]; [discriminate|].
  inversion O as [|? ? x ((h & E & X) & M & W) T K]; subst.
  destruct (name d =? a) eqn:I.
  - apply Nat.eqb_eq in I. subst a. intro R. injection R as <-.
    exists h,(projection_at b (tag x)). split; [exact E|]. split; [|exact W].
    rewrite (held_resolve _ _ _ B X), M. destruct (permission d) eqn:P; [reflexivity|].
    destruct (busy _ _) eqn:D; [|reflexivity].
    destruct (Busy _ D) as (g & y & Y & A1).
    destruct Y as (k & F & Y). specialize (Cover _ _ F). cbn [map In] in Cover.
    exfalso. destruct Cover as [<-|C].
    + replace k with h in Y by congruence. rewrite (held_unique _ _ _ _ _ V Y X) in A1.
      pose proof (older _ _ _ B x _ (proj1 (proj2 (proj2 X))) A1). lia.
    + apply in_map_iff in C as (f & <- & L).
      eapply (K eq_refl f y L); [exists k; eauto|exact A1].
  - intro R. apply find_some in R as [L H]. rewrite andb_true_iff, Nat.eqb_eq in H.
    destruct H as [<- S].
    destruct (row_witness _ _ _ _ T L) as (y & (k & F & Y) & G & Z).
    exists k,(projection_at b (tag y)). split; [exact F|]. split; [|exact Z].
    now rewrite (held_resolve _ _ _ B Y), G, S.
Qed.

Definition no_rows st := match rows st with [] => true | _ => false end.
Lemma empty_idle b r st :
  describes_views b r st -> covered_tree b r -> no_rows st = true -> idle_receiver b = true.
Proof.
  intros [_ C _] [_ H] N. apply H. intro a. destruct (r a) as [h|] eqn:E; [|reflexivity].
  specialize (C _ _ E). unfold no_rows in N. destruct (rows st); [contradiction|discriminate].
Qed.
