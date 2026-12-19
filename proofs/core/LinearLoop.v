(* The loop invariant records the locals that must hold owners.
   Concrete identities may permute between those locals on each trip. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts.
Import ListNotations.
Open Scope nat_scope.

Definition require_loop count pre p out : option demands :=
  match require_flow (after p) out with
  | None => None
  | Some head =>
      match require_flow (body p) head, require_flow pre head with
      | Some back, Some entry =>
          if agree head back && agree (seq 0 count) entry then Some head else None
      | _, _ => None
      end
  end.

Definition outstanding head out ph : demands :=
  match ph with AtHeader => head | Exited => out end.

Fixpoint loop_releases k w r q :=
  match k with
  | 0 => []
  | S n =>
      match test_word w r (condition q) with
      | Some z =>
          if Z.eqb z 0 then releases w r (continuation q)
          else match run_block w r (iteration q) with
               | Some (t,v) => releases w r (iteration q) ++ loop_releases n t v q
               | None => []
               end
      | None => []
      end
  end.

Definition plan_releases k w r q :=
  match run_block w r (setup q) with
  | Some (m,a) => releases w r (setup q) ++ loop_releases k m a q
  | None => []
  end.

Theorem account_iterations q head back out :
  require_flow (source (iteration q)) head = Some back ->
  agree head back = true ->
  require_flow (source (continuation q)) out = Some head ->
  forall k w r ph t v, safe w ->
  observe run_block (condition q) (iteration q) (continuation q) k w r = Some (ph,t,v) ->
  accounted w t (loop_releases k w r q) (inventory r head)
    (inventory v (outstanding head out ph)).
Proof.
  intros Body Same Exit. induction k as [|k IH]; intros w r ph t v S E;
    cbn [observe] in E; cbn [loop_releases].
  - injection E as <- <- <-. apply no_release. constructor.
  - destruct (test_word _ _ _) as [z|]; [|discriminate]. destruct (Z.eqb z 0).
    + destruct (run_block _ _ _) as [[m a]|] eqn:P; [|discriminate].
      injection E as <- <- <-. exact (account_block _ _ _ _ _ _ _ S Exit P).
    + destruct (run_block _ _ _) as [[m a]|] eqn:P; [|discriminate].
      pose proof (account_reorder _ _ _ _ _ _ _ Same (account_block _ _ _ _ _ _ _ S Body P)) as B.
      eapply combine; [exact B|]. exact (IH _ _ _ _ _ (steps_safe _ _ S (legal _ _ _ _ _ B)) E).
Qed.

Definition input_ids D count := map (slot D) (seq 0 count).

Lemma initial_inventory D count :
  inventory (initial_regs D count) (seq 0 count) = input_ids D count.
Proof.
  assert (K : forall xs, (forall x, In x xs -> x < count) ->
    inventory (initial_regs D count) xs = map (slot D) xs).
  { induction xs as [|x xs IH]; intro H; [reflexivity|].
    unfold inventory in *. cbn [flat_map map].
    rewrite IH by (intros; apply H; now right).
    unfold owned_id, initial_regs. rewrite (proj2 (Nat.ltb_lt _ _) (H x (or_introl eq_refl))).
    reflexivity. }
  apply K. intros x X. apply in_seq in X. lia.
Qed.

Theorem account_plan count q pre p head out D k w ph t v :
  erase_plan q = (pre,p) -> require_loop count pre p out = Some head ->
  safe w -> run_plan k w (initial_regs D count) q = Some (ph,t,v) ->
  accounted w t (plan_releases k w (initial_regs D count) q) (input_ids D count)
    (inventory v (outstanding head out ph)).
Proof.
  unfold erase_plan. intro Q. injection Q as <- <-.
  unfold require_loop. cbn [body after].
  destruct (require_flow (source (continuation q)) out) as [h|] eqn:Exit; [|discriminate].
  destruct (require_flow (source (iteration q)) h) as [back|] eqn:Body; [|discriminate].
  destruct (require_flow (source (setup q)) h) as [entry|] eqn:Pre; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [Same Init].
  intro E. injection E as <-. intros S R. unfold run_plan in R. unfold plan_releases.
  destruct (run_block _ _ _) as [[m a]|] eqn:Run; [|discriminate].
  pose proof (account_reorder _ _ _ _ _ _ _ Init (account_block _ _ _ _ _ _ _ S Pre Run)) as P.
  rewrite initial_inventory in P. eapply combine; [exact P|].
  exact (account_iterations _ _ _ _ Body Same Exit _ _ _ _ _ _
    (steps_safe _ _ S (legal _ _ _ _ _ P)) R).
Qed.
