(* A plan contains static name lists and original operations. Choosing
   an edge selects the next point's cleanup, never an arbitrary set. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions.
Import ListNotations.
Open Scope nat_scope.

Inductive annotation :=
| Cleanup (live : list local)
| Perform (op : view_op).

Definition node_plan D pc n := [Cleanup (at_pc D pc); Perform (action n)].
Definition tail_plan n :=
  match edges n with [] => [Cleanup []] | _ => [] end.

(* A finite observation may pause inside a loop. Only a real return
   triggers the terminal cleanup. *)
Fixpoint emit (p : graph) D (pcs : list nat) : option (list annotation) :=
  match pcs with
  | [] => Some []
  | pc::rest =>
      match nth_error p pc with
      | None => None
      | Some n =>
          match rest with
          | [] => Some (node_plan D pc n ++ tail_plan n)
          | next::_ =>
              if existsb (Nat.eqb next) (edges n)
              then option_map (app (node_plan D pc n)) (emit p D rest)
              else None
          end
      end
  end.
Definition schedule p := emit p (live_views p).

Section Paths.
Context {A : Type}.
Implicit Types (l y : vector A) (r : bindings).

Fixpoint permissions l b r plan : option (receiver_state * bindings) :=
  match plan with
  | [] => Some (b,r)
  | a::rest =>
      let step := match a with
                  | Cleanup live => prepare_views b r live
                  | Perform op => check_action l b r op
                  end in
      match step with
      | Some (c,s) => permissions l c s rest
      | None => None
      end
  end.

Lemma permissions_app l b r first second c s :
  permissions l b r first = Some (c,s) ->
  permissions l b r (first ++ second) = permissions l c s second.
Proof.
  revert b r. induction first as [|a rest IH]; intros b r; cbn [app permissions].
  - intro E. now injection E as <- <-.
  - destruct a as [live|op].
    + destruct (prepare_views _ _ _) as [[d t]|]; [apply IH|discriminate].
    + destruct (check_action _ _ _ _) as [[d t]|]; [apply IH|discriminate].
Qed.

Section Execution.
Context {describe : A -> aggregate bundle} (edit : payload_update describe).

Fixpoint execute_views y b r plan : option (vector A * receiver_state * bindings) :=
  match plan with
  | [] => Some (y,b,r)
  | Cleanup live::rest =>
      match prepare_views b r live with
      | Some (c,s) => execute_views y c s rest
      | None => None
      end
  | Perform op::rest =>
      match run_action edit y b r op with
      | Some (z,c,s) => execute_views z c s rest
      | None => None
      end
  end.

Theorem plan_sound plan l y b r w f xs c s :
  same_header l y -> ready y b r -> list_rep describe w f y xs ->
  permissions l b r plan = Some (c,s) ->
  (forall h, stale b h -> stale c h) /\
  exists z, execute_views y b r plan = Some (z,c,s) /\ ready z c s /\
    preserves_slots (describe:=describe) w f y xs z.
Proof.
  revert y b r xs. induction plan as [|[live|op] rest IH]; intros y b r xs H V R;
    cbn [permissions execute_views].
  - intro E. injection E as <- <-. split; [auto|]. exists y.
    split; [reflexivity|]. split; [exact V|]. split; [repeat split|exists xs; auto].
  - destruct (prepare_views _ _ _) as [[d t]|] eqn:P; [|discriminate].
    destruct (prepare_sound _ _ _ _ _ _ V P) as (_ & _ & U & Frame).
    intro E. destruct (IH _ _ _ _ H U R E) as [K Run]. split; [auto|exact Run].
  - destruct (check_action _ _ _ _) as [[d t]|] eqn:C; [|discriminate].
    destruct (action_sound edit _ _ _ _ _ _ _ _ _ _ H V R C)
      as (Frame & z & Run & U & Header & ys & Rep & Claims).
    rewrite Run. assert (G : same_header l z) by (unfold same_header in *; intuition congruence).
    intro E. destruct (IH _ _ _ _ G U Rep E) as (K & v & Done & W & Head & zs & Final & Bill).
    split; [auto|]. exists v. split; [exact Done|]. split; [exact W|]. split.
    + unfold same_header in *. intuition congruence.
    + exists zs. split; [exact Final|now rewrite Bill].
Qed.
End Execution.

(* A proof of the invariant covers all branches and arbitrarily many
   returns to the same header. It is a predicate on permissions only. *)
Definition view_invariant := nat -> receiver_state -> bindings -> Prop.

Definition inductive_views l p (Inv : view_invariant) :=
  forall pc b r, Inv pc b r ->
    exists n c s, nth_error p pc = Some n /\
      permissions l b r (node_plan (live_views p) pc n) = Some (c,s) /\
      (forall q, In q (edges n) -> Inv q c s) /\
      (edges n = [] -> exists d t, permissions l c s [Cleanup []] = Some (d,t)).

Theorem certified_paths l p Inv :
  inductive_views l p Inv ->
  forall pcs pc b r plan, Inv pc b r -> schedule p (pc::pcs) = Some plan ->
    exists c s, permissions l b r plan = Some (c,s).
Proof.
  intros Valid pcs. induction pcs as [|next rest IH]; intros pc b r plan I P;
    destruct (Valid _ _ _ I) as (n & c & s & N & E & Step & Exit);
    unfold schedule in P; cbn [emit] in P; rewrite N in P.
  - injection P as <-.
    change (exists d t, permissions l b r (node_plan (live_views p) pc n ++ tail_plan n) = Some (d,t)).
    rewrite (permissions_app _ _ _ _ _ _ _ E).
    unfold tail_plan. destruct (edges n) eqn:K; [now apply Exit|]. exists c,s. reflexivity.
  - destruct (existsb _ _) eqn:Edge; [|discriminate].
    apply existsb_exists in Edge as (q & Q & Eq). apply Nat.eqb_eq in Eq. subst q.
    change (option_map (app (node_plan (live_views p) pc n)) (schedule p (next::rest)) = Some plan) in P.
    destruct (schedule _ _) as [tail|] eqn:F; [|discriminate]. injection P as <-.
    change (exists d t, permissions l b r (node_plan (live_views p) pc n ++ tail) = Some (d,t)).
    rewrite (permissions_app _ _ _ _ _ _ _ E).
    exact (IH next c s tail (Step _ Q) F).
Qed.
End Paths.

Theorem collection_paths {A} {describe : A -> aggregate bundle} (edit : payload_update describe)
    l p Inv pc b r w f xs :
  ready l b r -> list_rep describe w f l xs -> inductive_views l p Inv -> Inv pc b r ->
  forall pcs plan, schedule p (pc::pcs) = Some plan ->
  exists z c s, execute_views edit l b r plan = Some (z,c,s) /\
    ready z c s /\ preserves_slots (describe:=describe) w f l xs z /\
    (forall h, stale b h -> stale c h).
Proof.
  intros V Rep C I pcs plan Run.
  destruct (certified_paths _ _ _ C _ _ _ _ _ I Run) as (c & s & E).
  destruct (plan_sound edit _ l l _ _ _ _ _ _ _ ltac:(repeat split) V Rep E)
    as (Frame & z & F & U & K).
  exists z,c,s. auto.
Qed.

Theorem return_restores {A} (l : vector A) b r :
  ready l b r ->
  exists c s, permissions l b r [Cleanup []] = Some (c,s) /\ idle_receiver c = true /\
    (forall a, s a = None) /\ (forall h x, held b h x -> stale c h).
Proof.
  intro V. pose proof (book_ok _ _ (valid_tree _ _ _ V)) as B.
  destruct (trim_total b r [] B) as (c & E & T). exists c,(forget_dead r []).
  split; [cbn [permissions]; unfold prepare_views; now rewrite E|].
  split; [apply (owner_available T (all_tracked _ _ _ V)); intros; contradiction|].
  split; [intro a; reflexivity|]. intros h x X. apply (trim_expires T h x B X).
  rewrite <- not_true_iff_false,mark_exact. destruct X as (_ & N & _ & J).
  intros [Z|(y & _ & I & _)]; [congruence|contradiction].
Qed.
