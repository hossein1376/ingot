(* Multiple dispatchers only. A deque is oldest first, with its index
   naming the producer. All changes here are under the scheduler mutex. *)
From Stdlib Require Import List Permutation Arith Lia.
Require Import SpawnPool Pinned.
Import ListNotations.

Definition deques := list (list task).
Inductive pop (source worker : nat) (i : task) : list task -> list task -> Prop :=
| Newest q : source = worker -> pop source worker i (q ++ [i]) q
| Oldest q : pop source worker i (i::q) q.

Section Multi.
Context {R : Type}.
Variable ids : list task.

(* One critical section couples deque removal to Pinned.First.
   No owner is assigned to a fresh task until this point. *)
Inductive edit : @world R -> deques -> nat -> option (task * @event R) ->
                 @world R -> deques -> nat -> Prop :=
| Push s u p i a q b n :
    In (At p (length a) Running) (seats s) ->
    Pinned.step ids s (Some (i,Choose Local)) u ->
    edit s (a ++ q::b) n (Some (i,Choose Local)) u (a ++ (q ++ [i])::b) (S n)
| Take s u xs w i a q rest b n :
    pop (length a) w i q rest -> w < length (a ++ q::b) ->
    SpawnPool.step ids 16 s i (Claim Local) u -> ~ In w (busy xs) ->
    edit (World s xs) (a ++ q::b) (S n) (Some (i,Claim Local))
         (World u (At i w Running::xs)) (a ++ rest::b) n
| Keep s u qs n e :
    Pinned.step ids s e u ->
    (forall i, e <> Some (i,Choose Local) /\ e <> Some (i,Claim Local)) ->
    edit s qs n e u qs n.

Definition queued (p : @phase R) :=
  match p with Queued Local => 1 | _ => 0 end.
Definition pushed (e : option (task * @event R)) j :=
  match e with Some (i,Choose Local) => if same i j then 1 else 0 | _ => 0 end.
Definition popped (e : option (task * @event R)) j :=
  match e with Some (i,Claim Local) => if same i j then 1 else 0 | _ => 0 end.

Lemma delta (s : @state R) i e u j :
  SpawnPool.step ids 16 s i e u ->
  queued (at_job s j) + pushed (Some (i,e)) j =
  queued (at_job u j) + popped (Some (i,e)) j.
Proof.
  intro T. inversion T; subst. destruct (same i j) as [->|D].
  - rewrite here. remember (at_job s j) as old. destruct H0;
      try destruct a; try destruct (select ids 16 enabled s);
      try destruct (detached j); cbn [queued pushed popped];
      try destruct (same j j); reflexivity || congruence.
  - rewrite other by congruence. destruct e; try destruct via;
      cbn [pushed popped]; try destruct (same i j); congruence.
Qed.

Lemma projection s qs n e u rs m :
  edit s qs n e u rs m -> Pinned.step ids s e u.
Proof. destruct 1; auto using Pinned.First. Qed.

Lemma balance s e u j :
  Pinned.step ids s e u ->
  queued (at_job (ledger s) j) + pushed e j =
  queued (at_job (ledger u) j) + popped e j.
Proof. destruct 1; cbn [ledger]; auto; eapply delta; eassumption. Qed.

Definition consistent s (qs : deques) n :=
  length (concat qs) = n /\
  forall i, count_occ same (concat qs) i = queued (at_job (ledger s) i).

Theorem preserves s qs n e u rs m :
  edit s qs n e u rs m -> consistent s qs n -> consistent u rs m.
Proof.
  intros T [L C]. pose proof (projection _ _ _ _ _ _ _ T) as P.
  split.
  - destruct T; [|destruct H|exact L]; rewrite concat_app in L |- *;
      cbn [concat] in L |- *; rewrite !length_app in L; rewrite !length_app;
      cbn in L |- *; lia.
  - intro j. specialize (C j). pose proof (balance _ _ _ j P) as D.
    destruct T; [|destruct H|].
    1-3: rewrite concat_app in C |- *; cbn [concat] in C |- *;
      rewrite !count_occ_app in C; rewrite !count_occ_app;
      cbn [pushed popped count_occ] in C,D |- *; destruct (same i j); lia.
    + assert (K : pushed e j = 0 /\ popped e j = 0).
      { destruct e as [[i a]|]; [specialize (H0 i); destruct a; try destruct via|];
          intuition congruence. }
      lia.
Qed.

Definition observed (e : option (task * @event R)) :=
  match e with None => [] | Some x => [x] end.

(* At activation the root is already running, with no fresh child. *)
Inductive reached : @world R -> deques -> nat -> list (task * @event R) -> Prop :=
| Init s es workers :
    1 < workers -> Pinned.run ids boot es s -> fresh ids s = [] ->
    reached s (repeat [] workers) 0 es
| Next s qs n es e u rs m :
    reached s qs n es -> edit s qs n e u rs m ->
    reached u rs m (es ++ observed e).

Lemma append s es t e u :
  Pinned.run ids s es t -> Pinned.step ids t e u ->
  Pinned.run ids s (es ++ observed e) u.
