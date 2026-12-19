(* Structured blocks with fallible allocation. Continue reaches the
   next loop test. Stop selects a terminal continuation, even inside
   the loop. Both outcomes of TryNew are checked before execution. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit Linear
  Creation Rebinding Funding.
Import ListNotations.
Open Scope nat_scope.

Inductive region (B : Type) :=
| Continue (tail : B)
| Stop (last : exits B)
| ThenDo (p : B) (rest : region B)
| Either (x : local) (l r : region B)
| TryNew (d : local) (z : Z) (yes no : region B).
Arguments Continue {B}.
Arguments Stop {B}.
Arguments ThenDo {B}.
Arguments Either {B}.
Arguments TryNew {B}.

Fixpoint needs (q : region flow) live :=
  match q with
  | Continue tail => before_flow tail live
  | Stop e => exit_needs e
  | ThenDo p rest => before_flow p (needs rest live)
  | Either x l r => x :: needs l live ++ needs r live
  | TryNew d _ yes no => remove Nat.eq_dec d (needs yes live) ++ needs no live
  end.

(* None as the continuation rules out falling through a terminal region. *)
Fixpoint demands_of (q : region flow) (out : option demands) : option demands :=
  match q with
  | Continue tail =>
      match out with Some xs => require_flow tail xs | None => None end
  | Stop e => require_exits e
  | ThenDo p rest =>
      match demands_of rest out with Some mid => require_flow p mid | None => None end
  | Either _ l r =>
      match demands_of l out, demands_of r out with
      | Some xs, Some ys => if agree xs ys then Some xs else None
      | _, _ => None
      end
  | TryNew d _ yes no =>
      match demands_of yes out, demands_of no out with
      | Some xs, Some ys => if new_demand d xs ys then Some ys else None
      | _, _ => None
      end
  end.

Definition new_ok b (A : summary) d z :=
  (d <? width b) && all_moved (A d) &&
  (-(2^63) <=? z)%Z && (z <? 2^63)%Z.

Lemma new_signed b A d z : new_ok b A d z = true -> i64 z.
Proof. unfold new_ok, i64. now rewrite !andb_true_iff, Z.leb_le, Z.ltb_lt; intuition. Qed.

Definition unreachable : summary := fun _ => [].

Fixpoint analyze_region b live (A : summary) (q : region flow) : option (region block * summary) :=
  match q with
  | Continue tail =>
      match schedule (width b) tail live A with
      | Some (p,H) => Some (Continue p,H)
      | None => None
      end
  | Stop e => option_map (fun f => (Stop f,unreachable)) (check_exits (width b) A e)
  | ThenDo p rest =>
      match schedule (width b) p (needs rest live) A with
      | Some (t,M) =>
          match analyze_region b live M rest with
          | Some (u,H) => Some (ThenDo t u,H)
          | None => None
          end
      | None => None
      end
  | Either x l r =>
      if (x <? width b) && allowed (A x) number_only then
        match analyze_region b live A l, analyze_region b live A r with
        | Some (s,L), Some (t,R) => Some (Either x s t,merge L R)
        | _, _ => None
        end
      else None
  | TryNew d z yes no =>
      if new_ok b A d z then
        match new_root b A with
        | Some i =>
            match analyze_region b live (bind_fresh b A d i) yes, analyze_region b live A no with
            | Some (s,L), Some (t,R) => Some (TryNew d z s t,merge L R)
            | _, _ => None
            end
        | None => None
        end
      else None
  end.

Fixpoint erase_region (q : region block) : region flow :=
  match q with
  | Continue t => Continue (source t)
  | Stop e => Stop (erase_exits e)
  | ThenDo p h => ThenDo (source p) (erase_region h)
  | Either x l r => Either x (erase_region l) (erase_region r)
  | TryNew d z l r => TryNew d z (erase_region l) (erase_region r)
  end.

Theorem region_erases b live A p q H :
  analyze_region b live A p = Some (q,H) -> erase_region q = p.
Proof.
  revert A q H. induction p as [tail|e|p r IH|x l L r R|d z l L r R];
    intros A q H E; cbn [analyze_region] in E.
  - destruct (schedule _ _ _ _) as [[t B]|] eqn:S; [|discriminate].
    injection E as <- _. cbn [erase_region]. now rewrite (schedule_erases _ _ _ _ _ _ S).
  - destruct (check_exits _ _ _) eqn:C; [|discriminate].
    injection E as <- _. cbn [erase_region]. now rewrite (exits_erase _ _ _ _ C).
  - destruct (schedule _ _ _ _) as [[t B]|] eqn:S; [|discriminate].
    destruct (analyze_region _ _ _ _) as [[u U]|] eqn:P; [|discriminate].
    injection E as <- _. cbn [erase_region].
    now rewrite (schedule_erases _ _ _ _ _ _ S), (IH _ _ _ P).
  - destruct (_ && _); [|discriminate].
    destruct (analyze_region _ _ _ l) as [[s B]|] eqn:Y; [|discriminate].
    destruct (analyze_region _ _ _ r) as [[t C]|] eqn:N; [|discriminate].
    injection E as <- _. cbn [erase_region]. now rewrite (L _ _ _ Y), (R _ _ _ N).
  - destruct (new_ok _ _ _ _), (new_root b A); try discriminate.
    destruct (analyze_region _ _ _ l) as [[s B]|] eqn:Y; [|discriminate].
    destruct (analyze_region _ _ _ r) as [[t C]|] eqn:N; [|discriminate].
    injection E as <- _. cbn [erase_region]. now rewrite (L _ _ _ Y), (R _ _ _ N).
Qed.

Definition prepend_ids ids obs :=
  match obs with
  | Paused t v used => Paused t v (ids ++ used)
  | Completed rep => Completed (append_releases ids rep)
  end.

Fixpoint run_region (offer : allocator) w r (q : region block) : option observation :=
  match q with
  | Continue tail =>
      match run_block w r tail with
      | Some (t,v) => Some (Paused t v (releases w r tail))
      | None => None
      end
  | Stop e => option_map Completed (run_exits w r e)
  | ThenDo p rest =>
      match run_block w r p with
      | Some (t,v) => option_map (prepend_ids (releases w r p)) (run_region offer t v rest)
      | None => None
      end
  | Either x l h =>
      match r x with
      | Some (Number z) =>
          if Z.eqb z 0 then run_region offer w r l else run_region offer w r h
      | _ => None
      end
  | TryNew d z yes no =>
      match issue_word offer w z with
      | Some (t,a) => run_region offer t (install r d w a) yes
      | None => run_region offer w r no
      end
  end.

Definition region_ok (out : option demands) B w xs obs :=
  match obs with
  | Paused t v ids =>
      exists next D, out = Some next /\ rank_models D B t v /\
        funded w t ids xs (inventory v next)
  | Completed rep =>
      funded w (final_world rep) (consumed rep) xs (map resource (outgoing rep)) /\
      Forall (deliverable (final_world rep)) (outgoing rep)
  end.

Lemma region_extend out A B w xs ys obs :
  includes A B -> Permutation xs ys ->
  region_ok out A w ys obs -> region_ok out B w xs obs.
Proof.
  intros Sub P. assert (K : forall t ids rest,
    funded w t ids ys rest -> funded w t ids xs rest).
  { intros t ids rest [S F Q]. constructor; [exact S|exact F|].
    etransitivity; [apply Permutation_app_tail; exact P|exact Q]. }
  destruct obs as [t v ids|rep]; cbn [region_ok].
  - intros (next & D & E & M & H). exists next,D. split; [exact E|].
    split; [exact (represent_more _ _ _ _ _ Sub M)|now apply K].
  - intros [H V]. split; [now apply K|exact V].
Qed.

Lemma region_prepend out B w m ids xs ys obs :
  funded w m ids xs ys -> region_ok out B m ys obs ->
  region_ok out B w xs (prepend_ids ids obs).
Proof.
  intros First. destruct obs as [t v done|rep]; cbn [region_ok prepend_ids].
  - intros (next & D & E & M & H). exists next,D. split; [exact E|].
    split; [exact M|exact (funded_compose _ _ _ _ _ _ _ _ First H)].
  - intros [H V]. split; [exact (funded_compose _ _ _ _ _ _ _ _ First H)|exact V].
Qed.

Lemma region_create out B w m xs ys obs :
  funded w m [] xs ys -> region_ok out B m ys obs -> region_ok out B w xs obs.
Proof.
  intros F H. pose proof (region_prepend _ _ _ _ _ _ _ _ F H) as K.
  destruct obs; exact K.
Qed.

Theorem region_sound offer b live p out xs A q B D w r :
  demands_of p out = Some xs ->
  analyze_region b live A p = Some (q,B) ->
  rank_models D A w r ->
  exists obs, run_region offer w r q = Some obs /\ region_ok out B w (inventory r xs) obs.
Proof.
  revert xs A q B D w r.
  induction p as [tail|e|p h IH|x l L h R|d z l L h R];
    intros xs A q B D w r Req C M; cbn [demands_of] in Req; cbn [analyze_region] in C.
  - destruct out as [next|]; [|discriminate].
    destruct (schedule _ _ _ _) as [[t H]|] eqn:P; [|discriminate]. injection C as <- <-.
    destruct (schedule_sound D _ _ _ _ _ _ P _ _ M) as (m & v & E & S & N).
    cbn [run_region]. rewrite E. eexists. split; [reflexivity|].
    exists next,D. split; [reflexivity|]. split; [exact N|].
    rewrite <- (schedule_erases _ _ _ _ _ _ P) in Req.
    exact (no_creation _ _ _ _ _ (block_counter _ _ _ _ _ E)
      (account_block _ _ _ _ _ _ _ (rank_safe _ _ _ _ M) Req E)).
  - destruct (check_exits _ _ _) eqn:P; [|discriminate]. injection C as <- <-.
    destruct (exits_sound _ _ _ _ _ _ _ _ M Req P) as (rep & E & H & V).
    exists (Completed rep). split; [cbn [run_region]; now rewrite E|].
    split; [exact (no_creation _ _ _ _ _ (exits_counter _ _ _ _ E) H)|exact V].
  - destruct (demands_of _ _) as [mid|] eqn:Need; [|discriminate].
    destruct (schedule _ _ _ _) as [[t H]|] eqn:P; [|discriminate].
    destruct (analyze_region _ _ _ _) as [[s G]|] eqn:Q; [|discriminate]. injection C as <- <-.
    destruct (schedule_sound D _ _ _ _ _ _ P _ _ M) as (m & v & E & S & N).
    destruct (IH _ _ _ _ _ _ _ eq_refl Q N) as (obs & Run & V).
    cbn [run_region]. rewrite E, Run. eexists. split; [reflexivity|].
    rewrite <- (schedule_erases _ _ _ _ _ _ P) in Req.
    eapply region_prepend; [|exact V].
    exact (no_creation _ _ _ _ _ (block_counter _ _ _ _ _ E)
      (account_block _ _ _ _ _ _ _ (rank_safe _ _ _ _ M) Req E)).
  - destruct (demands_of l out) as [u|], (demands_of h out) as [v|]; try discriminate.
    destruct (agree u v) eqn:Same; [|discriminate]. injection Req as <-.
    destruct (_ && _) eqn:Test; [|discriminate]. apply andb_true_iff in Test as [_ Test].
    destruct (analyze_region _ _ _ l) as [[s G]|] eqn:Y; [|discriminate].
    destruct (analyze_region _ _ _ h) as [[t H]|] eqn:N; [|discriminate]. injection C as <- <-.
    destruct (rank_number _ _ _ _ _ M Test) as (z & Z & _).
    cbn [run_region]. rewrite Z. destruct (Z.eqb z 0).
    + destruct (L _ _ _ _ _ _ _ eq_refl Y M) as (obs & Run & V).
      exists obs. split; [exact Run|]. eapply region_extend; [apply merge_left|reflexivity|exact V].
    + destruct (R _ _ _ _ _ _ _ eq_refl N M) as (obs & Run & V).
      exists obs. split; [exact Run|]. eapply region_extend; [apply merge_right| |exact V].
      now apply inventory_perm.
  - destruct (demands_of l out) as [u|], (demands_of h out) as [v|]; try discriminate.
    destruct (new_demand d u v) eqn:Due; [|discriminate]. injection Req as <-.
    destruct (new_ok _ _ _ _) eqn:OK; [|discriminate].
    destruct (new_root _ _) as [i|] eqn:Name; [|discriminate].
    destruct (analyze_region _ _ _ l) as [[s G]|] eqn:Y; [|discriminate].
    destruct (analyze_region _ _ _ h) as [[t H]|] eqn:N; [|discriminate]. injection C as <- <-.
    cbn [run_region]. destruct (issue_word offer w z) as [[m a]|] eqn:Issue.
    + destruct (issue_success _ _ _ _ _ (rank_safe _ _ _ _ M) (new_signed _ _ _ _ OK) Issue)
        as (Fresh & S & F & Old).
      pose proof (bind_fresh_sound _ _ _ _ _ _ _ d _ M Name F Old) as New.
      destruct (L _ _ _ _ _ _ _ eq_refl Y New) as (obs & Run & V).
      exists obs. split; [exact Run|].
      eapply region_extend; [apply merge_left|reflexivity|].
      exact (region_create _ _ _ _ _ _ _ (fund_success _ _ _ _ r _ a Due S Fresh) V).
    + destruct (R _ _ _ _ _ _ _ eq_refl N M) as (obs & Run & V).
      exists obs. split; [exact Run|]. eapply region_extend; [apply merge_right|reflexivity|exact V].
Qed.
