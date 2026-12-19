(* The allocation counter is a complete history of creation. Only
   reserve advances it, including when an allocation later disappears. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit Linear
  Creation Rebinding.
Import ListNotations.
Open Scope nat_scope.

Lemma unwind_counter k n w t : unwind k n w = Some t -> fresh t = fresh w.
Proof.
  revert w. induction n as [|n IH]; intros w E; cbn [unwind] in E.
  - now injection E as <-.
  - destruct (release_head w k) eqn:P; [|discriminate]. rewrite (IH _ E).
    unfold release_head in P. destruct (slots _ _); [|discriminate].
    destruct (loans _) as [|h l]; [discriminate|]. exact (perform_counter _ _ _ _ _ P).
Qed.

Lemma ends_counter w r es t : run_ends w r es = Some t -> fresh t = fresh w.
Proof.
  revert w. induction es as [|[x d] es IH]; intros w E; cbn [run_ends] in E.
  - now injection E as <-.
  - destruct (run_end _ _ _ _) eqn:P; [|discriminate]. rewrite (IH _ E).
    unfold run_end, end_to in P. destruct (r x) as [[|k a [|u]]|]; try discriminate.
    destruct (slots _ _); [|discriminate]. exact (unwind_counter _ _ _ _ P).
Qed.

Lemma command_counter w r c t v : run_command w r c = Some (t,v) -> fresh t = fresh w.
Proof.
  destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [run_command eval_op]; try discriminate.
  - intro E. now injection E as <- _.
  - destruct (r x); intro E; [now injection E as <- _|discriminate].
  - destruct (r x); intro E; [now injection E as <- _|discriminate].
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (read_word _ _ _ _); intro E; [now injection E as <- _|discriminate].
  - destruct (r x) as [[|k a u]|]; try discriminate.
    unfold acquire. destruct (slots _ _); [|discriminate].
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
    exact (perform_counter _ _ _ _ _ P).
  - destruct (r y) as [[|k a u]|], (r x) as [[z|]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
    exact (perform_counter _ _ _ _ _ P).
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
    exact (perform_counter _ _ _ _ _ P).
  - destruct (r x) as [[|k a u]|]; try discriminate.
    unfold drain. destruct (slots _ _); [|discriminate].
    destruct (unwind _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
    exact (unwind_counter _ _ _ _ P).
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- _.
    exact (perform_counter _ _ _ _ _ P).
Qed.

Lemma block_counter q w r t v : run_block w r q = Some (t,v) -> fresh t = fresh w.
Proof.
  revert w r t v. induction q as [es|es c fs|l L h R|x l L h R]; intros w r t v E;
    cbn [run_block] in E.
  - destruct (run_ends _ _ _) eqn:U; [|discriminate]. injection E as <- _.
    exact (ends_counter _ _ _ _ U).
  - destruct (run_ends _ _ _) eqn:U; [|discriminate].
    destruct (run_command _ _ _) as [[n a]|] eqn:K; [|discriminate].
    destruct (run_ends n a fs) eqn:W; [|discriminate]. injection E as <- _.
    now rewrite (ends_counter _ _ _ _ W), (command_counter _ _ _ _ _ K), (ends_counter _ _ _ _ U).
  - destruct (run_block _ _ _) as [[m a]|] eqn:U; [|discriminate].
    now rewrite (R _ _ _ _ E), (L _ _ _ _ U).
  - destruct (r x) as [[z|]|]; try discriminate. destruct (Z.eqb z 0); eauto.
Qed.

Lemma exits_counter q w r rep : run_exits w r q = Some rep -> fresh (final_world rep) = fresh w.
Proof.
  induction q as [why tail xs|x l L h H]; cbn [run_exits].
  - destruct (run_block _ _ _) as [[m a]|] eqn:P; [|discriminate].
    destruct (dispatch _ _); [|discriminate]. intro E. injection E as <-.
    exact (block_counter _ _ _ _ _ P).
  - destruct (r x) as [[z|]|]; try discriminate. destruct (Z.eqb z 0); auto.
Qed.

Definition created w t := seq (fresh w) (fresh t - fresh w).
Definition funded w t spent xs ys := accounted w t spent (xs ++ created w t) ys.

Lemma fresh_monotone w t : steps w t -> fresh w <= fresh t.
Proof.
  intro S. induction S; [lia|cbn [reserve fresh]; lia| |cbn [extend_block replace_slot fresh]; lia].
  rewrite (perform_counter _ _ _ _ _ H). lia.
Qed.

Theorem created_split w m t :
  steps w m -> steps m t -> created w t = created w m ++ created m t.
Proof.
  intros P Q. apply fresh_monotone in P. apply fresh_monotone in Q.
  unfold created. replace (fresh t - fresh w) with
    ((fresh m - fresh w) + (fresh t - fresh m)) by lia.
  rewrite seq_app. now replace (fresh w + (fresh m - fresh w)) with (fresh m) by lia.
Qed.

Lemma no_creation w t spent xs ys :
  fresh t = fresh w -> accounted w t spent xs ys -> funded w t spent xs ys.
Proof.
  intro E. unfold funded, created. rewrite E, Nat.sub_diag. cbn [seq]. now rewrite app_nil_r.
Qed.

Theorem funded_compose w m t a b xs ys zs :
  funded w m a xs ys -> funded m t b ys zs ->
  funded w t (a ++ b) xs zs.
Proof.
  intros [L F P] Q. unfold funded in *. rewrite (created_split _ _ _ L (legal _ _ _ _ _ Q)).
  rewrite app_assoc. eapply combine; [|exact Q]. constructor; [exact L|exact F|].
  rewrite app_assoc. apply Permutation_app_tail. exact P.
Qed.

(* The successful arm needs the old owners plus exactly one new owner.
   The failed arm needs precisely the old owners, in any order. *)
Definition new_demand (d : local) yes no := agree yes (d :: no).

Lemma success_demand d yes no :
  new_demand d yes no = true -> ~ In d no /\ Permutation yes (d::no).
Proof.
  intro E. split; [|now apply agree_perm].
  unfold new_demand, agree in E. rewrite !andb_true_iff, !different_spec in E.
  destruct E as [[[A B] _] _]. now apply NoDup_cons_iff in B as [N _].
Qed.

Lemma fund_success d yes no w r t a :
  new_demand d yes no = true -> steps w t -> fresh t = S (fresh w) ->
  funded w t [] (inventory r no) (inventory (install r d w a) yes).
Proof.
  intros OK Run F. destruct (success_demand _ _ _ OK) as [N P].
  unfold funded, created. rewrite F. replace (S (fresh w) - fresh w) with 1 by lia.
  constructor; [exact Run|intros u U k []|].
  symmetry. etransitivity; [exact (inventory_perm (install r d w a) _ _ OK)|].
  change (Permutation (owned_id (install r d w a) d ++ inventory (install r d w a) no)
                      (inventory r no ++ [fresh w])).
  unfold install. rewrite inventory_write by exact N.
  unfold owned_id, set_local. destruct (Nat.eq_dec d d); [|contradiction].
  cbn [app]. apply Permutation_cons_append.
Qed.

Definition supplied D count w t := input_ids D count ++ created w t.

Lemma input_older D count w k :
  inputs_ready D count w -> In k (input_ids D count) -> k < fresh w.
Proof.
  intros [S F] I. unfold input_ids in I. apply in_map_iff in I as (i & <- & I).
  apply in_seq in I. destruct (content _ _ _ _ _ (F i ltac:(lia))) as (z & _ & W).
  exact (proj1 (proj1 S _ _ W)).
Qed.

Lemma supply_unique D count w t :
  inputs_ready D count w -> NoDup (supplied D count w t).
Proof.
  intro R. apply NoDup_app; [apply inputs_unique|apply seq_NoDup|].
  intros k K I. pose proof (input_older _ _ _ _ R K).
  unfold created in I. apply in_seq in I. lia.
Qed.

Definition total_account D count w t ids :=
  NoDup ids /\ (forall k, In k ids <->
    In k (input_ids D count) \/ fresh w <= k < fresh t) /\
  forall k, In k ids -> count_occ Nat.eq_dec ids k = 1.

Theorem funded_exact D count w t spent rest :
  inputs_ready D count w -> funded w t spent (input_ids D count) rest ->
  total_account D count w t (spent ++ rest).
Proof.
  intros Ready [S F P]. pose proof (Permutation_NoDup P (supply_unique _ _ _ t Ready)) as N.
  split; [exact N|]. split; [|exact (proj1 (NoDup_count_occ' _ _) N)].
  intro k. rewrite <- P, in_app_iff. unfold created. rewrite in_seq. apply fresh_monotone in S. now replace (fresh w + (fresh t - fresh w)) with (fresh t) by lia.
Qed.
