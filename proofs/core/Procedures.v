(* Check the declared destinations at every terminal, including early
   exits. The executor does no dynamic contract checking. *)
From Stdlib Require Import List Sorting.Permutation Bool ZArith Lia.
Require Import CoreValues LoopSolver Loops Scheduled Obligations LinearExit Linear
  Creation Regions Dynamic Isolation CallInputs Contracts.
Import ListNotations.
Open Scope nat_scope.

Fixpoint check_ports c (q : exits block) :=
  match q with
  | Leave why _ xs => permits_exit c why (map snd xs)
  | Select _ p r => check_ports c p && check_ports c r
  end.

Fixpoint region_ports c (q : region block) :=
  match q with
  | Continue _ => true
  | Stop e => check_ports c e
  | ThenDo _ p => region_ports c p
  | Either _ l r | TryNew _ _ l r => region_ports c l && region_ports c r
  end.

Definition loop_ports c q :=
  region_ports c (enter q) && region_ports c (trip q) && region_ports c (finish_loop q).

Definition conforms c obs :=
  match obs with
  | Paused _ _ _ => True
  | Completed rep => ports c (reason rep) = Some (map receiver (outgoing rep))
  end.

Lemma dispatch_ports r xs ps :
  dispatch r xs = Some ps -> map receiver ps = map snd xs.
Proof.
  revert ps. induction xs as [|[x dest] xs IH]; intros ps E; cbn [dispatch] in E.
  - now injection E as <-.
  - destruct (r x) as [[|k a [|u]]|]; try discriminate.
    destruct (dispatch _ _) eqn:H; [|discriminate]. injection E as <-.
    cbn [map receiver snd]. now rewrite (IH _ eq_refl).
Qed.

Lemma check_ports_sound c q w r rep :
  check_ports c q = true -> run_exits w r q = Some rep -> conforms c (Completed rep).
Proof.
  induction q as [why tail xs|x l L h H]; cbn [check_ports run_exits].
  - intro C. destruct (run_block _ _ _) as [[t v]|]; [|discriminate].
    destruct (dispatch _ _) eqn:E; [|discriminate]. intro K. injection K as <-.
    cbn [conforms reason outgoing]. rewrite (dispatch_ports _ _ _ E). now apply permits_spec.
  - rewrite andb_true_iff. intros [A B]. destruct (r x) as [[z|]|]; try discriminate.
    destruct (Z.eqb z 0); auto.
Qed.

Lemma prior_releases c spent obs : conforms c obs -> conforms c (prepend_ids spent obs).
Proof. destruct obs; trivial. Qed.

Lemma region_ports_sound c offer q w r obs :
  region_ports c q = true -> run_region offer w r q = Some obs -> conforms c obs.
Proof.
  revert w r obs. induction q as [tail|e|p q IH|x l L h H|d z l L h H];
    intros w r obs C E; cbn [region_ports] in C; cbn [run_region] in E.
  - destruct (run_block _ _ _) as [[t v]|]; [|discriminate]. injection E as <-. exact I.
  - destruct (run_exits _ _ _) eqn:P; [|discriminate]. injection E as <-.
    exact (check_ports_sound _ _ _ _ _ C P).
  - destruct (run_block _ _ _) as [[t v]|]; [|discriminate].
    destruct (run_region _ _ _ _) eqn:P; [|discriminate]. injection E as <-.
    apply prior_releases. eauto.
  - apply andb_true_iff in C as [A B]. destruct (r x) as [[z|]|]; try discriminate.
    destruct (Z.eqb z 0); eauto.
  - apply andb_true_iff in C as [A B]. destruct (issue_word _ _ _) as [[t a]|]; eauto.
Qed.

Lemma resume_ports c offer q w r next obs :
  region_ports c q = true ->
  (forall t v o, next t v = Some o -> conforms c o) ->
  resume (run_region offer w r q) next = Some obs -> conforms c obs.
