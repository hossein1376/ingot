(* At a boundary, forget dead temporaries and emit a sequence of
   (owner local, retained depth) operations. The ghost evaluator consults
   the actual ledger, never a static loan number or a merged summary. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops Liveness Backward.
Import ListNotations.
Open Scope nat_scope.

Definition shorten d (s : chain) := skipn (length s - d) s.

Lemma shorten_size d s : length (shorten d s) = Nat.min d (length s).
Proof. unfold shorten. rewrite length_skipn. lia. Qed.

Lemma shorten_preserves d s p :
  tail_of p s -> length p <= d -> tail_of p (shorten d s).
Proof.
  intros [l ->] H. unfold shorten. rewrite length_app, skipn_app.
  replace (length l + length p - d - length l) with 0 by lia.
  eexists. reflexivity.
Qed.

Lemma shorten_ranks d s : shorten d (ranks s) = ranks (shorten d s).
Proof.
  unfold shorten. rewrite ranks_length. generalize (length s - d).
  intros n. revert s. induction n as [|n IH]; intros [|[u m] s]; try reflexivity.
  apply IH.
Qed.

Definition end_to w k d :=
  match slots w k with
  | Some c => unwind k (Nat.pred (length (loans (ledger c))) - d) w
  | None => None
  end.

Lemma unwind_frame count w k a n s :
  frame w k a n s -> count <= length s ->
  exists t, unwind k count w = Some t /\ steps w t /\ frame t k a n (skipn count s).
Proof.
  revert w s. induction count as [|j IH]; intros w s F B.
  - exists w. split; [reflexivity|]. split; [constructor|exact F].
  - destruct s as [|[u m] s]; cbn [length] in B; [lia|].
    destruct (frame_end _ _ _ _ _ _ _ F) as (t & E & G & R).
    destruct (IH t s G ltac:(lia)) as (v & U & S & T).
    exists v. split; [cbn [unwind]; now rewrite E|].
    exact (conj (steps_compose _ _ _ R S) T).
Qed.

Theorem end_to_frame w k a n s d :
  frame w k a n s ->
  exists t, end_to w k d = Some t /\ steps w t /\ frame t k a n (shorten d s).
Proof.
  intro F. destruct (content _ _ _ _ _ F) as (z & _ & K).
  unfold end_to, shorten. rewrite K. cbn [ledger cell_at loans canonical].
  pose proof (f_equal (@length _) (decode_nodes a s)) as L.
  rewrite length_map, length_app in L. cbn [length] in L.
  replace (Nat.pred (length (nodes a s))) with (length s) by lia.
  apply unwind_frame; [exact F|lia].
Qed.

(* Masking changes the checker only. A dead owner remains an obligation
   and can still serve as the anchor for a loan ending. *)
Definition retire_temp f :=
  match f with Points _ [] _ _ => f | _ => Unavailable end.
Definition mask_dead live (A : summary) : summary := fun x =>
  if in_dec Nat.eq_dec x live then A x else nodup fact_eq (map retire_temp (A x)).

Definition retained live (A : summary) :=
  forall x i p n s, In (Points i p n s) (A x) -> In x live \/ p = [].

Lemma mask_retained live A : retained live (mask_dead live A).
Proof.
  intros x i p n s. unfold mask_dead. destruct (in_dec _ _ _); [auto|].
  rewrite nodup_In, in_map_iff. intros ([| |j [|h q] b t] & E & _);
    try discriminate. injection E. auto.
Qed.

Lemma mask_sound D A w r live :
  rank_models D A w r -> rank_models D (mask_dead live A) w r.
Proof.
  intros (G & [S M] & T). apply represent with (G:=mask_dead live G).
  - split; [exact S|]. intro x. unfold mask_dead.
    destruct (in_dec _ _ _); [apply M|].
    destruct (M x) as (f & X & V). exists (retire_temp f).
    split; [rewrite nodup_In; now apply in_map|].
    destruct f as [| |i [|h p] b s]; try exact V; exact I.
  - intros x f. unfold mask_dead. destruct (in_dec _ _ _).
    + intro I. exact (proj2 (T _ _ I)).
    + rewrite !nodup_In. intro I. apply in_map_iff in I as (g & <- & J).
      replace (normalize (retire_temp g)) with (retire_temp (normalize g))
        by (destruct g as [| |i [|[h a] p] b s]; reflexivity).
      apply in_map. exact (proj2 (T _ _ J)).
Qed.

(* The actual fresh counter survives the pop. The abstract next rank
   is recomputed from the shortened active chain. *)
Definition cut (ranked : bool) i d f :=
  match f with
  | Points j p n s =>
      if i =? j then
        let t := shorten d s in Points j p (if ranked then S (length t) else n) t
      else f
  | _ => f
  end.
Definition reduce_at ranked i d (A : summary) : summary :=
  fun x => nodup fact_eq (map (cut ranked i d) (A x)).

Lemma cut_normalize i d f :
  normalize (cut false i d f) = cut true i d (normalize f).
Proof.
  destruct f as [| |j p n s]; try reflexivity.
  cbn [cut normalize]. destruct (i =? j); [|reflexivity].
  cbn [normalize]. now rewrite shorten_ranks, ranks_length.
Qed.

Lemma reduced_retained live A i d :
  retained live A -> retained live (reduce_at true i d A).
Proof.
  intros R x j q n s. unfold reduce_at. rewrite nodup_In, in_map_iff.
  intros ([| |k p m t] & E & I); try discriminate.
  specialize (R _ _ _ _ _ I). cbn [cut] in E.
  destruct (i =? k); injection E as _ -> _ _; auto.
Qed.

Lemma reduction_bound live A i x p n s :
  retained live A -> In (Points i p n s) (A x) -> length p <= keep_depth A live i.
Proof.
  intros R I. destruct (R _ _ _ _ _ I) as [X| ->]; [eapply needed_depth; eauto|apply Nat.le_0_l].
Qed.

Lemma end_transport D w t i n s d j p b q v :
  frame w (slot D i) (addr D i) n s ->
  end_to w (slot D i) d = Some t -> frame t (slot D i) (addr D i) n (shorten d s) ->
  realizes D w (Points j p b q) v ->
  (i = j -> length p <= d) ->
  realizes D t (cut false i d (Points j p b q)) v.
Proof.
  intros F E New (V & Tail & B) Bound. cbn [cut]. destruct (i =? j) eqn:J.
  - apply Nat.eqb_eq in J. subst j.
    destruct (unique_profile _ _ _ _ _ _ _ F B) as [<- <-].
    split; [exact V|]. split; [now apply shorten_preserves; auto|exact New].
  - apply Nat.eqb_neq in J.
    assert (N : slot D j <> slot D i) by (intro Q; apply J; apply (distinct D); auto).
    unfold end_to in E. destruct (slots w _) eqn:K; [|discriminate].
    split; [exact V|]. split; [exact Tail|]. destruct B as [_ A [z [Z C]]].
    constructor; [exact (frame_safe _ _ _ _ _ New)|exact A|].
    exists z. now rewrite (unwind_others _ _ _ _ _ E N).
Qed.

Definition owner_of i f :=
  match f with Points j [] _ _ => i =? j | _ => false end.
Definition anchor (ts : alternatives) :=
  match ts with
  | Points i [] _ _ :: _ => if allowed ts (owner_of i) then Some i else None
  | _ => None
  end.
Definition run_end w (r : registers) x d :=
  match r x with Some (Handle k _ 0) => end_to w k d | _ => None end.

Lemma anchor_frame D A w r x i :
  rank_models D A w r -> anchor (A x) = Some i ->
  exists n s, r x = Some (Handle (slot D i) (addr D i) 0) /\
              frame w (slot D i) (addr D i) n s.
Proof.
  intros (G & M & T) C.
  assert (H : allowed (A x) (owner_of i) = true).
  { unfold anchor in C. destruct (A x) as [|[| |j [|h p] n s] ts]; try discriminate.
    destruct (allowed _ _) eqn:B; [now injection C as <-|discriminate]. }
  assert (K : invariant_test (owner_of i)).
  { intros [| |j [|[u m] p] n s] _; reflexivity. }
  destruct (get_case _ _ _ _ _ _ M (back_allowed _ _ _ _ _ _ _ M T K H))
    as ([| |j [|h p] n s] & _ & V & E); try discriminate.
  cbn [owner_of] in E. apply Nat.eqb_eq in E. subst j.
  exists n,s. exact (conj (proj1 V) (proj2 (proj2 V))).
Qed.

Theorem end_sound D live A w r x i :
  rank_models D A w r -> retained live A -> anchor (A x) = Some i ->
  let d := keep_depth A live i in
  exists t, run_end w r x d = Some t /\ steps w t /\
            rank_models D (reduce_at true i d A) t r.
Proof.
  intros M R C d. destruct (anchor_frame _ _ _ _ _ _ M C) as (n & s & X & F).
  destruct (end_to_frame _ _ _ _ _ d F) as (t & E & S & New).
  exists t. split; [unfold run_end; now rewrite X|]. split; [exact S|].
  destruct M as (G & [_ B] & T). apply represent with (G:=reduce_at false i d G).
  - split; [exact (frame_safe _ _ _ _ _ New)|]. intro y.
    destruct (B y) as (f & I & V). exists (cut false i d f).
    split; [unfold reduce_at; rewrite nodup_In; now apply in_map|].
    destruct f as [| |j p b q]; [exact V|exact V|].
    eapply end_transport; [exact F|exact E|exact New|exact V|]. intro J. subst j.
    pose proof (reduction_bound _ _ _ _ _ _ _ R (proj2 (T _ _ I))) as L.
    now rewrite ranks_length in L.
  - intros y f. unfold reduce_at. rewrite !nodup_In. intro I.
    apply in_map_iff in I as (g & <- & J). rewrite cut_normalize.
    apply in_map. exact (proj2 (T _ _ J)).
Qed.

(* Only emit an operation for a definite owner with a possibly dead
   suffix. A missing or ambiguous owner conservatively leaves loans open. *)
Definition deeper d f :=
  match f with Points _ _ _ s => d <? length s | _ => false end.
Definition choose_end (A : summary) live x :=
  match anchor (A x) with
  | None => None
  | Some i =>
      let d := keep_depth A live i in
      if existsb (deeper d) (A x) then Some (i,d) else None
  end.

Definition endings := list (local * nat).
Fixpoint sweep xs live (A : summary) : endings * summary :=
  match xs with
  | [] => ([],A)
  | x::rest =>
      match choose_end A live x with
      | None => sweep rest live A
      | Some (i,d) =>
          let '(ops,B) := sweep rest live (reduce_at true i d A) in
          ((x,d)::ops,B)
      end
  end.
Definition prepare width live A := sweep (seq 0 width) live (mask_dead live A).

Fixpoint run_ends w r (ops : endings) :=
  match ops with
  | [] => Some w
  | (x,d)::rest =>
      match run_end w r x d with
      | Some t => run_ends t r rest
      | None => None
      end
  end.

Lemma sweep_sound D live xs A w r ops B :
  rank_models D A w r -> retained live A -> sweep xs live A = (ops,B) ->
  exists t, run_ends w r ops = Some t /\ steps w t /\ rank_models D B t r.
Proof.
  revert A w ops. induction xs as [|x xs IH]; intros A w ops M R E.
  - injection E as <- <-. exists w. split; [reflexivity|]. split; [constructor|exact M].
  - cbn [sweep] in E. unfold choose_end in E.
    destruct (anchor _) as [i|] eqn:C; [|exact (IH _ _ _ M R E)].
    destruct (existsb _ _); [|exact (IH _ _ _ M R E)].
    destruct (sweep _ _ _) as [rest H] eqn:K. injection E as <- <-.
    destruct (end_sound _ _ _ _ _ _ _ M R C) as (t & X & S & V).
    destruct (IH _ _ _ V (reduced_retained _ _ _ _ R) K) as (v & U & P & N).
    exists v. split; [cbn [run_ends]; now rewrite X|].
    exact (conj (steps_compose _ _ _ S P) N).
Qed.

Theorem endings_sound D width live A w r ops B :
  rank_models D A w r -> prepare width live A = (ops,B) ->
  exists t, run_ends w r ops = Some t /\ steps w t /\ rank_models D B t r.
Proof.
  intros M E. exact (sweep_sound _ _ _ _ _ _ _ _
    (mask_sound _ _ _ _ live M) (mask_retained _ _) E).
Qed.

(* The static set of possible holder paths survives exactly, including
   the full ancestry of every live reborrow and all owner obligations. *)
Definition holder (A : summary) x i p :=
  exists n s, In (Points i p n s) (A x).

Lemma cut_holder A i d x j p :
  holder (reduce_at true i d A) x j p <-> holder A x j p.
Proof.
  unfold holder, reduce_at. split.
  - intros (n & s & I). rewrite nodup_In, in_map_iff in I.
    destruct I as ([| |k q b t] & E & H); try discriminate.
    cbn [cut] in E. destruct (i =? k); injection E as -> -> _ _; eauto.
  - intros (n & s & I). pose proof (in_map (cut true i d) _ _ I) as H.
    cbn [cut] in H. destruct (i =? j); do 2 eexists; rewrite nodup_In; exact H.
Qed.

Lemma sweep_holder live xs A ops B x i p :
  sweep xs live A = (ops,B) -> (holder B x i p <-> holder A x i p).
Proof.
  revert A ops. induction xs as [|y xs IH]; intros A ops E; cbn [sweep] in E.
  - now injection E as _ <-.
  - destruct (choose_end _ _ _) as [[j d]|]; [|exact (IH _ _ E)].
    destruct (sweep _ _ _) as [rest H] eqn:K. injection E as _ <-.
    rewrite (IH _ _ K). apply cut_holder.
Qed.

Theorem endings_preserve_holders width live A ops B x i p :
  prepare width live A = (ops,B) ->
  (holder B x i p <-> holder A x i p /\ (In x live \/ p = [])).
Proof.
  intro E. unfold prepare in E. rewrite (sweep_holder _ _ _ _ _ _ _ _ E).
  unfold holder, mask_dead. destruct (in_dec _ _ _) as [X|X]; [tauto|].
  split.
  - intros (n & s & I). rewrite nodup_In, in_map_iff in I.
    destruct I as ([| |j [|h q] b t] & K & J); try discriminate.
    injection K as -> <- _ _. eauto.
  - intros [(n & s & I) [H| ->]]; [contradiction|].
    exists n,s. rewrite nodup_In. apply in_map_iff.
    exists (Points i [] n s). auto.
Qed.

Lemma origin_holder A x o :
  In o (origin_set A x) <->
  exists i p, holder A x i p /\ In o (map (fun u => (i,u)) (map fst p)).
Proof.
  unfold origin_set, holder. rewrite in_flat_map. split.
  - intros ([| |i p n s] & I & O); try contradiction.
    exists i,p. split; [eauto|exact O].
  - intros (i & p & (n & s & I) & O). exists (Points i p n s). auto.
Qed.

Theorem endings_preserve_origins width live A ops B x o :
  prepare width live A = (ops,B) ->
  (In o (origin_set B x) <-> In x live /\ In o (origin_set A x)).
Proof.
  intro E. rewrite !origin_holder. split.
  - intros (i & p & H & O). apply (endings_preserve_holders _ _ _ _ _ _ _ _ E) in H.
    destruct H as [H [X| ->]]; [|contradiction]. split; [exact X|now exists i,p].
  - intros [X (i & p & H & O)]. exists i,p. split; [|exact O].
    rewrite (endings_preserve_holders _ _ _ _ _ _ _ _ E). auto.
Qed.

Corollary back_edge_origins width p out A ops B x o :
  prepare width (live_header p out) A = (ops,B) ->
  (In o (origin_set B x) <-> loop_use p out x /\ In o (origin_set A x)).
Proof.
  intro E. rewrite (endings_preserve_origins _ _ _ _ _ _ _ E), header_exact. reflexivity.
Qed.

(* At an interior point, the current value can also be needed only
   after crossing the back edge without a definition on the way. *)
Corollary body_suffix_origins width suffix p out A ops B x o :
  prepare width (before_flow suffix (live_header p out)) A = (ops,B) ->
  (In o (origin_set B x) <->
     (reads x suffix \/ (passes x suffix /\ loop_use p out x)) /\
     In o (origin_set A x)).
Proof.
  intro E. rewrite (endings_preserve_origins _ _ _ _ _ _ _ E), before_exact, header_exact.
  reflexivity.
Qed.
