(* Structured acyclic control flow. Seq (Fork ...) suffix contains a
   single copy of the suffix, checked once against a pointwise join. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Machine Frames CoreValues Checker JoinFacts JoinEffects JoinCheck.
Import ListNotations.
Open Scope nat_scope.

Inductive flow :=
| Skip
| One (c : command)
| Seq (before after : flow)
| Fork (condition : local) (yes no : flow).

Fixpoint run_flow w (r : registers) p : option (world * registers) :=
  match p with
  | Skip => Some (w,r)
  | One c => run_command w r c
  | Seq l q =>
      match run_flow w r l with Some (t,v) => run_flow t v q | None => None end
  | Fork x l q =>
      match r x with
      | Some (Number z) =>
          if Z.eqb z 0 then run_flow w r l else run_flow w r q
      | _ => None
      end
  end.

(* Both the exact and the finite checker use the same control flow.
   The latter renames loans after each instruction. *)
Section Analysis.
Variable check_one : summary -> command -> option summary.

Fixpoint analyze_with (G : summary) p : option summary :=
  match p with
  | Skip => Some G
  | One c => check_one G c
  | Seq l r =>
      match analyze_with G l with Some H => analyze_with H r | None => None end
  | Fork x l r =>
      if allowed (G x) number_only then
        match analyze_with G l, analyze_with G r with
        | Some L, Some R => Some (merge L R)
        | _, _ => None
        end
      else None
  end.

Variable rel : summary -> world -> registers -> Prop.
Hypothesis one_ok : forall G w r c H,
  rel G w r -> check_one G c = Some H ->
  exists t v, run_command w r c = Some (t,v) /\ steps w t /\ rel H t v.
Hypothesis number_ok : forall G w r x,
  rel G w r -> allowed (G x) number_only = true ->
  exists z, r x = Some (Number z) /\ i64 z.
Hypothesis more_ok : forall G H w r,
  includes G H -> rel G w r -> rel H w r.

Theorem analysis_sound p G H w r :
  rel G w r -> analyze_with G p = Some H ->
  exists t v, run_flow w r p = Some (t,v) /\ steps w t /\ rel H t v.
Proof.
  revert G H w r. induction p as [|c|l L q Q|x l L q Q];
    intros G H w r M E; cbn [analyze_with] in E; cbn [run_flow].
  - injection E as <-. exists w,r. split; [reflexivity|]. split; [constructor|exact M].
  - exact (one_ok _ _ _ _ _ M E).
  - destruct (analyze_with G l) as [B|] eqn:A; [|discriminate].
    destruct (L _ _ _ _ M A) as (t & v & Run & S & T). rewrite Run.
    destruct (Q _ _ _ _ T E) as (h & f & R & U & V).
    exists h,f. exact (conj R (conj (steps_compose _ _ _ S U) V)).
  - destruct (allowed _ _) eqn:C; [|discriminate].
    destruct (analyze_with G l) as [A|] eqn:Y; [|discriminate].
    destruct (analyze_with G q) as [B|] eqn:N; [|discriminate]. injection E as <-.
    destruct (number_ok _ _ _ _ M C) as (z & Z & _). rewrite Z.
    destruct (Z.eqb z 0).
    + destruct (L _ _ _ _ M Y) as (t & v & Run & S & T).
      exists t,v. exact (conj Run (conj S (more_ok _ _ _ _ (merge_left A B) T))).
    + destruct (Q _ _ _ _ M N) as (t & v & Run & S & T).
      exists t,v. exact (conj Run (conj S (more_ok _ _ _ _ (merge_right A B) T))).
Qed.

End Analysis.

Definition analyze := analyze_with transfer.

Theorem flow_sound D p G H w r :
  models D G w r -> analyze G p = Some H ->
  exists t v, run_flow w r p = Some (t,v) /\ steps w t /\ models D H t v.
Proof.
  exact (analysis_sound transfer (models D) (transfer_sound D)
    (number_case D) (weaken D) p G H w r).
Qed.

(* No assumption about which predecessor, pre-branch input or test value.
   The two incoming worlds may even have different concrete layouts. *)
Theorem after_join_sound L R p H :
  analyze (merge L R) p = Some H ->
  forall D w r, models D L w r \/ models D R w r ->
  exists t v, run_flow w r p = Some (t,v) /\ steps w t /\ models D H t v.
Proof.
  intros E D w r [A|A]; apply (flow_sound D p (merge L R) H w r); try exact E.
  - exact (weaken _ _ _ _ _ (merge_left _ _) A).
  - exact (weaken _ _ _ _ _ (merge_right _ _) A).
Qed.

Corollary operation_after_join L R c H :
  transfer (merge L R) c = Some H ->
  forall D w r, models D L w r \/ models D R w r ->
  exists t v, run_command w r c = Some (t,v) /\ steps w t /\ models D H t v.
Proof. exact (after_join_sound L R (One c) H). Qed.

(* Any finite collection of initially owned words. Their root numbers
   are input positions. No assumption identifies a root with its slot. *)
Definition inputs (count : nat) : summary :=
  fun x => if x <? count then [Points x [] 1 []] else [Unavailable].
Definition initial_regs D (count : nat) : registers :=
  fun x => if x <? count then Some (Handle (slot D x) (addr D x) 0) else None.
Definition inputs_ready D (count : nat) w :=
  safe w /\ forall i, i < count -> frame w (slot D i) (addr D i) 1 [].

Lemma inputs_model D count w :
  inputs_ready D count w -> models D (inputs count) w (initial_regs D count).
Proof.
  intros [W F]. split; [exact W|]. intro x. unfold inputs, initial_regs.
  destruct (x <? count) eqn:E.
  - apply Nat.ltb_lt in E. exists (Points x [] 1 []). split; [now left|].
    split; [reflexivity|]. split; [now exists []|exact (F _ E)].
  - exists Unavailable. split; [now left|exact I].
Qed.
Theorem multi_sound count p H :
  analyze (inputs count) p = Some H ->
  forall D w, inputs_ready D count w ->
  exists t v, run_flow w (initial_regs D count) p = Some (t,v) /\
    steps w t /\ safe t /\ models D H t v.
Proof.
  intros E D w R. destruct (flow_sound D p _ _ _ _ (inputs_model _ _ _ R) E)
    as (t & v & Run & S & T).
  exists t,v. exact (conj Run (conj S (conj (proj1 T) T))).
Qed.

Definition operands c :=
  match c with Plain i => uses i | Close x | EndScope x | Destroy x => [x] end.
Definition destination c :=
  match c with Plain i => defines i | _ => None end.

Lemma allowed_init ts test : allowed ts test = true -> status ts = Init.
Proof.
  unfold allowed, all_init. rewrite andb_true_iff.
  destruct (status ts); intuition discriminate.
Qed.
Lemma empty_moved ts : all_moved ts = true -> status ts = Moved.
Proof. unfold all_moved. destruct (status ts); intuition discriminate. Qed.

(* Maybe cannot be silently read or overwritten on a subset of paths. *)
Theorem transfer_states G c H :
  transfer G c = Some H ->
  (forall x, In x (operands c) -> status (G x) = Init) /\
  (forall x, destination c = Some x -> status (G x) = Moved).
Proof.
  intro E. destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [transfer] in E; try discriminate;
    repeat match type of E with
    | context [if ?b then _ else _] => destruct b eqn:?; [|discriminate]
    end;
    repeat match goal with
    | T : _ && _ = true |- _ => apply andb_true_iff in T as [? ?]
    | T : allowed _ _ = true |- _ => apply allowed_init in T
    | T : all_moved _ = true |- _ => apply empty_moved in T
    end;
    cbn [operands destination uses defines root_of In];
    intuition congruence.
Qed.

Lemma init_incoming L R x :
  status (merge L R x) = Init -> status (L x) <> Bottom -> status (R x) <> Bottom ->
  status (L x) = Init /\ status (R x) = Init.
Proof.
  rewrite merged_moves. destruct (status (L x)), (status (R x)); intuition discriminate.
Qed.
