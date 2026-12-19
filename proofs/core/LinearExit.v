(* Each exit can have different cleanup, return values and recipients.
   A handoff moves an unborrowed owner out of the invocation. There are
   no sender registers in a completed report. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop.
Import ListNotations.
Open Scope nat_scope.

Inductive exit_kind := Success | Failure.
Inductive recipient := Caller | TransferTo (target : nat).
Definition routes := list (local * recipient).

Record packet := Deliver {
  receiver : recipient;
  resource : alloc_id;
  location : Z
}.
Definition deliverable w p :=
  exists n, frame w (resource p) (location p) n [].

Fixpoint dispatch (r : registers) (xs : routes) :=
  match xs with
  | [] => Some []
  | (x,dest)::rest =>
      match r x, dispatch r rest with
      | Some (Handle k a 0), Some ps => Some (Deliver dest k a :: ps)
      | _, _ => None
      end
  end.

Definition ready_to_send (G : summary) x := allowed (G x) (on_ref can_free).

Lemma ready_owner D G w r x :
  rank_models D G w r -> ready_to_send G x = true ->
  exists k a n, r x = Some (Handle k a 0) /\ frame w k a n [].
Proof.
  intros (A & M & T) H. unfold ready_to_send in H.
  pose proof (back_allowed D A G w r x (on_ref can_free) M T ltac:(prove_invariant_test) H) as B.
  destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & _ & V & _ & F & C).
  destruct p,s; try discriminate. exists (slot D i),(addr D i),n. auto.
Qed.

Theorem dispatch_sound D G w r xs :
  rank_models D G w r -> forallb (ready_to_send G) (map fst xs) = true ->
  exists ps, dispatch r xs = Some ps /\ Forall (deliverable w) ps /\
             inventory r (map fst xs) = map resource ps.
Proof.
  intro M. induction xs as [|[x dest] xs IH].
  - intro. exists []. split; [reflexivity|]. split; constructor.
  - cbn [map fst forallb]. rewrite andb_true_iff. intros [H T].
    destruct (ready_owner _ _ _ _ _ M H) as (k & a & n & X & F).
    destruct (IH T) as (ps & E & V & I). exists (Deliver dest k a :: ps).
    split; [cbn [dispatch]; now rewrite X, E|]. split.
    + constructor; [now exists n|exact V].
    + unfold inventory in *. cbn [flat_map map resource]. rewrite I.
      unfold owned_id. now rewrite X.
Qed.

Inductive exits (B : Type) :=
| Leave (kind : exit_kind) (cleanup : B) (send : routes)
| Select (test : local) (yes no : exits B).
Arguments Leave {B}.
Arguments Select {B}.

Fixpoint exit_needs (e : exits flow) : list local :=
  match e with
  | Leave _ tail xs => before_flow tail (map fst xs)
  | Select x l r => nodup Nat.eq_dec (x :: exit_needs l ++ exit_needs r)
  end.

Fixpoint require_exits (e : exits flow) : option demands :=
  match e with
  | Leave _ tail xs =>
      let out := map fst xs in
      if different out then require_flow tail out else None
  | Select _ l r =>
      match require_exits l, require_exits r with
      | Some A, Some B => if agree A B then Some A else None
      | _, _ => None
      end
  end.

Fixpoint check_exits width (G : summary) (e : exits flow) : option (exits block) :=
  match e with
  | Leave why tail xs =>
      let out := map fst xs in
      match schedule width tail out G with
      | Some (q,H) =>
          if forallb (ready_to_send H) out then Some (Leave why q xs) else None
      | None => None
      end
  | Select x l r =>
      if allowed (G x) number_only then
        match check_exits width G l, check_exits width G r with
        | Some a, Some b => Some (Select x a b)
        | _, _ => None
        end
      else None
  end.

