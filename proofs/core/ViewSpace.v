(* Finite support comes from definitions, not the number of runtime
   tags. A local occurs at most once per alternative. The only new
   counts are one, the list length, and syntactic slice lengths. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward ViewWorklist.
Import ListNotations.
Open Scope nat_scope.

Definition defined_name n :=
  match target (action n) with Some d => d | None => 0 end.
Definition defined_count n :=
  match action n with SliceView _ _ _ i j => Z.to_nat (j-i) | _ => 0 end.
Definition counts len p := 1 :: len :: map defined_count p.

Definition bounded_rows len p es :=
  NoDup (map name es) /\ incl (map name es) (map defined_name p) /\
  incl (map span es) (counts len p).

Lemma prune_bound len p es keep :
  bounded_rows len p es -> bounded_rows len p (prune keep es).
Proof.
  intros (N & Names & Lengths). split.
  - assert (E : map name (prune keep es) = filter keep (map name es)).
    { clear N Names Lengths. unfold prune. induction es as [|e es IH]; [reflexivity|].
      cbn. destruct (keep (name e)); cbn; now rewrite IH. }
    rewrite E. now apply NoDup_filter.
  - split; intros a H; apply in_map_iff in H as (e & <- & I);
      apply filter_In in I as [I _].
    + apply Names. now apply in_map.
    + apply Lengths. now apply in_map.
Qed.

Lemma install_bound len p st bit d src m count :
  bounded_rows len p (rows st) ->
  In d (map defined_name p) -> In count (counts len p) ->
  bounded_rows len p (rows (install st bit d src m count)).
Proof.
  intros B D L. destruct (prune_bound _ _ _ (other_name d src) B) as (N & Names & Lengths).
  unfold bounded_rows. cbn [install rows map name span]. split.
  - constructor; [|exact N]. rewrite prune_member. unfold other_name. rewrite Nat.eqb_refl.
    intuition discriminate.
  - split; [now apply incl_cons|now apply incl_cons].
Qed.

Lemma available_count len p st a e :
  bounded_rows len p (rows st) -> available st a = Some e -> In (span e) (counts len p).
Proof.
  intros [_ [_ Width]] E. apply Width. apply in_map. unfold available in E.
  destruct (rows st) as [|d es]; [discriminate|].
  destruct (name d =? a); [injection E as <-; now left|].
  right. exact (proj1 (find_some _ _ E)).
Qed.

Lemma transfer_bound len p n st t :
  In n p -> bounded_rows len p (rows st) -> view_transfer len st (action n) = Some t ->
  bounded_rows len p (rows t).
Proof.
  intros I B.
  pose proof (in_map defined_name p n I) as D.
  assert (L : In (defined_count n) (counts len p)) by (right; right; now apply in_map).
  unfold defined_name in D. unfold defined_count in L.
  destruct (action n) as [d m|d a m i j|d a|d a|a i|a i|i|]; cbn [view_transfer target] in *.
  - destruct (_ && _); [|discriminate]. intro E. injection E as <-.
    apply install_bound; [exact B|exact D|].
    unfold view_length. destruct (subscript m); [now left|right; now left].
  - destruct (available _ _); [|discriminate]. destruct (slice_ok _ _ _ _); [|discriminate].
    intro E. injection E as <-. now apply install_bound.
  - destruct (available _ _) eqn:J; [|discriminate]. destruct (sharedb _); [|discriminate].
    intro E. injection E as <-.
    apply install_bound; [exact B|exact D|eapply available_count; eassumption].
  - destruct (available _ _) eqn:J; [|discriminate].
    intro E. injection E as <-.
    apply install_bound; [exact B|exact D|eapply available_count; eassumption].
  - destruct (source_ok _ _ _ _); congruence.
  - destruct (source_ok _ _ _ _); congruence.
  - destruct (_ && _); congruence.
  - congruence.
Qed.

Definition view_point := (nat * view_state)%type.
Definition first_point : view_point := (0,blank_views).
Definition expand_view len (p : graph) D (point : view_point) : option (list view_point) :=
  let '(pc,st) := point in
  match nth_error p pc with
  | Some n =>
      match forward_node len st (at_pc D pc) (action n) with
      | Some t => Some (map (fun q => (q,t)) (edges n))
      | None => None
      end
  | None => None
  end.

Definition labels p := 0 :: flat_map edges p.

Theorem discovered_bound len p D point :
  discovered_point (expand_view len p D) first_point point ->
  In (fst point) (labels p) /\ bounded_rows len p (rows (snd point)).
Proof.
  intro R. induction R as [|[pc st] ys y R IH E Y].
  - split; [now left|]. split; [constructor|]. split; intros a [].
  - unfold expand_view in E. destruct (nth_error p pc) as [n|] eqn:N; [|discriminate].
    destruct (forward_node _ _ _ _) as [t|] eqn:F; [|discriminate].
    injection E as <-. apply in_map_iff in Y as (q & <- & Q).
    apply nth_error_In in N. split.
    + right. apply in_flat_map. exists n. auto.
    + unfold forward_node in F. exact (transfer_bound len p n (restrict_views (at_pc D pc) st) t N
        (prune_bound _ _ _ (live_name (at_pc D pc)) (proj2 IH)) F).
Qed.

(* Enumeration is proof-only. The evaluator uses the product of small
   factors below, stopping when there are no unexplored alternatives. *)
Fixpoint prefixes {X} (alphabet : list X) n : list (list X) :=
  match n with
  | 0 => [[]]
  | S k => [] :: map (fun p => fst p :: snd p) (list_prod alphabet (prefixes alphabet k))
  end.

Lemma prefixes_cover {X} (alphabet xs : list X) n :
  incl xs alphabet -> length xs <= n -> In xs (prefixes alphabet n).
Proof.
  revert xs. induction n as [|n IH]; intros [|x xs] I L; [now left|cbn in L; lia|now left|].
  right. apply in_map_iff. exists (x,xs). split; [reflexivity|].
  apply in_prod_iff. split; [apply I; now left|]. apply IH.
  - intros y Y. apply I. now right.
  - cbn in L. lia.
Qed.

Lemma prefixes_bound {X} (alphabet : list X) n :
  1 <= length (prefixes alphabet n) <= product (repeat (S (length alphabet)) n).
Proof.
  induction n as [|n IH]; [split; reflexivity|].
  cbn [prefixes length repeat]. rewrite length_map,length_prod.
  unfold product in *. cbn [fold_right]. nia.
Qed.

Definition row_choices len p :=
  map (fun t => Row (fst t) (fst (snd t)) (snd (snd t)))
    (list_prod (map defined_name p) (list_prod [Shared;Exclusive] (counts len p))).

Lemma choices_size len p : length (row_choices len p) = length p * (2 * S (S (length p))).
Proof.
  unfold row_choices,counts. rewrite length_map,!length_prod, length_map.
  cbn [length]. now rewrite length_map.
Qed.

Definition view_universe len p :=
  list_prod (labels p)
    (map (fun t => Views (fst t) (snd t))
         (list_prod [false;true] (prefixes (row_choices len p) (length p)))).

Theorem covers_point len p D point :
  discovered_point (expand_view len p D) first_point point -> In point (view_universe len p).
Proof.
  intro R. destruct point as [pc [bit es]].
  destruct (discovered_bound _ _ _ _ R) as (I & N & Names & Width).
  cbn [fst snd rows] in *. unfold view_universe. apply in_prod_iff. split; [exact I|].
  apply in_map_iff. exists (bit,es). split; [reflexivity|]. apply in_prod_iff.
  split; [destruct bit; cbn; auto|]. apply prefixes_cover.
  - intros e E. unfold row_choices. apply in_map_iff. exists (name e,(permission e,span e)).
    split; [now destruct e|]. rewrite !in_prod_iff. split; [apply Names; now apply in_map|].
    split; [destruct (permission e); cbn; auto|apply Width; now apply in_map].
  - pose proof (NoDup_incl_length N Names) as K. now rewrite !length_map in K.
Qed.

Definition view_factors p :=
  S (length (labels p)) :: 2 :: repeat (S (length p * (2 * S (S (length p))))) (length p).

Theorem room_for_closure len p : length (view_universe len p) < product (view_factors p).
Proof.
  unfold view_universe,view_factors. rewrite length_prod,length_map,length_prod.
  rewrite <- (choices_size len p). pose proof (prefixes_bound (row_choices len p) (length p)).
  unfold product in *. cbn [fold_right length]. nia.
Qed.
