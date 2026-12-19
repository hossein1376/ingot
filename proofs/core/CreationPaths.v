(* Check ownership on every finite syntactic exit path, independently
   of the guard values and allocation proposals that select the path. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import CoreValues JoinCheck JoinFlow Obligations LinearExit LinearPaths
  Funding Regions Dynamic.
Import ListNotations.
Open Scope nat_scope.


Inductive segment :=
| Commands (cs : list command)
| Birth (d : local).

(* None reaches the loop test. Some routes ends the invocation. *)
Inductive follows : region flow -> list segment -> option routes -> Prop :=
| reaches_test p a : path p a -> follows (Continue p) [Commands a] None
| reaches_exit e a xs : terminal_path e a xs -> follows (Stop e) [Commands a] (Some xs)
| precedes p q a b endpt :
    path p a -> follows q b endpt -> follows (ThenDo p q) (Commands a :: b) endpt
| either_left x l r a endpt : follows l a endpt -> follows (Either x l r) a endpt
| either_right x l r a endpt : follows r a endpt -> follows (Either x l r) a endpt
| new_success d z l r a endpt :
    follows l a endpt -> follows (TryNew d z l r) (Birth d :: a) endpt
| new_failure d z l r a endpt :
    follows r a endpt -> follows (TryNew d z l r) a endpt.

(* Each dynamic occurrence must have exactly one use of the new owner
   in the suffix. Check multiplicity before removing its demand. *)
Definition pay_birth d (xs : demands) :=
  if count_occ Nat.eq_dec xs d =? 1 then Some (remove Nat.eq_dec d xs) else None.

Fixpoint settle events (out : demands) :=
  match events with
  | [] => Some out
  | e :: tail =>
      match settle tail out with
      | None => None
      | Some mid => match e with Commands cs => trace_back cs mid | Birth d => pay_birth d mid end
      end
  end.

Lemma remove_perm d (xs ys : demands) :
  Permutation xs ys -> Permutation (remove Nat.eq_dec d xs) (remove Nat.eq_dec d ys).
Proof.
  intro P. induction P; cbn [remove].
  - reflexivity.
  - destruct (Nat.eq_dec _ _); auto.
  - repeat destruct (Nat.eq_dec _ _); auto using perm_swap.
  - now transitivity (remove Nat.eq_dec d l').
Qed.

Lemma birth_paid d yes no ys :
  new_demand d yes no = true -> Permutation yes ys ->
  exists zs, pay_birth d ys = Some zs /\ Permutation no zs.
Proof.
  intros Due P. destruct (success_demand _ _ _ Due) as [N Q].
  assert (R : Permutation (d::no) ys) by (etransitivity; [symmetry; exact Q|exact P]).
  unfold pay_birth. rewrite <- (proj1 (Permutation_count_occ Nat.eq_dec _ _) R d).
  cbn [count_occ]. destruct (Nat.eq_dec d d); [|contradiction].
  rewrite (proj1 (count_occ_not_In Nat.eq_dec _ _) N).
  eexists. split; [reflexivity|].
  apply (remove_perm d) in R. cbn [remove] in R.
  destruct (Nat.eq_dec d d); [|contradiction]. now rewrite notin_remove in R by exact N.
Qed.

Definition suffix (endpt : option routes) (out : option demands) ys :=
  match endpt with
  | Some xs => ys = map fst xs
  | None => exists head, out = Some head /\ Permutation head ys
  end.

Theorem follows_paid p events endpt :
  follows p events endpt ->
  forall out pre, demands_of p out = Some pre ->
  match endpt with None => out <> None | Some _ => True end /\
  forall ys, suffix endpt out ys ->
    exists zs, settle events ys = Some zs /\ Permutation pre zs.
Proof.
  intro Route. induction Route as
    [p a P|e a xs E|p q a b ep P _ IH|x l r a ep _ IH|x l r a ep _ IH|
     d z l r a ep _ IH|d z l r a ep _ IH];
    intros out pre C; cbn [demands_of] in C.
  - destruct out as [head|]; [|discriminate]. split; [discriminate|].
    intros ys (h & K & Same). injection K as <-.
    exact (path_requirements _ _ _ _ P C _ Same).
  - split; [exact I|]. intros ys H. unfold suffix in H. subst ys.
    exact (terminal_requirements _ _ _ _ E C).
  - destruct (demands_of _ _) as [mid|] eqn:H; [|discriminate].
    destruct (IH _ _ H) as [Valid Back]. split; [exact Valid|].
    intros ys Y. destruct (Back ys Y) as (zs & Z & Same).
    cbn [settle]. rewrite Z. exact (path_requirements _ _ _ _ P C _ Same).
  - destruct (demands_of l _) eqn:H; [|discriminate].
    destruct (demands_of r _); [|discriminate]. destruct (agree _ _); [|discriminate].
    injection C as <-. exact (IH _ _ H).
  - destruct (demands_of l _); [|discriminate].
    destruct (demands_of r _) eqn:H; [|discriminate].
    destruct (agree _ _) eqn:Same; [|discriminate]. injection C as <-.
    destruct (IH _ _ H) as [Valid Back]. split; [exact Valid|].
    intros ys Y. destruct (Back ys Y) as (zs & Z & Q).
    exists zs. split; [exact Z|]. etransitivity; [exact (agree_perm _ _ Same)|exact Q].
  - destruct (demands_of l _) eqn:H; [|discriminate].
    destruct (demands_of r _); [|discriminate].
    destruct (new_demand _ _ _) eqn:Due; [|discriminate]. injection C as <-.
    destruct (IH _ _ H) as [Valid Back]. split; [exact Valid|].
    intros ys Y. destruct (Back ys Y) as (zs & Z & Q).
    cbn [settle]. rewrite Z. exact (birth_paid _ _ _ _ Due Q).
  - destruct (demands_of l _); [|discriminate].
    destruct (demands_of r _) eqn:H; [|discriminate].
    destruct (new_demand _ _ _); [|discriminate]. injection C as <-. exact (IH _ _ H).
Qed.

Inductive from_test (p : dynamic flow) (xs : routes) : list segment -> Prop :=
| test_zero a : follows (finish_loop p) a (Some xs) -> from_test p xs a
| body_exit a : follows (trip p) a (Some xs) -> from_test p xs a
| back_edge a b : follows (trip p) a None -> from_test p xs b -> from_test p xs (a ++ b).

Inductive exit_path (p : dynamic flow) (xs : routes) : list segment -> Prop :=
| entry_exit a : follows (enter p) a (Some xs) -> exit_path p xs a
| entry_test a b : follows (enter p) a None -> from_test p xs b -> exit_path p xs (a ++ b).

Lemma settle_append a b out mid :
  settle b out = Some mid -> settle (a ++ b) out = settle a mid.
Proof.
  intro E. induction a as [|e a IH]; [exact E|]. cbn [app settle]. now rewrite IH.
Qed.

Lemma settle_as p a ep out pre expected ys :
  follows p a ep -> demands_of p out = Some pre -> agree expected pre = true ->
  suffix ep out ys -> exists zs, settle a ys = Some zs /\ Permutation expected zs.
Proof.
  intros Route Req Same Y.
  destruct (proj2 (follows_paid _ _ _ Route _ _ Req) ys Y) as (zs & Z & Q).
  exists zs. split; [exact Z|]. etransitivity; [exact (agree_perm _ _ Same)|exact Q].
Qed.

Theorem every_creation_path b count p q head xs events :
  check_dynamic b count p = Some (q,head) -> exit_path p xs events ->
  exists zs, settle events (map fst xs) = Some zs /\ Permutation (seq 0 count) zs.
Proof.
  intros C Route.
  destruct (required_spec _ _ _ (proj1 (proj2 (dynamic_sound _ _ _ _ _ C))))
    as (Last & back & pre & Body & Pre & Same & Init).
  destruct Route as [a Start|a u Start Visits].
  - exact (settle_as _ _ _ _ _ _ _ Start Pre Init eq_refl).
  - assert (Paid : exists mid, settle u (map fst xs) = Some mid /\ Permutation head mid).
    { induction Visits as [v Exit|v StopEarly|v w Again _ IH].
      - exact (proj2 (follows_paid _ _ _ Exit _ _ Last) _ eq_refl).
      - exact (settle_as _ _ _ _ _ _ _ StopEarly Body Same eq_refl).
      - destruct IH as (mid & E & P). rewrite (settle_append _ _ _ _ E).
        eapply settle_as; [exact Again|exact Body|exact Same|]. now exists head. }
    destruct Paid as (mid & E & P). rewrite (settle_append _ _ _ _ E).
    eapply settle_as; [exact Start|exact Pre|exact Init|]. now exists head.
Qed.

Theorem constructor_path b count p q xs events :
  check_constructor b count p = Some q -> follows p events (Some xs) ->
  exists zs, settle events (map fst xs) = Some zs /\ Permutation (seq 0 count) zs.
Proof.
  unfold check_constructor. destruct (demands_of _ _) eqn:Req; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [_ Init].
  intros _ Route. exact (settle_as _ _ _ _ _ _ _ Route Req Init eq_refl).
Qed.