Proof.
  intros C K. unfold resume.
  destruct (run_region _ _ _ _) as [[t v spent|rep]|] eqn:R; try discriminate.
  - destruct (next _ _) eqn:E; [|discriminate]. intro H. injection H as <-.
    apply prior_releases. exact (K _ _ _ E).
  - intro H. injection H as <-. exact (region_ports_sound _ _ _ _ _ _ C R).
Qed.

Lemma loop_ports_sound c offer q k w r obs :
  loop_ports c q = true -> run_dynamic offer k w r q = Some obs -> conforms c obs.
Proof.
  unfold loop_ports, run_dynamic. rewrite !andb_true_iff. intros [[A B] C].
  apply resume_ports; [exact A|]. induction k as [|n IH]; intros t v o E; cbn [visits] in E.
  - injection E as <-. exact I.
  - destruct (test_word _ _ _) as [z|]; [|discriminate]. destruct (Z.eqb z 0).
    + exact (region_ports_sound _ _ _ _ _ _ C E).
    + exact (resume_ports _ _ _ _ _ _ _ B IH E).
Qed.

Definition observe_call head obs :=
  match obs with
  | Paused t v spent => Waiting t spent (inventory v head)
  | Completed rep => Finished rep
  end.

Definition straight_proc q : procedure := fun offer _ w ps =>
  option_map (observe_call []) (run_region offer w (arguments ps) q).
Definition loop_proc q head : procedure := fun offer k w ps =>
  option_map (observe_call head) (run_dynamic offer k w (arguments ps) q).

Definition check_straight b c p : option procedure :=
  match check_constructor b (arity c) p with
  | Some q => if region_ports c q then Some (straight_proc q) else None
  | None => None
  end.

Definition check_procedure b c p : option procedure :=
  match check_dynamic b (arity c) p with
  | Some (q,head) => if loop_ports c q then Some (loop_proc q head) else None
  | None => None
  end.

Theorem straight_checked b c p f :
  check_straight b c p = Some f -> implements c f.
Proof.
  unfold check_straight. destruct (check_constructor _ _ _) as [q|] eqn:C; [|discriminate].
  destruct (region_ports _ _) eqn:Shape; [|discriminate]. intro E. injection E as <-.
  intros offer k w ps S Own Len. destruct (arguments_ready _ _ S Own) as [D M].
  rewrite Len in M.
  destruct (proj2 (constructor_from_registers _ _ _ _ C) offer _ _ _ M) as (rep & Run & P & V).
  rewrite <- Len, arguments_inventory in P. exists (Finished rep).
  split; [unfold straight_proc; now rewrite Run|]. constructor; [exact P| |].
  - intros j J N. exact (region_outside _ _ _ _ _ _ J (arguments_hidden _ _ N) Run).
  - exact (conj (region_ports_sound _ _ _ _ _ _ Shape Run) V).
Qed.

Theorem procedure_checked b c p f :
  check_procedure b c p = Some f -> implements c f.
Proof.
  unfold check_procedure. destruct (check_dynamic _ _ _) as [[q head]|] eqn:C; [|discriminate].
  destruct (loop_ports _ _) eqn:Shape; [|discriminate]. intro E. injection E as <-.
  intros offer k w ps S Own Len. destruct (arguments_ready _ _ S Own) as [D M].
  rewrite Len in M.
  destruct (proj2 (proj2 (dynamic_from_registers _ _ _ _ _ C)) offer _ _ _ M k)
    as (A & obs & Run & OK).
  rewrite <- Len, arguments_inventory in OK.
  exists (observe_call head obs). split; [unfold loop_proc; now rewrite Run|].
  assert (F : outside w (after_call (observe_call head obs)) ps).
  { intros j J N. pose proof (dynamic_outside _ _ _ _ _ _ _ J (arguments_hidden _ _ N) Run) as H.
    destruct obs; [exact (proj1 H)|exact H]. }
  destruct obs as [t v spent|rep].
  - destruct OK as (ys & G & Eq & R & B). injection Eq as <-.
    constructor; [exact B|exact F|exact I].
  - destruct OK as [B V]. constructor; [exact B|exact F|].
    exact (conj (loop_ports_sound _ _ _ _ _ _ _ Shape Run) V).
Qed.
