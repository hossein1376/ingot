(* A pre-existing allocation whose identity never entered the registers
   keeps its entire slot, including its bytes and loan ledger. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import Loans Mutation Machine Frames CoreValues Checker Liveness JoinEffects JoinCheck
  Loops Endings Scheduled LinearExit Linear Creation Rebinding Funding Regions Dynamic.
Import ListNotations.
Open Scope nat_scope.

Definition hidden j (r : registers) :=
  forall x k a u, r x = Some (Handle k a u) -> j <> k.

Lemma hide_write j r d v :
  hidden j r -> (forall k a u, v = Some (Handle k a u) -> j <> k) ->
  hidden j (set_local r d v).
Proof. intros H V x. unfold set_local. destruct (Nat.eq_dec x d); [exact V|exact (H x)]. Qed.

Lemma op_outside w k u op t j :
  perform w k u op = Some t -> j <> k -> slots t j = slots w j.
Proof.
  unfold perform. destruct (slots w k); [|discriminate].
  destruct (edit _ _ _); [discriminate| |]; intro E; injection E as <-; apply slot_elsewhere.
Qed.

Lemma unwind_outside k n w t j :
  unwind k n w = Some t -> j <> k -> slots t j = slots w j.
Proof.
  revert w. induction n as [|n IH]; intros w E N; cbn [unwind] in E.
  - now injection E as <-.
  - destruct (release_head _ _) eqn:P; [|discriminate]. rewrite (IH _ E N).
    unfold release_head in P. destruct (slots w k); [|discriminate].
    destruct (loans _) as [|h l]; [discriminate|]. exact (op_outside _ _ _ _ _ _ P N).
Qed.

Lemma ends_outside j r es w t :
  hidden j r -> run_ends w r es = Some t -> slots t j = slots w j.
Proof.
  intro H. revert w. induction es as [|[x d] es IH]; intros w E; cbn [run_ends] in E.
  - now injection E as <-.
  - destruct (run_end _ _ _ _) eqn:P; [|discriminate]. rewrite (IH _ E).
    unfold run_end, end_to in P. destruct (r x) as [[|k a [|u]]|] eqn:X; try discriminate.
    destruct (slots w k); [|discriminate]. exact (unwind_outside _ _ _ _ _ P (H _ _ _ _ X)).
Qed.

Lemma command_outside j w r c t v :
  hidden j r -> run_command w r c = Some (t,v) -> slots t j = slots w j /\ hidden j v.
Proof.
  intro H. destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [run_command eval_op]; try discriminate.
  - intro E. injection E as <- <-. split; [reflexivity|].
    apply hide_write; [exact H|discriminate].
  - destruct (r x) eqn:X; [|discriminate]. intro E. injection E as <- <-.
    split; [reflexivity|]. apply hide_write.
    + apply hide_write; [exact H|discriminate].
    + rewrite <- X. exact (H x).
  - destruct (r x) eqn:X; [|discriminate]. intro E. injection E as <- <-.
    split; [reflexivity|]. apply hide_write; [exact H|]. rewrite <- X. exact (H x).
  - destruct (r x) as [[|k a u]|]; try discriminate.
    destruct (read_word _ _ _ _); [|discriminate]. intro E. injection E as <- <-.
    split; [reflexivity|]. apply hide_write; [exact H|discriminate].
  - destruct (r x) as [[|k a u]|] eqn:X; try discriminate.
    unfold acquire. destruct (slots w k); [|discriminate].
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
    split; [exact (op_outside _ _ _ _ _ _ P (H _ _ _ _ X))|].
    apply hide_write; [exact H|]. intros l b i K. injection K as <- _ _. exact (H _ _ _ _ X).
  - destruct (r y) as [[|k a u]|] eqn:X, (r x) as [[z|]|]; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
    exact (conj (op_outside _ _ _ _ _ _ P (H _ _ _ _ X)) H).
  - destruct (r x) as [[|k a u]|] eqn:X; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
    exact (conj (op_outside _ _ _ _ _ _ P (H _ _ _ _ X)) H).
  - destruct (r x) as [[|k a u]|] eqn:X; try discriminate.
    unfold drain. destruct (slots w k); [|discriminate].
    destruct (unwind _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
    exact (conj (unwind_outside _ _ _ _ _ P (H _ _ _ _ X)) H).
  - destruct (r x) as [[|k a u]|] eqn:X; try discriminate.
    destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
    exact (conj (op_outside _ _ _ _ _ _ P (H _ _ _ _ X)) H).
Qed.

Lemma block_outside j q w r t v :
  hidden j r -> run_block w r q = Some (t,v) -> slots t j = slots w j /\ hidden j v.
Proof.
  revert w r t v. induction q as [es|es c fs|p L q R|x p L q R]; intros w r t v H E;
    cbn [run_block] in E.
  - destruct (run_ends _ _ _) eqn:U; [|discriminate]. injection E as <- <-.
    exact (conj (ends_outside _ _ _ _ _ H U) H).
  - destruct (run_ends _ _ _) eqn:U; [|discriminate].
    destruct (run_command _ _ _) as [[n a]|] eqn:K; [|discriminate].
    destruct (run_ends n a fs) eqn:W; [|discriminate]. injection E as <- <-.
    destruct (command_outside _ _ _ _ _ _ H K) as [S A].
    rewrite (ends_outside _ _ _ _ _ A W), S, (ends_outside _ _ _ _ _ H U). auto.
  - destruct (run_block _ _ _) as [[m a]|] eqn:U; [|discriminate].
    destruct (L _ _ _ _ H U) as [S A]. rewrite <- S. exact (R _ _ _ _ A E).
  - destruct (r x) as [[z|]|]; try discriminate. destruct (Z.eqb z 0); eauto.
Qed.

Lemma exit_outside j q w r rep :
  hidden j r -> run_exits w r q = Some rep -> slots (final_world rep) j = slots w j.
Proof.
  intro H. induction q as [why tail xs|x p L q R]; cbn [run_exits].
  - destruct (run_block _ _ _) as [[m a]|] eqn:P; [|discriminate].
    destruct (dispatch _ _); [|discriminate]. intro E. injection E as <-.
    exact (proj1 (block_outside _ _ _ _ _ _ H P)).
  - destruct (r x) as [[z|]|]; try discriminate. destruct (Z.eqb z 0); auto.
Qed.

Definition isolated j w obs :=
  match obs with
  | Paused t v _ => slots t j = slots w j /\ j < fresh t /\ hidden j v
  | Completed rep => slots (final_world rep) j = slots w j
  end.

Lemma isolation_extend j w t ids obs :
  slots t j = slots w j -> isolated j t obs -> isolated j w (prepend_ids ids obs).
Proof. destruct obs; cbn [isolated prepend_ids final_world append_releases]; intros <-; auto. Qed.

Lemma issue_outside offer w z t a j :
  j < fresh w -> issue_word offer w z = Some (t,a) ->
  slots t j = slots w j /\ j < fresh t.
Proof.
  intros J. unfold issue_word. destruct (offer w) as [b|]; [|discriminate].
  destruct (fits_word w b); [|discriminate].
  destruct (perform _ _ _ _) eqn:P; [|discriminate]. intro E. injection E as <- <-.
  rewrite (op_outside _ _ _ _ _ j P ltac:(lia)), (perform_counter _ _ _ _ _ P).
  cbn [reserve slots fresh]. split; [apply slot_elsewhere; lia|lia].
Qed.

Theorem region_outside offer j q w r obs :
  j < fresh w -> hidden j r -> run_region offer w r q = Some obs -> isolated j w obs.
Proof.
  revert w r obs. induction q as [tail|e|p q IH|x p L q R|d z p L q R];
    intros w r obs J H E; cbn [run_region] in E.
  - destruct (run_block _ _ _) as [[t v]|] eqn:P; [|discriminate]. injection E as <-.
    destruct (block_outside _ _ _ _ _ _ H P) as [S A].
    cbn [isolated]. rewrite (block_counter _ _ _ _ _ P). auto.
  - destruct (run_exits _ _ _) eqn:P; [|discriminate]. injection E as <-.
    exact (exit_outside _ _ _ _ _ H P).
  - destruct (run_block _ _ _) as [[t v]|] eqn:P; [|discriminate].
    destruct (run_region _ _ _ _) eqn:Q; [|discriminate]. injection E as <-.
    destruct (block_outside _ _ _ _ _ _ H P) as [S A].
    eapply isolation_extend; [exact S|]. eapply IH; [|exact A|exact Q].
    now rewrite (block_counter _ _ _ _ _ P).
  - destruct (r x) as [[u|]|]; try discriminate. destruct (Z.eqb u 0); eauto.
  - destruct (issue_word _ _ _) as [[t a]|] eqn:P; [|exact (R _ _ _ J H E)].
    destruct (issue_outside _ _ _ _ _ _ J P) as [S K].
    assert (A : hidden j (install r d w a)).
    { apply hide_write; [exact H|]. intros k b u X. injection X as <- _ _. lia. }
    specialize (L _ _ _ K A E). destruct obs; cbn [isolated] in *; now rewrite <- S.
Qed.

Lemma resume_outside offer j q w r next obs :
  j < fresh w -> hidden j r ->
  (forall m v o, j < fresh m -> hidden j v -> next m v = Some o -> isolated j m o) ->
  resume (run_region offer w r q) next = Some obs -> isolated j w obs.
Proof.
  intros J H K. unfold resume.
  destruct (run_region _ _ _ _) as [[m v ids|rep]|] eqn:E; try discriminate;
    pose proof (region_outside _ _ _ _ _ _ J H E) as P.
  - destruct P as (S & M & V). destruct (next _ _) eqn:Q; [|discriminate].
    intro R. injection R as <-. exact (isolation_extend _ _ _ _ _ S (K _ _ _ M V Q)).
  - intro R. now injection R as <-.
Qed.

Theorem dynamic_outside offer j q k w r obs :
  j < fresh w -> hidden j r -> run_dynamic offer k w r q = Some obs -> isolated j w obs.
Proof.
  intros J H. unfold run_dynamic. apply resume_outside; [exact J|exact H|].
  induction k as [|n IH]; intros m v o M V E; cbn [visits] in E.
  - injection E as <-. cbn [isolated]. auto.
  - destruct (test_word _ _ _) as [z|]; [|discriminate]. destruct (Z.eqb z 0).
    + exact (region_outside _ _ _ _ _ _ M V E).
    + exact (resume_outside _ _ _ _ _ _ _ M V IH E).
Qed.
