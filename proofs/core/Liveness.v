(* Backwards use liveness on finite branches, then forward origin tracking.
   A definition kills the previous value of the destination. *)
From Stdlib Require Import List Bool Lia Arith.
Require Import Storage Loans Machine Frames CoreValues Checker.
Import ListNotations.

Inductive body :=
| Finish (owner_local : local)
| Do (i : instruction) (rest : body)
| IfZero (test : local) (yes no : body).

Fixpoint needed b : list local :=
  match b with
  | Finish x => [x]
  | Do i rest =>
      uses i ++ match defines i with
                | Some d => remove Nat.eq_dec d (needed rest)
                | None => needed rest
                end
  | IfZero x yes no => x :: (needed yes ++ needed no)
  end.

(* Independent path characterization. Both successors count, regardless
   of which value happens to be in the condition register at run time. *)
Inductive future_use (x : local) : body -> Prop :=
| at_exit : future_use x (Finish x)
| here i rest : In x (uses i) -> future_use x (Do i rest)
| later i rest : defines i <> Some x -> future_use x rest -> future_use x (Do i rest)
| test_use l r : future_use x (IfZero x l r)
| left_use y l r : future_use x l -> future_use x (IfZero y l r)
| right_use y l r : future_use x r -> future_use x (IfZero y l r).

Lemma after_def x i xs :
  In x (match defines i with Some d => remove Nat.eq_dec d xs | None => xs end)
  <-> defines i <> Some x /\ In x xs.
Proof.
  destruct (defines i) as [d|].
  - split.
    + intro H. apply in_remove in H. intuition congruence.
    + intros [N X]. apply in_in_remove; [intros ->; apply N; reflexivity|exact X].
  - intuition discriminate.
Qed.

Theorem needed_exact x b : In x (needed b) <-> future_use x b.
Proof.
  split.
  - induction b as [y|i rest IH|y l L r R]; cbn [needed In].
    + intros [->|[]]. constructor.
    + rewrite in_app_iff, after_def. intros [X|[N X]]; [now apply here|now apply later; auto].
    + rewrite in_app_iff. intros [->|[X|X]]; eauto using test_use, left_use, right_use.
  - intro U. induction U; cbn [needed In]; rewrite ?in_app_iff, ?after_def; auto.
Qed.

Definition local_origins (G : context) x :=
  match G x with Some t => origins t | None => [] end.
Definition live_origins G b := flat_map (local_origins G) (needed b).

Theorem loan_live_iff G b u :
  In u (live_origins G b) <->
    exists x t, future_use x b /\ G x = Some t /\ In u (origins t).
Proof.
  unfold live_origins. rewrite in_flat_map. split.
  - intros (x & U & O). apply needed_exact in U. unfold local_origins in O.
    destruct (G x) as [t|] eqn:X; [exists x,t; auto|contradiction].
  - intros (x & t & U & X & O). exists x. split; [now apply needed_exact|].
    unfold local_origins. now rewrite X.
Qed.

(* The owner is linear even when no further read is planned. *)
Definition retain (G : context) b : context :=
  fun x => if in_dec Nat.eq_dec x (needed b) then G x else
    match G x with Some (View []) => Some (View []) | _ => None end.

Lemma retain_sub G b x t : retain G b x = Some t -> G x = Some t.
Proof.
  unfold retain. destruct (in_dec _ _ _); [auto|].
  destruct (G x) as [[|[|v p]]|]; congruence.
Qed.
Lemma retain_used G b x : future_use x b -> retain G b x = G x.
Proof.
  intro U. apply needed_exact in U. unfold retain. destruct (in_dec _ _ _); tauto.
Qed.

Fixpoint trim (O : list principal) (s : chain) : nat * chain :=
  match s with
  | [] => (0,[])
  | (u,_)::tail =>
      if in_dec Nat.eq_dec u O then (0,s)
      else let '(n,p) := trim O tail in (S n,p)
  end.

Fixpoint unwind k count w : option world :=
  match count with
  | 0 => Some w
  | S n => match release_head w k with Some t => unwind k n t | None => None end
  end.

(* No origin of a retained view can be popped. *)
Lemma trim_keeps_path O s count t p :
  trim O s = (count,t) -> tail_of p s ->
  (forall u, In u (map fst p) -> In u O) -> tail_of p t.
Proof.
  revert count. induction s as [|[u m] s IH]; intros count E T L.
  - injection E as _ <-. exact T.
  - cbn [trim] in E. destruct (in_dec Nat.eq_dec u O) as [H|N].
    + injection E as _ <-. exact T.
    + destruct (trim O s) as [j q] eqn:Q. injection E as _ <-.
      apply (IH j eq_refl); [|exact L].
      destruct T as [[|x prefix] T].
      * cbn in T. subst p. exfalso. apply N, L. now left.
      * cbn [app] in T. injection T as _ T. now exists prefix.
