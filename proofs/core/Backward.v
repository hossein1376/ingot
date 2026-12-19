(* Backward may-liveness for a block with a continuation. Both branch
   successors count. The outgoing list names externally observed locals. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops.
Import ListNotations.
Open Scope nat_scope.

(* The same transfer applies to any instruction with one destination. *)
Definition live_inputs (args : list local) dst out :=
  args ++ match dst with
          | Some d => remove Nat.eq_dec d out
          | None => out
          end.

Definition before_command c := live_inputs (operands c) (destination c).

Fixpoint before_flow p out :=
  match p with
  | Skip => out
  | One c => before_command c out
  | Seq l r => before_flow l (before_flow r out)
  | Fork x l r => nodup Nat.eq_dec (x :: before_flow l out ++ before_flow r out)
  end.

(* A syntactic path reads x before redefining it, or passes its current
   value through without redefining it. Moves are uses of their source. *)
Inductive passes (x : local) : flow -> Prop :=
| passes_skip : passes x Skip
| passes_one c : destination c <> Some x -> passes x (One c)
| passes_seq l r : passes x l -> passes x r -> passes x (Seq l r)
| passes_left y l r : passes x l -> passes x (Fork y l r)
| passes_right y l r : passes x r -> passes x (Fork y l r).

Inductive reads (x : local) : flow -> Prop :=
| reads_one c : In x (operands c) -> reads x (One c)
| reads_first l r : reads x l -> reads x (Seq l r)
| reads_second l r : passes x l -> reads x r -> reads x (Seq l r)
| reads_test l r : reads x (Fork x l r)
| reads_left y l r : reads x l -> reads x (Fork y l r)
| reads_right y l r : reads x r -> reads x (Fork y l r).

Lemma live_inputs_spec x args dst out :
  In x (live_inputs args dst out) <->
  In x args \/ (dst <> Some x /\ In x out).
Proof.
  unfold live_inputs. rewrite in_app_iff. destruct dst as [d|].
  - split.
    + intros [I|I]; [now left|]. apply in_remove in I. intuition congruence.
    + intros [I|[N I]]; [now left|]. right. apply in_in_remove; [intros ->; apply N; reflexivity|exact I].
  - intuition discriminate.
Qed.

Lemma before_one x c out :
  In x (before_command c out) <->
  In x (operands c) \/ (destination c <> Some x /\ In x out).
Proof. apply live_inputs_spec. Qed.

Theorem before_exact x p out :
  In x (before_flow p out) <-> reads x p \/ (passes x p /\ In x out).
Proof.
  revert out. induction p as [|c|l L r R|y l L r R]; intro out; cbn [before_flow].
  - split; [auto using passes_skip|]. intros [U|[_ I]]; [inversion U|exact I].
  - rewrite before_one. split; [intuition auto using reads_one, passes_one|].
    intros [U|[U I]]; inversion U; auto.
  - rewrite L, R. split.
    + intuition eauto using reads_first, reads_second, passes_seq.
    + intros [U|[U I]]; inversion U; subst; auto.
  - rewrite nodup_In. cbn [In]. rewrite in_app_iff, L, R. split.
    + intros [->|[[U|[P I]]|[U|[P I]]]]; eauto using reads_test,
        reads_left, reads_right, passes_left, passes_right.
    + intros [U|[U I]]; inversion U; subst; auto.
Qed.

Definition live_header p out :=
  nodup Nat.eq_dec
    (guard p :: before_flow (after p) out ++ before_flow (body p) []).

Definition live_step p out back :=
  guard p :: before_flow (after p) out ++ before_flow (body p) back.

(* Any finite number of complete trips can precede the first use. *)
Inductive loop_use (p : loop) (out : list local) (x : local) : Prop :=
| use_guard : x = guard p -> loop_use p out x
| use_exit : reads x (after p) -> loop_use p out x
| use_result : passes x (after p) -> In x out -> loop_use p out x
| use_body : reads x (body p) -> loop_use p out x
| use_next : passes x (body p) -> loop_use p out x -> loop_use p out x.

Theorem header_exact p out x :
  In x (live_header p out) <-> loop_use p out x.
Proof.
  unfold live_header. rewrite nodup_In. cbn [In].
  rewrite in_app_iff, !before_exact. cbn [In]. split.
  - intros [E|[[U|[P I]]|[U|[P I]]]]; eauto using use_guard, use_exit, use_result, use_body.
    contradiction.
  - intro U. induction U; auto.
Qed.

(* The back edge passes local names unchanged. A use propagated around
   that edge was already required by a guard, body, exit or result. *)
Theorem header_fixed p out x :
  In x (live_header p out) <-> In x (live_step p out (live_header p out)).
Proof.
  unfold live_step, live_header. rewrite !nodup_In. cbn [In].
  rewrite !in_app_iff, !before_exact, nodup_In. cbn [In]. rewrite in_app_iff, !before_exact.
  cbn [In]. tauto.
Qed.

Theorem header_least p out back :
  incl (live_step p out back) back -> incl (live_header p out) back.
Proof.
  intros F x U. apply F. unfold live_header in U. rewrite nodup_In in U.
  unfold live_step. cbn [In] in *. rewrite in_app_iff, !before_exact in U |- *.
  cbn [In] in U. tauto.
Qed.

Definition protected (A : summary) (live : list local) :=
  flat_map (origin_set A) live.

Theorem protected_at_header A p out o :
  In o (protected A (live_header p out)) <->
  exists x, loop_use p out x /\ In o (origin_set A x).
Proof.
  unfold protected. rewrite in_flat_map. split; intros (x & H & I);
    exists x; rewrite header_exact in *; auto.
Qed.

Theorem protected_at_join A B live o :
  In o (protected (merge A B) live) <->
  In o (protected A live) \/ In o (protected B live).
Proof.
  unfold protected. rewrite !in_flat_map. split.
  - intros (x & I & O). apply merged_origins in O as [O|O]; [left|right]; eauto.
  - intros [(x & I & O)|(x & I & O)]; exists x; rewrite merged_origins; auto.
Qed.

(* A chain has one loan at each positive depth. Its deepest needed
   holder protects the whole path back to the owner. *)
Definition height_at (i : root) f :=
  match f with Points j p _ _ => if i =? j then length p else 0 | _ => 0 end.
Definition keep_depth (A : summary) live i :=
  fold_right Nat.max 0 (map (height_at i) (flat_map A live)).

Theorem keep_depth_spec A live i d :
  keep_depth A live i <= d <->
  forall x p n s, In x live -> In (Points i p n s) (A x) -> length p <= d.
Proof.
  assert (M : forall l, fold_right Nat.max 0 l <= d <-> forall v, In v l -> v <= d).
  { induction l as [|a l IH]; cbn [fold_right In]; [intuition lia|].
    rewrite Nat.max_lub_iff, IH. split.
    - intros [H K] v [<-|I]; auto.
    - intro H. split; auto. }
  unfold keep_depth. rewrite M. split.
  - intros B x p n s X I. apply B. apply in_map_iff.
    exists (Points i p n s). split; [cbn [height_at]; now rewrite Nat.eqb_refl|].
    apply in_flat_map. eauto.
  - intros H v I. apply in_map_iff in I as ([| |j p n s] & <- & J); try apply Nat.le_0_l.
    cbn [height_at]. destruct (i =? j) eqn:E; [|lia].
    apply Nat.eqb_eq in E. subst j. apply in_flat_map in J as (x & X & K). eauto.
Qed.

Corollary needed_depth A live i x p n s :
  In x live -> In (Points i p n s) (A x) -> length p <= keep_depth A live i.
Proof. exact (proj1 (keep_depth_spec A live i _) (Nat.le_refl _) x p n s). Qed.

Theorem future_alias_kept A p out x i q n s :
  loop_use p out x -> In (Points i q n s) (A x) ->
  length q <= keep_depth A (live_header p out) i.
Proof. intros U H. apply header_exact in U. eapply needed_depth; eauto. Qed.
