(* Read the destruction trace from the same branches and intermediate
   states as run_block. Only successful executions receive a certificate. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations.
Import ListNotations.
Open Scope nat_scope.

Definition gone_forever t (ids : list alloc_id) :=
  forall u, steps t u -> forall k, In k ids -> slots u k = None.

Record accounted w t ids (before after : list alloc_id) : Prop := {
  legal : steps w t;
  freed : gone_forever t ids;
  balance : Permutation before (ids ++ after)
}.

Lemma no_release w t xs : steps w t -> accounted w t [] xs xs.
Proof. intro S. constructor; [exact S|intros u U k []|reflexivity]. Qed.

Lemma combine w m t a b xs ys zs :
  accounted w m a xs ys -> accounted m t b ys zs ->
  accounted w t (a ++ b) xs zs.
Proof.
  intros [L A P] [R B Q]. constructor.
  - exact (steps_compose _ _ _ L R).
  - intros u S k I. apply in_app_iff in I as [I|I].
    + exact (A u (steps_compose _ _ _ R S) k I).
    + exact (B u S k I).
  - rewrite <- app_assoc. etransitivity; [exact P|]. now apply Permutation_app_head.
Qed.

Lemma observed_op w k u op t : perform w k u op = Some t -> steps w t.
Proof. intro E. exact (op_step _ _ _ _ _ _ (unchanged w) E). Qed.

Lemma observed_unwind k n w t : unwind k n w = Some t -> steps w t.
Proof.
  revert w. induction n as [|n IH]; intros w E; cbn [unwind] in E.
  - injection E as <-. constructor.
  - destruct (release_head w k) as [m|] eqn:U; [|discriminate].
    unfold release_head in U. destruct (slots _ _); [|discriminate].
    destruct (loans _) as [|h l]; [discriminate|].
    exact (steps_compose _ _ _ (observed_op _ _ _ _ _ U) (IH _ E)).
Qed.

Lemma observed_ends w r es t : run_ends w r es = Some t -> steps w t.
Proof.
  revert w. induction es as [|[x d] es IH]; intros w E; cbn [run_ends] in E.
  - injection E as <-. constructor.
  - destruct (run_end _ _ _ _) as [m|] eqn:U; [|discriminate].
    unfold run_end, end_to in U. destruct (r x) as [[|k a [|u]]|]; try discriminate.
    destruct (slots _ _); [|discriminate].
    exact (steps_compose _ _ _ (observed_unwind _ _ _ _ U) (IH _ E)).
Qed.

Lemma observed_instruction w r i t v :
  eval_op w r i = Some (t,v) -> steps w t.
Proof.
  destruct i as [d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x];
    cbn [eval_op]; try discriminate.
  - intro E. injection E as <- _. constructor.
  - destruct (r x); [|discriminate]. intro E. injection E as <- _. constructor.
  - destruct (r x); [|discriminate]. intro E. injection E as <- _. constructor.
  - destruct (r x) as [[|k a u]|]; try discriminate. destruct (read_word _ _ _ _);
      [|discriminate]. intro E. injection E as <- _. constructor.
  - destruct (r x) as [[|k a u]|]; try discriminate. unfold acquire.
    destruct (slots _ _); [|discriminate]. destruct (perform _ _ _ _) eqn:P; [|discriminate].
    intro E. injection E as <- _. exact (observed_op _ _ _ _ _ P).
  - destruct (r y) as [[|k a u]|], (r x) as [[z|]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate].
    intro E. injection E as <- _. exact (observed_op _ _ _ _ _ P).
Qed.

Lemma destroy_is_free w r x t v :
  run_command w r (Destroy x) = Some (t,v) ->
  exists k a, r x = Some (Handle k a 0) /\ perform w k 0 (Free a) = Some t.
Proof.
  cbn [run_command]. destruct (r x) as [[|k a u]|]; try discriminate.
  destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
  assert (U : u = 0).
  { unfold perform in P. destruct (slots w k); [|discriminate].
    destruct u; [reflexivity|discriminate]. }
  subst u. exists k,a. auto.
Qed.

Theorem account_command w r c t v pre out :
  safe w -> require_command c out = Some pre -> run_command w r c = Some (t,v) ->
  accounted w t (destroyed c r) (inventory r pre) (inventory v out).
Proof.
  intros S C E. rewrite (command_balance _ _ _ _ _ _ _ C E).
  destruct c as [i|x|x|x].
  - apply no_release. exact (observed_instruction _ _ _ _ _ E).
  - apply no_release. cbn [run_command] in E.
    destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. injection E as <- _.
    exact (observed_op _ _ _ _ _ P).
  - apply no_release. cbn [run_command] in E.
    destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (drain _ _) eqn:P; [|discriminate]. injection E as <- _.
    unfold drain in P. destruct (slots _ _); [|discriminate].
    exact (observed_unwind _ _ _ _ P).
  - destruct (destroy_is_free _ _ _ _ _ E) as (k & a & X & P).
    constructor; [exact (observed_op _ _ _ _ _ P)| |reflexivity].
    unfold destroyed, owned_id. rewrite X. intros u U j [<-|[]].
    exact (proj2 (free_forever _ _ _ _ _ _ S P U)).
Qed.

Fixpoint releases w r q : list alloc_id :=
  match q with
  | EmptyBlock _ => []
  | Execute _ c _ => destroyed c r
  | Follow l h =>
      match run_block w r l with
      | Some (t,v) => releases w r l ++ releases t v h
      | None => []
      end
  | Choose x l h =>
      match r x with
      | Some (Number z) => if Z.eqb z 0 then releases w r l else releases w r h
      | _ => []
      end
  end.

Lemma account_reorder w t ids r xs ys rest :
  agree xs ys = true ->
  accounted w t ids (inventory r ys) rest ->
  accounted w t ids (inventory r xs) rest.
Proof.
  intros E [S F P]. constructor; [exact S|exact F|].
  etransitivity; [exact (inventory_perm r _ _ E)|exact P].
Qed.

Theorem account_block q pre out w r t v :
  safe w -> require_flow (source q) out = Some pre ->
  run_block w r q = Some (t,v) ->
  accounted w t (releases w r q) (inventory r pre) (inventory v out).
Proof.
  revert pre out w r t v. induction q as [es|es c fs|l L h R|x l L h R];
    intros pre out w r t v S C E; cbn [require_flow source] in C;
    cbn [run_block] in E; cbn [releases].
  - injection C as <-. destruct (run_ends _ _ _) eqn:U; [|discriminate].
    injection E as <- <-. apply no_release. exact (observed_ends _ _ _ _ U).
  - destruct (run_ends w r es) as [m|] eqn:U; [|discriminate].
    destruct (run_command m r c) as [[n a]|] eqn:K; [|discriminate].
    destruct (run_ends n a fs) eqn:W; [|discriminate]. injection E as <- <-.
    pose proof (observed_ends _ _ _ _ U) as Left.
    pose proof (account_command _ _ _ _ _ _ _ (steps_safe _ _ S Left) C K) as P.
    destruct P as [Step F B]. pose proof (observed_ends _ _ _ _ W) as Right.
    constructor.
    + exact (steps_compose _ _ _ Left (steps_compose _ _ _ Step Right)).
    + intros u T. exact (F _ (steps_compose _ _ _ Right T)).
    + exact B.
  - destruct (require_flow (source h) out) as [mid|] eqn:H; [|discriminate].
    destruct (run_block w r l) as [[m a]|] eqn:U; [|discriminate].
    pose proof (L _ _ _ _ _ _ S C U) as A.
    exact (combine _ _ _ _ _ _ _ _ A (R _ _ _ _ _ _ (steps_safe _ _ S (legal _ _ _ _ _ A)) H E)).
  - destruct (require_flow (source l) out) as [xs|] eqn:H; [|discriminate].
    destruct (require_flow (source h) out) as [ys|] eqn:J; [|discriminate].
    destruct (agree xs ys) eqn:Same; [|discriminate]. injection C as <-.
    destruct (r x) as [[z|]|]; try discriminate. destruct (Z.eqb z 0).
    + exact (L _ _ _ _ _ _ S H E).
    + exact (account_reorder _ _ _ _ _ _ _ Same (R _ _ _ _ _ _ S J E)).
Qed.