Fixpoint erase_exits (e : exits block) : exits flow :=
  match e with
  | Leave why q xs => Leave why (source q) xs
  | Select x l r => Select x (erase_exits l) (erase_exits r)
  end.

Record report := Report {
  reason : exit_kind;
  final_world : world;
  consumed : list alloc_id;
  outgoing : list packet
}.

Fixpoint run_exits w r (q : exits block) : option report :=
  match q with
  | Leave why tail xs =>
      match run_block w r tail with
      | Some (t,v) => option_map (Report why t (releases w r tail)) (dispatch v xs)
      | None => None
      end
  | Select x l h =>
      match r x with
      | Some (Number z) =>
          if Z.eqb z 0 then run_exits w r l else run_exits w r h
      | _ => None
      end
  end.

Theorem exits_erase width G e q :
  check_exits width G e = Some q -> erase_exits q = e.
Proof.
  revert q. induction e as [why tail xs|x l L h H]; intro q; cbn [check_exits].
  - destruct (schedule _ _ _ _) as [[b B]|] eqn:S; [|discriminate].
    destruct (forallb _ _); [|discriminate]. intro C. injection C as <-.
    cbn [erase_exits]. now rewrite (schedule_erases _ _ _ _ _ _ S).
  - destruct (allowed _ _); [|discriminate].
    destruct (check_exits _ _ l) eqn:Y; [|discriminate].
    destruct (check_exits _ _ h) eqn:N; [|discriminate].
    intro C. injection C as <-. cbn [erase_exits]. now rewrite (L _ eq_refl), (H _ eq_refl).
Qed.

Definition closed_report w xs rep :=
  accounted w (final_world rep) (consumed rep) xs (map resource (outgoing rep)) /\
  Forall (deliverable (final_world rep)) (outgoing rep).

Theorem exits_sound D width G e q xs w r :
  rank_models D G w r -> require_exits e = Some xs ->
  check_exits width G e = Some q ->
  exists rep, run_exits w r q = Some rep /\ closed_report w (inventory r xs) rep.
Proof.
  intro M. revert q xs. induction e as [why tail sends|x l L h H];
    intros q xs Req C; cbn [require_exits] in Req; cbn [check_exits] in C.
  - destruct (different _) eqn:Unique; [|discriminate].
    destruct (schedule _ _ _ _) as [[b B]|] eqn:S; [|discriminate].
    destruct (forallb _ _) eqn:OK; [|discriminate]. injection C as <-.
    destruct (schedule_sound D _ _ _ _ _ _ S _ _ M) as (t & v & Run & _ & T).
    destruct (dispatch_sound D B t v sends T OK) as (ps & Send & Ready & Ids).
    rewrite <- (schedule_erases _ _ _ _ _ _ S) in Req.
    pose proof (account_block _ _ _ _ _ _ _ (rank_safe _ _ _ _ M) Req Run) as P.
    rewrite Ids in P. exists (Report why t (releases w r b) ps).
    split; [cbn [run_exits]; now rewrite Run, Send|]. exact (conj P Ready).
  - destruct (require_exits l) as [a|] eqn:A; [|discriminate].
    destruct (require_exits h) as [b|] eqn:B; [|discriminate].
    destruct (agree a b) eqn:Same; [|discriminate]. injection Req as <-.
    destruct (allowed _ _) eqn:Test; [|discriminate].
    destruct (check_exits width G l) as [u|] eqn:Y; [|discriminate].
    destruct (check_exits width G h) as [v|] eqn:N; [|discriminate]. injection C as <-.
    destruct (rank_number _ _ _ _ _ M Test) as (z & Z & _).
    cbn [run_exits]. rewrite Z. destruct (Z.eqb z 0).
    + exact (L _ _ eq_refl eq_refl).
    + destruct (H _ _ eq_refl eq_refl) as (rep & R & P & F).
      exists rep. split; [exact R|]. split; [|exact F].
      exact (account_reorder _ _ _ _ _ _ _ Same P).
Qed.
