(* Only live depth survives a back edge. Concrete frames and handles always
   retain the actual fresh IDs, including when a depth is reused. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow.
Import ListNotations.
Open Scope nat_scope.

Fixpoint ranks (s : chain) : chain :=
  match s with
  | [] => []
  | (_,m)::t => (S (length t),m)::ranks t
  end.

Lemma ranks_length s : length (ranks s) = length s.
Proof. induction s as [|[u m] s IH]; cbn; congruence. Qed.
Lemma ranks_kind s : kind (ranks s) = kind s.
Proof. destruct s as [|[u m] s]; reflexivity. Qed.
Lemma ranks_twice s : ranks (ranks s) = ranks s.
Proof. induction s as [|[u m] s IH]; cbn; [|rewrite ranks_length, IH]; reflexivity. Qed.
Lemma ranks_tl s : tl (ranks s) = ranks (tl s).
Proof. destruct s as [|[u m] s]; reflexivity. Qed.

Theorem live_ranks s : map fst (ranks s) = rev (seq 1 (length s)).
Proof.
  induction s as [|[u m] s IH]; [reflexivity|].
  cbn [ranks map fst length]. rewrite IH, seq_S, rev_app_distr. reflexivity.
Qed.

Lemma rank_depth p : key (ranks p) = length p.
Proof. destruct p as [|[u m] p]; reflexivity. Qed.

(* Two simultaneously live paths in the same frame cannot collide. *)
Theorem distinct_live_loans s p q :
  tail_of p s -> tail_of q s -> key (ranks p) = key (ranks q) -> p = q.
Proof. rewrite !rank_depth. apply equal_length_tails. Qed.

(* Equal mode lists alone do not identify two arbitrary loans. Within
   one actual active chain a suffix of full length is the chain itself. *)
Lemma ranks_current p s :
  tail_of p s -> current (ranks p) (ranks s) = current p s.
Proof.
  intro T. unfold current. destruct (chain_eq p s) as [->|N].
  - destruct (chain_eq _ _); congruence.
  - destruct (chain_eq _ _) as [E|]; [|reflexivity].
    exfalso. apply N. apply (distinct_live_loans s); [exact T|now exists []|now rewrite E].
Qed.

Definition normalize f :=
  match f with
  | Points i p _ s => Points i (ranks p) (S (length s)) (ranks s)
  | _ => f
  end.
Definition compress (G : summary) : summary :=
  fun x => nodup fact_eq (map normalize (G x)).

Lemma normalize_twice f : normalize (normalize f) = normalize f.
Proof. destruct f; cbn; try rewrite !ranks_twice, ranks_length; reflexivity. Qed.
Lemma compressed G x f :
  In f (G x) -> In (normalize f) (compress G x).
Proof. unfold compress. rewrite nodup_In. apply in_map. Qed.

(* The concrete summary witnessing a state may include impossible
   combinations from earlier joins. Discard those whose leaf test changes.
   This filter is used only in the proof, never by the checker. *)
Definition agrees_leaf f :=
  match f with
  | Points _ p _ s => Bool.eqb (current (ranks p) (ranks s)) (current p s)
  | _ => true
  end.
Definition tracks (G A : summary) :=
  forall x f, In f (G x) -> agrees_leaf f = true /\ In (normalize f) (A x).
Definition rank_models D A w r :=
  exists G, models D G w r /\ tracks G A.

Lemma represent D G A w r :
  models D G w r ->
  (forall x f, In f (G x) -> In (normalize f) (A x)) ->
  rank_models D A w r.
Proof.
  intros [S C] Sub. exists (fun x => filter agrees_leaf (G x)). split.
  - split; [exact S|]. intro x. destruct (C x) as (f & I & R).
    exists f. split; [|exact R]. apply filter_In. split; [exact I|].
    destruct f as [| |i p n s]; [reflexivity|reflexivity|].
    cbn [agrees_leaf]. rewrite (ranks_current _ _ (proj1 (proj2 R))).
    apply Bool.eqb_reflx.
  - intros x f H. apply filter_In in H as [I K]. split; auto.
Qed.

Lemma represent_compress D G w r :
  models D G w r -> rank_models D (compress G) w r.
Proof. intro M. eapply represent; [exact M|apply compressed]. Qed.

Lemma represent_more D A B w r :
  includes A B -> rank_models D A w r -> rank_models D B w r.
Proof.
  intros Sub (G & M & T). exists G. split; [exact M|].
  intros x f I. destruct (T _ _ I); auto.
Qed.

(* A definite move state and a successful universal test on the larger
   set apply to every nonempty concrete subset. *)
Lemma uniform_state ts b :
  (exists f, In f ts) -> (forall f, In f ts -> present f = b) ->
  status ts = classify b (negb b).
Proof.
  intros [f I] A. unfold status. f_equal; apply eq_true_iff_eq;
    rewrite existsb_exists; split.
  - intros (g & J & E). now rewrite <- (A g J).
  - intro E. exists f. now rewrite (A _ I).
  - intros (g & J & E). now rewrite <- (A g J).
  - intro E. exists f. now rewrite (A _ I).
Qed.

Definition invariant_test (test : fact -> bool) :=
  forall f, agrees_leaf f = true -> test (normalize f) = test f.

Lemma back_allowed D G A w r x test :
  models D G w r -> tracks G A -> invariant_test test ->
  allowed (A x) test = true -> allowed (G x) test = true.
Proof.
  intros [_ C] T K. unfold allowed. rewrite !andb_true_iff, !forallb_forall.
  intros [R B]. split.
  - unfold all_init. rewrite (uniform_state _ true); [reflexivity| |].
    + destruct (C x) as (f & I & _). eauto.
    + intros f I. pose proof (init_present _ _ R (proj2 (T _ _ I))).
      now destruct f.
  - intros f I. destruct (T _ _ I) as [E J]. now rewrite <- (K _ E); apply B.
Qed.

Lemma back_moved D G A w r x :
  models D G w r -> tracks G A ->
  all_moved (A x) = true -> all_moved (G x) = true.
Proof.
  intros [_ C] T R. unfold all_moved. rewrite (uniform_state _ false); [reflexivity| |].
  - destruct (C x) as (f & I & _). eauto.
  - intros f I. pose proof (moved_empty _ _ R (proj2 (T _ _ I))).
    now destruct f.
Qed.

Lemma leaf_test i p n s :
  agrees_leaf (Points i p n s) = true ->
  current (ranks p) (ranks s) = current p s.
Proof. apply Bool.eqb_prop. Qed.

Ltac prove_invariant_test :=
  intros [| |i p n s] Leaf; try reflexivity;
  apply leaf_test in Leaf;
  cbn [normalize can_move can_copy on_ref];
  unfold readable, can_borrow, can_store, can_close;
  rewrite ?Leaf, ?ranks_kind;
  destruct p as [|[u b] p], s as [|[v a] s]; reflexivity.

Lemma adjust_ranks action source old :
  agrees_leaf old = true ->
  normalize (adjust action source old) =
  normalize (adjust action (normalize source) (normalize old)).
Proof.
  destruct source as [| |i p n s], old as [| |j q k t]; intro E;
    try (symmetry; apply normalize_twice).
  apply leaf_test in E. cbn [adjust normalize]. destruct (i =? j).
  - destruct action.
    + cbn [normalize ranks length]. now rewrite !ranks_twice, !ranks_length.
    + destruct q as [|[u m] q].
      * cbn [ranks normalize]. now rewrite ranks_tl, ranks_twice, ranks_length.
      * cbn [ranks] in E |- *. rewrite E. destruct (current ((u,m)::q) t); [reflexivity|].
        cbn [normalize ranks]. now rewrite ranks_tl, !ranks_twice, !ranks_length.
    + destruct q as [|[u m] q]; reflexivity.
    + reflexivity.
  - cbn [normalize]. now rewrite !ranks_twice, ranks_length.
Qed.

Lemma borrowed_ranks m f :
  normalize (borrowed m f) = normalize (borrowed m (normalize f)).
Proof.
  destruct f; cbn [normalize borrowed ranks length]; try reflexivity.
  now rewrite !ranks_length, !ranks_twice.
Qed.

Definition lifts (ts us : alternatives) :=
  forall f, In f ts -> exists h, In h us /\ normalize f = normalize h.
Definition lifts_all (G H : summary) := forall x, lifts (G x) (H x).

Lemma lifts_same ts : lifts ts ts.
Proof. intros f I. now exists f. Qed.
Lemma tracks_lifts G A : tracks G A -> lifts_all G A.
Proof.
  intros T x f I. exists (normalize f). split; [exact (proj2 (T _ _ I))|].
  symmetry. apply normalize_twice.
Qed.
Lemma lifts_override G H x ts us :
  lifts_all G H -> lifts ts us ->
  lifts_all (override G x ts) (override H x us).
Proof.
  intros L R y. unfold override. destruct (Nat.eq_dec y x); auto.
Qed.
Lemma lifts_borrow G A x m :
  tracks G A -> lifts (map (borrowed m) (G x)) (map (borrowed m) (A x)).
Proof.
  intros T f I. apply in_map_iff in I as (g & <- & J).
  exists (borrowed m (normalize g)). split; [apply in_map; exact (proj2 (T _ _ J))|].
  apply borrowed_ranks.
Qed.
Lemma lifts_update G A x action :
  tracks G A ->
  lifts_all (update_all G action (G x)) (update_all A action (A x)).
Proof.
  intros T y f I. unfold update_all in I. rewrite nodup_In, in_flat_map in I.
  destruct I as (src & J & K). apply in_map_iff in K as (old & <- & V).
  destruct (T _ _ V) as [E O]. exists (adjust action (normalize src) (normalize old)).
  split; [|now apply adjust_ranks]. unfold update_all. rewrite nodup_In, in_flat_map.
  exists (normalize src). split; [exact (proj2 (T _ _ J))|now apply in_map].
Qed.

Theorem transfer_ranks D G A w r c H :
  models D G w r -> tracks G A -> transfer A c = Some H ->
  exists B, transfer G c = Some B /\ lifts_all B H.
Proof.
  intros M T E. pose proof (tracks_lifts _ _ T) as L.
  destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [transfer] in E |- *; try discriminate;
    repeat match type of E with
    | context [if ?b then _ else _] =>
        let K := fresh "K" in destruct b eqn:K; [|discriminate]
    end;
    injection E as <-;
    repeat match goal with
    | K : _ && _ = true |- _ => apply andb_true_iff in K as [? ?]
    end;
    repeat match goal with
    | K : all_moved (A ?x) = true |- context [all_moved (G ?x)] =>
        rewrite (back_moved _ _ _ _ _ _ M T K)
    | K : allowed (A ?x) ?test = true |- context [allowed (G ?x) ?test] =>
        rewrite (back_allowed D G A w r x test M T ltac:(prove_invariant_test) K)
    end;
    eexists; (split; [reflexivity|]);
    repeat apply lifts_override; auto using lifts_same, lifts_borrow, lifts_update.
Qed.

Definition rank_transfer G c := option_map compress (transfer G c).
Definition rank_flow := analyze_with rank_transfer.

Theorem rank_transfer_sound D A w r c H :
  rank_models D A w r -> rank_transfer A c = Some H ->
  exists t v, run_command w r c = Some (t,v) /\ steps w t /\ rank_models D H t v.
Proof.
  intros (G & M & T) E. unfold rank_transfer in E.
  destruct (transfer A c) as [B|] eqn:C; [|discriminate]. injection E as <-.
  destruct (transfer_ranks _ _ _ _ _ _ _ M T C) as (F & R & L).
  destruct (transfer_sound _ _ _ _ _ _ M R) as (t & v & Run & S & V).
  exists t,v. split; [exact Run|]. split; [exact S|].
  eapply represent; [exact V|]. intros x f I.
  destruct (L _ _ I) as (h & J & K). rewrite K. now apply compressed.
Qed.

Lemma rank_number D A w r x :
  rank_models D A w r -> allowed (A x) number_only = true ->
  exists z, r x = Some (Number z) /\ i64 z.
Proof.
  intros (G & M & T) C. eapply number_case; [exact M|].
  exact (back_allowed _ _ _ _ _ _ number_only M T ltac:(prove_invariant_test) C).
Qed.

Theorem rank_flow_sound D p G H w r :
  rank_models D G w r -> rank_flow G p = Some H ->
  exists t v, run_flow w r p = Some (t,v) /\ steps w t /\ rank_models D H t v.
Proof.
  exact (analysis_sound rank_transfer (rank_models D) (rank_transfer_sound D)
    (rank_number D) (represent_more D) p G H w r).
Qed.