Proof.
  intros T A. induction T.
  - destruct e; exact (Pinned.Next _ _ _ _ _ _ A (Pinned.Stay _ _)).
  - destruct e0; exact (Pinned.Next _ _ _ _ _ _ H (IHT A)).
Qed.

Hypothesis distinct : NoDup ids.

Lemma occurrences s i :
  sound ids s ->
  count_occ same (fresh ids s) i = queued (at_job (ledger s) i).
Proof.
  intros [[_ [_ [L _]]] _].
  destruct (in_dec same i (fresh ids s)) as [I|N].
  - unfold fresh. rewrite (proj1 (NoDup_count_occ' same _) (NoDup_filter _ distinct) i I).
    apply filter_In in I as [_ Q]. destruct (at_job (ledger s) i); try discriminate.
    now destruct via.
  - rewrite (proj1 (count_occ_not_In _ _ _) N).
    destruct (at_job (ledger s) i) eqn:E; try reflexivity. destruct via; [|reflexivity].
    exfalso. apply N. apply filter_In. split.
    + exact (proj1 (L i ltac:(rewrite E; exact I))).
    + now rewrite E.
Qed.

Theorem refinement s qs n es :
  reached s qs n es ->
  Pinned.run ids boot es s /\ consistent s qs n.
Proof.
  induction 1 as [s es k W T F|s qs n es e u rs m A [T C] E].
  - split; [exact T|]. unfold consistent.
    assert (Z : concat (repeat ([] : list task) k) = []) by (clear W; induction k; auto).
    rewrite Z. split; [reflexivity|]. intro i.
    now rewrite <- (occurrences _ i (accounting _ distinct _ _ T)), F.
  - split; [eapply append; [exact T|now apply (projection _ _ _ _ _ _ _ E)]|].
    now apply (preserves _ _ _ _ _ _ _ E).
Qed.

Theorem inventory s qs n es :
  reached s qs n es ->
  Permutation (concat qs) (fresh ids s) /\
  list_sum (map (@length task) qs) = n /\
  NoDup (map block (concat qs ++ tasks (seats s))).
Proof.
  intro H. destruct (refinement _ _ _ _ H) as [T [L C]].
  pose proof (accounting _ distinct _ _ T) as A.
  assert (P : Permutation (concat qs) (fresh ids s)).
  { apply (proj2 (Permutation_count_occ same _ _)). intro i. rewrite C, (occurrences _ _ A). auto. }
  split; [exact P|]. rewrite <- length_concat. split; [exact L|].
  eapply Permutation_NoDup; [|exact (address_unique _ distinct _ A)].
  apply Permutation_map, Permutation_app_tail. now symmetry.
Qed.

Theorem single_dispatch s qs n es i :
  reached s qs n es -> length (claims (log i es)) <= 1.
Proof.
  intro H. pose proof (proj1 (refinement _ _ _ _ H)) as P.
  destruct (single_claim _ _ _ _ i (project _ _ _ _ P))
    as [[_ E]|[a [_ [E|E]]]]; rewrite E; cbn; lia.
Qed.

(* A distinct invocation that previously occupied the same physical
   address must already have retired and released its record. *)
Theorem reuse s qs n es i j :
  reached s qs n es -> In i (concat qs) -> i <> j -> block i = block j ->
  at_job (ledger s) j <> New ->
  exists a v how, at_job (ledger s) j = Gone a v how /\
    log j es = completed a v ++ end_event v how.
Proof.
  intros H I D E N. destruct (refinement _ _ _ _ H) as [T [_ C]].
  apply (proj1 (count_occ_In same _ _)) in I. rewrite C in I.
  assert (L : live (at_job (ledger s) i)).
  { destruct (at_job (ledger s) i); cbn [queued live] in *; auto; lia. }
  destruct (accounting _ distinct _ _ T) as [[_ [_ [S _]]] _].
  assert (K : ~ live (at_job (ledger s) j)) by
    (intro Z; exact (D (proj2 (S _ L) _ Z E))).
  destruct (at_job (ledger s) j) as [| |a|a|a v|a v|a v how] eqn:J;
    try congruence; try contradiction (K Logic.I).
  exists a,v,how. split; [reflexivity|].
  exact (proj1 (proj2 (Pinned.terminal _ distinct _ _ _ _ _ _ T J))).
Qed.

Theorem idle s qs es :
  reached s qs 0 es -> busy (seats s) = [] ->
  (forall x, In x (seats s) -> status x <> Ready) ->
  forall i, at_job (ledger s) i = Queued Local \/ at_job (ledger s) i = Executing Local ->
  exists w r, In (At i w (Waiting r)) (seats s).
Proof.
  intros H B. destruct (refinement _ _ _ _ H) as [T [L _]].
  apply (quiescent ids s (accounting _ distinct _ _ T) B).
  destruct (inventory _ _ _ _ H) as [P _]. rewrite (proj1 (length_zero_iff_nil _) L) in P.
  now apply Permutation_nil.
Qed.
End Multi.