Qed.

Lemma trim_executes O s count t w k a n :
  frame w k a n s -> trim O s = (count,t) ->
  exists m, unwind k count w = Some m /\ steps w m /\ frame m k a n t.
Proof.
  revert count w. induction s as [|[u kind] s IH]; intros count w F E.
  - injection E as <- <-. exists w. split; [reflexivity|]. split; [constructor|exact F].
  - cbn [trim] in E. destruct (in_dec Nat.eq_dec u O).
    + injection E as <- <-. exists w. split; [reflexivity|]. split; [constructor|exact F].
    + destruct (trim O s) as [j q] eqn:Q. injection E as <- <-.
      destruct (frame_end _ _ _ _ _ _ _ F) as (v & D & A & R).
      destruct (IH j _ A eq_refl) as (m & U & P & B).
      exists m. split; [cbn [unwind]; now rewrite D|].
      exact (conj (steps_compose _ _ _ R P) B).
Qed.

Theorem prepare_sound w k a n s G r b count t :
  matches w k a n s G r -> trim (live_origins G b) s = (count,t) ->
  exists m, unwind k count w = Some m /\ steps w m /\ matches m k a n t (retain G b) r.
Proof.
  intros [F D A] E. destruct (trim_executes _ _ _ _ _ _ _ _ F E) as (v & U & P & M).
  exists v. split; [exact U|]. split; [exact P|]. constructor; [exact M| |].
  - constructor.
    + intros x p X. pose proof (retain_sub _ _ _ _ X) as H.
      apply (trim_keeps_path _ _ _ _ _ E (supported _ _ D _ _ H)).
      intros u I. apply loan_live_iff. exists x, (View p). split; [|auto].
      apply needed_exact. unfold retain in X. rewrite H in X.
      destruct (in_dec _ _ _) as [L|N]; [exact L|]. destruct p; [contradiction | discriminate].
    + intros x y p X Y. exact (affine _ _ D _ _ _ (retain_sub _ _ _ _ X) (retain_sub _ _ _ _ Y)).
  - intros x t' X. exact (A x t' (retain_sub _ _ _ _ X)).
Qed.

Lemma first_survivor O s count t :
  trim O s = (count,t) ->
  t = [] \/ exists u m rest, t = (u,m)::rest /\ In u O.
Proof.
  revert count. induction s as [|[u m] s IH]; intros count E.
  - injection E as _ <-. auto.
  - cbn [trim] in E. destruct (in_dec Nat.eq_dec u O) as [L|N].
    + injection E as _ <-. right. now exists u,m,s.
    + destruct (trim O s) as [j q]. injection E as _ <-. exact (IH j eq_refl).
Qed.

Lemma live_path G b s count t u :
  disciplined s G -> trim (live_origins G b) s = (count,t) ->
  In u (live_origins G b) ->
  exists p, tail_of p t /\ In u (map fst p) /\
    (forall j, In j (map fst p) -> In j (live_origins G b)).
Proof.
  intros D E I. apply loan_live_iff in I.
  destruct I as (x & [|p] & U & X & O); [contradiction|].
  assert (L : forall j, In j (map fst p) -> In j (live_origins G b)).
  { intros j J. apply loan_live_iff. exists x, (View p). auto. }
  exists p. split; [|auto]. exact (trim_keeps_path _ _ _ _ _ E (supported _ _ D _ _ X) L).
Qed.

(* The residual stack contains exactly the syntactically live borrow IDs.
   A live reborrow keeps the entire path to its owner alive. *)
Theorem trim_exact w k a n s G r b count t u :
  matches w k a n s G r -> trim (live_origins G b) s = (count,t) ->
  (In u (map fst t) <-> In u (live_origins G b)).
Proof.
  intros M E. pose proof (locals_ok _ _ _ _ _ _ _ M) as D. split.
  - intro U. destruct (first_survivor _ _ _ _ E) as [->|(j & m & rest & -> & Live)];
      [contradiction|].
    destruct (live_path _ _ _ _ _ _ D E Live) as (p & [q Q] & X & L).
    destruct q as [|h q].
    + cbn in Q. now apply L; rewrite <- Q.
    + cbn [app] in Q. injection Q as _ R. subst rest.
      destruct (prepare_sound _ _ _ _ _ _ _ _ _ _ M E) as (v & _ & _ & [F _ _]).
      pose proof (framed_book _ _ _ _ _ F) as H.
      assert (A : In j (lineage (q ++ p))).
      { unfold lineage. rewrite map_app. apply in_or_app. left. apply in_or_app. now right. }
      pose proof (older _ _ _ H _ _ (head_in a ((j,m)::q++p)) A) as Bad.
      cbn [node key tag] in Bad. lia.
  - intro U. destruct (live_path _ _ _ _ _ _ D E U) as (p & [q ->] & X & _).
    rewrite map_app. apply in_or_app. now right.
Qed.
