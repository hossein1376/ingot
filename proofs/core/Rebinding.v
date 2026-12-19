(* Reuse a symbolic root only when no tracked alternative mentions
   it. The layout is a proof witness and can change on every success. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver.
Import ListNotations.
Open Scope nat_scope.

Definition exchange (a b k : nat) :=
  if Nat.eq_dec k a then b else if Nat.eq_dec k b then a else k.

Lemma exchange_twice a b k : exchange a b (exchange a b k) = k.
Proof.
  unfold exchange. repeat destruct (Nat.eq_dec _ _); congruence.
Qed.

Definition rebound (D : layout) (i k : nat) (a : Z) : layout.
Proof.
  refine (Layout (fun j => exchange (slot D i) k (slot D j))
                 (fun j => if Nat.eq_dec j i then a else addr D j) _).
  intros x y E. apply (distinct D). apply (f_equal (exchange (slot D i) k)) in E.
  now rewrite !exchange_twice in E.
Defined.

Lemma rebound_here D i k a :
  slot (rebound D i k a) i = k /\ addr (rebound D i k a) i = a.
Proof.
  cbn [slot addr rebound]. unfold exchange. split; repeat destruct (Nat.eq_dec _ _); congruence.
Qed.

Lemma existing_frame D i w t a j p n s v :
  safe t -> (forall k, k <> fresh w -> slots t k = slots w k) ->
  i <> j -> realizes D w (Points j p n s) v ->
  realizes (rebound D i (fresh w) a) t (Points j p n s) v.
Proof.
  intros Safe Old N (V & Tail & [S A [z [Z K]]]).
  assert (J : slot D j <> slot D i) by (intro E; apply N; symmetry; now apply (distinct D)).
  assert (F : slot D j <> fresh w) by (pose proof (proj1 (proj1 S _ _ K)); lia).
  cbn [realizes rebound slot addr]. unfold exchange.
  destruct (Nat.eq_dec (slot D j) (slot D i)); [contradiction|].
  destruct (Nat.eq_dec (slot D j) (fresh w)); [contradiction|].
  destruct (Nat.eq_dec j i); [congruence|].
  split; [exact V|]. split; [exact Tail|]. constructor; [exact Safe|exact A|].
  exists z. now rewrite (Old _ F).
Qed.

Definition unused b (A : summary) i :=
  forallb (fun f => match f with Points j _ _ _ => negb (i =? j) | _ => true end)
          (flat_map A (seq 0 (width b))).
Definition new_root b A := find (unused b A) (seq 0 (roots b)).
Definition packed b A := header b (collect b A).
Definition bind_fresh b A d i := override (packed b A) d [Points i [] 1 []].

Lemma unused_away b A i x j p n s :
  new_root b A = Some i -> In (Points j p n s) (packed b A x) -> i <> j.
Proof.
  unfold new_root. intro H. apply find_some in H as [_ U].
  unfold unused in U. rewrite forallb_forall in U.
  unfold packed, header. destruct (x <? width b) eqn:W; [|intros [E|[E|[]]]; discriminate].
  intro I. apply in_map_iff in I as ([y f] & E & K).
  cbn in E. subst f. apply filter_In in K as [C _].
  unfold collect in C. apply in_flat_map in C as (z & Z & J).
  apply in_map_iff in J as (g & Q & L). injection Q as -> ->.
  specialize (U (Points j p n s)). rewrite negb_true_iff, Nat.eqb_neq in U.
  apply U. apply in_flat_map. eauto.
Qed.

Definition install (r : registers) d w a :=
  set_local r d (Some (Handle (fresh w) a 0)).

Theorem bind_fresh_sound b A w r t a i d D :
  rank_models D A w r -> new_root b A = Some i ->
  frame t (fresh w) a 1 [] ->
  (forall k, k <> fresh w -> slots t k = slots w k) ->
  rank_models (rebound D i (fresh w) a) (bind_fresh b A d i) t (install r d w a).
Proof.
  intros M Name F Old.
  destruct (collect_header D b _ (collect b A) _ _ M (incl_refl _)) as (G & [_ Cover] & T).
  eapply represent with (G:=override G d [Points i [] 1 []]).
  - apply change_local.
    + split; [exact (frame_safe _ _ _ _ _ F)|]. intro x.
      destruct (Cover x) as (f & I & V). exists f. split; [exact I|].
      destruct f as [| |j p n s]; [exact V|exact V|].
      eapply existing_frame; [exact (frame_safe _ _ _ _ _ F)|exact Old| |exact V].
      exact (unused_away _ _ _ _ _ _ _ _ Name (proj2 (T _ _ I))).
    + exists (Points i [] 1 []). split; [now left|]. cbn [realizes].
      destruct (rebound_here D i (fresh w) a) as [K B]. rewrite K, B.
      split; [reflexivity|]. split; [now exists []|exact F].
  - intros x f. unfold bind_fresh, override. destruct (Nat.eq_dec x d).
    + intros [<-|[]]. now left.
    + intro I. exact (proj2 (T _ _ I)).
Qed.
