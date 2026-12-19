(* A finite carrier for header facts. The solver checks actual entries
   against the bounds. Only the cardinality proof enumerates all shapes. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts.
Import ListNotations.
Open Scope nat_scope.

Record limits := Limits { width : nat; roots : nat; depth : nat }.
Definition entry := (local * fact)%type.
Definition table := list entry.
Definition entry_eq (a b : entry) : {a = b} + {a <> b}.
Proof. decide equality; auto using fact_eq, Nat.eq_dec. Defined.

Definition push_rank m (s : chain) := (S (length s),m)::s.
Fixpoint shapes d : list chain :=
  match d with
  | 0 => [[]]
  | S n => let prev := shapes n in
           [] :: (map (push_rank Shared) prev ++ map (push_rank Exclusive) prev)
  end.
Fixpoint shape_count d :=
  match d with 0 => 1 | S n => let k := shape_count n in S (k + k) end.

Lemma shapes_size d : length (shapes d) = shape_count d.
Proof.
  induction d; [reflexivity|]. cbn [shapes length shape_count].
  now rewrite length_app, !length_map, IHd.
Qed.
Lemma shapes_cover d s : length s <= d -> In (ranks s) (shapes d).
Proof.
  revert s. induction d as [|d IH]; intros [|[u m] s] L; try now left.
  - right. apply in_app_iff. cbn [ranks].
    replace (length s) with (length (ranks s)) by apply ranks_length.
    change ((S (length (ranks s)),m) :: ranks s) with (push_rank m (ranks s)).
    destruct m; [left|right]; apply in_map; apply IH; cbn in L; lia.
Qed.

Definition point_shape (a : root * (chain * chain)) :=
  let '(i,(p,s)) := a in Points i p (S (length s)) s.
Definition universe b : table :=
  let paths := shapes (depth b) in
  list_prod (seq 0 (width b))
    (Unavailable :: Integer :: map point_shape
      (list_prod (seq 0 (roots b)) (list_prod paths paths))).
Definition capacity b :=
  let k := shape_count (depth b) in width b * (2 + roots b * (k * k)).

Theorem finite_capacity b : length (universe b) = capacity b.
Proof.
  unfold universe, capacity, entry. rewrite length_prod. cbn [length].
  now rewrite length_map, !length_prod, !length_seq, shapes_size.
Qed.

Definition fits_entry b (a : entry) :=
  let '(x,f) := a in
  (x <? width b) &&
  match f with
  | Points i p _ s => (i <? roots b) && (length p <=? depth b) &&
                      (length s <=? depth b) &&
                      (if fact_eq f (normalize f) then true else false)
  | _ => true
  end.

Theorem fits_in_universe b t : forallb (fits_entry b) t = true -> incl t (universe b).
Proof.
  rewrite forallb_forall. intros F [x f] I. specialize (F _ I).
  unfold fits_entry in F. rewrite andb_true_iff, Nat.ltb_lt in F. destruct F as [W L].
  unfold universe. apply in_prod_iff. split; [apply in_seq; lia|].
  destruct f as [| |i p n s]; [now left|right; now left|right; right].
  rewrite !andb_true_iff, Nat.ltb_lt, !Nat.leb_le in L.
  destruct L as [[[R P] S] E]. destruct (fact_eq _ _) as [C|]; [|discriminate].
  rewrite C. apply in_map_iff. exists (i,(ranks p,ranks s)).
  split; [cbn [point_shape normalize]; now rewrite ranks_length|].
  rewrite !in_prod_iff, in_seq. repeat split; auto using shapes_cover; lia.
Qed.

Definition collect b (G : summary) : table :=
  flat_map (fun x => map (pair x) (G x)) (seq 0 (width b)).

(* Untracked locals can neither be used nor rebound. *)
Definition header b (h : table) : summary := fun x =>
  if x <? width b then map snd (filter (fun a => fst a =? x) h)
  else [Unavailable; Integer].

Lemma in_header b h x f :
  x < width b -> (In f (header b h x) <-> In (x,f) h).
Proof.
  intro W. unfold header. rewrite (proj2 (Nat.ltb_lt _ _) W), in_map_iff.
  split.
  - intros ([y g] & <- & I). apply filter_In in I as [I E].
    cbn in E. apply Nat.eqb_eq in E. now subst y.
  - intro I. exists (x,f). split; [reflexivity|]. apply filter_In.
    split; [exact I|apply Nat.eqb_refl].
Qed.

Lemma collect_header D b G h w r :
  rank_models D G w r -> incl (collect b G) h ->
  rank_models D (header b h) w r.
Proof.
  intros (F & [S C] & T) Sub.
  exists (fun x => if x <? width b then F x else [Unavailable]). split.
  - split; [exact S|]. intro x. destruct (x <? width b); [apply C|].
    exists Unavailable. split; [now left|exact I].
  - intros x f. destruct (x <? width b) eqn:W.
    + apply Nat.ltb_lt in W. intro I. destruct (T _ _ I) as [E J].
      split; [exact E|]. apply in_header; [exact W|]. apply Sub.
      unfold collect. apply in_flat_map. exists x. split; [apply in_seq; lia|].
      now apply in_map.
    + intros [<-|[]]. unfold header. rewrite W. split; [reflexivity|now left].
Qed.

Definition member (h : table) a := if in_dec entry_eq a h then true else false.
Definition subset (t h : table) := forallb (member h) t.
Definition union (l r : table) := nodup entry_eq (l ++ r).

Lemma subset_spec t h : subset t h = true <-> incl t h.
Proof.
  unfold subset, incl, member. rewrite forallb_forall. split; intros A a I;
    specialize (A _ I); destruct (in_dec _ _ _); congruence.
Qed.
Lemma fresh_entry t h :
  subset t h = false -> exists a, In a t /\ ~ In a h.
Proof.
  induction t as [|a t IH]; [discriminate|].
  unfold subset, member. cbn [forallb]. destruct (in_dec entry_eq a h) as [I|N].
  - intro E. destruct (IH E) as (b & J & K). exists b. split; [now right|exact K].
  - intro. exists a. split; [now left|exact N].
Qed.

Lemma in_union l r a : In a (union l r) <-> In a l \/ In a r.
Proof. unfold union. now rewrite nodup_In, in_app_iff. Qed.

Theorem strict_growth h t :
  NoDup h -> subset t h = false -> length h < length (union h t).
Proof.
  intros N X. destruct (fresh_entry _ _ X) as (a & I & K).
  change (length (a::h) <= length (union h t)). apply NoDup_incl_length.
  - now constructor.
  - intros b [<-|J]; apply in_union; auto.
Qed.

(* A pass checks a body from a candidate header. It may also synthesize
   endings. Only its output facts enter the fixed-point computation. *)
Section Solver.
Variable pass : summary -> option summary.

Definition back_edge b h :=
  option_map (collect b) (pass (header b h)).

Inductive solver_result :=
| Converged (h : table)
| Rejected
| OverLimit
| Exhausted.

Fixpoint iterate b fuel h :=
  match fuel with
  | 0 => Exhausted
  | S k =>
      match back_edge b h with
      | None => Rejected
      | Some t =>
          if forallb (fits_entry b) t then
            if subset t h then Converged h else iterate b k (union h t)
          else OverLimit
      end
  end.

Definition infer_with b (G : summary) :=
  let seed := nodup entry_eq (collect b G) in
  if forallb (fits_entry b) seed then iterate b (S (capacity b)) seed
  else OverLimit.

Lemma iterate_bounded b fuel h :
  NoDup h -> incl h (universe b) -> capacity b < length h + fuel ->
  iterate b fuel h <> Exhausted.
Proof.
  revert h. induction fuel as [|k IH]; intros h N Sub Room.
  - pose proof (NoDup_incl_length N Sub). rewrite finite_capacity in *. lia.
  - cbn [iterate]. destruct (back_edge b h) as [t|]; [|discriminate].
    destruct (forallb _ _) eqn:F; [|discriminate].
    destruct (subset t h) eqn:X; [discriminate|]. apply IH.
    + apply NoDup_nodup.
    + intros a I. apply in_union in I as [J|J]; [now apply Sub|].
      exact (fits_in_universe _ _ F a J).
    + pose proof (strict_growth _ _ N X). lia.
Qed.

Theorem infer_with_terminates b G : infer_with b G <> Exhausted.
Proof.
  unfold infer_with. destruct (forallb _ _) eqn:F; [|discriminate].
  apply iterate_bounded; [apply NoDup_nodup|now apply fits_in_universe|lia].
Qed.

(* Fixed point of H -> H union back_edge(H), up to set membership. *)
Definition closed_header b h :=
  exists B, pass (header b h) = Some B /\ incl (collect b B) h.

Lemma iterate_sound b fuel seed h :
  iterate b fuel seed = Converged h ->
  incl seed h /\ closed_header b h.
Proof.
  revert seed. induction fuel as [|k IH]; intro seed; cbn [iterate]; [discriminate|].
  unfold back_edge. destruct (pass _) as [B|] eqn:E; [|discriminate].
  cbn [option_map]. destruct (forallb _ _); [|discriminate].
  destruct (subset _ _) eqn:X.
  - intros C. injection C as ->. split; [apply incl_refl|].
    exists B. split; [exact E|now apply subset_spec].
  - intro C. destruct (IH _ C) as [I K]. split; [|exact K].
    intros a J. apply I. apply in_union. auto.
Qed.

Theorem infer_with_fixed b G h :
  infer_with b G = Converged h ->
  incl (collect b G) h /\ closed_header b h.
Proof.
  unfold infer_with. destruct (forallb _ _); [|discriminate]. intro E.
  destruct (iterate_sound _ _ _ _ E) as [I K]. split; [|exact K].
  intros a J. apply I. now apply nodup_In.
Qed.

End Solver.

Definition infer b G body := infer_with (fun A => rank_flow A body) b G.

Theorem infer_terminates b G body : infer b G body <> Exhausted.
Proof. apply infer_with_terminates. Qed.

Theorem infer_fixed b G body h :
  infer b G body = Converged h ->
  incl (collect b G) h /\ closed_header (fun A => rank_flow A body) b h.
Proof. apply infer_with_fixed. Qed.
