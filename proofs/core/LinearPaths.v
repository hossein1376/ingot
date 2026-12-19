(* Guard-independent path theorem. Pick either branch at each fork and
   any finite sequence of trips, even if no concrete input realizes the
   choices. Trace each terminal demand back to its original local. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops
  Backward Endings Scheduled AutoLoop Obligations Receipts LinearLoop LinearExit Linear.
Import ListNotations.
Open Scope nat_scope.

Inductive path : flow -> list command -> Prop :=
| empty_path : path Skip []
| single_path c : path (One c) [c]
| follow_path l r a b : path l a -> path r b -> path (Seq l r) (a ++ b)
| take_left x l r a : path l a -> path (Fork x l r) a
| take_right x l r a : path r a -> path (Fork x l r) a.

Inductive trips (p : flow) : list command -> Prop :=
| no_trips : trips p []
| more_trips a b : path p a -> trips p b -> trips p (a ++ b).

Inductive terminal_path : exits flow -> list command -> routes -> Prop :=
| reach_leaf why p xs a : path p a -> terminal_path (Leave why p xs) a xs
| exit_left x l r a xs : terminal_path l a xs -> terminal_path (Select x l r) a xs
| exit_right x l r a xs : terminal_path r a xs -> terminal_path (Select x l r) a xs.

Definition complete_path prog commands xs :=
  exists a b c d,
    path (prefix prog) a /\ trips (body (cycle prog)) b /\
    path (after (cycle prog)) c /\ terminal_path (terminals prog) d xs /\
    commands = a ++ b ++ c ++ d.

Fixpoint trace_back commands out :=
  match commands with
  | [] => Some out
  | c::tail =>
      match trace_back tail out with
      | Some mid => require_command c mid
      | None => None
      end
  end.

Lemma trace_append a b out mid :
  trace_back b out = Some mid -> trace_back (a ++ b) out = trace_back a mid.
Proof.
  intro E. induction a as [|c a IH]; [exact E|]. cbn [app trace_back]. now rewrite IH.
Qed.

Lemma reorder_command c xs ys pre :
  Permutation xs ys -> require_command c xs = Some pre ->
  exists pre', require_command c ys = Some pre' /\ Permutation pre pre'.
Proof.
  intros P E. destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [require_command destination defines] in E |- *;
    try match type of E with
    | context [if in_dec _ ?v xs then _ else _] =>
        destruct (in_dec Nat.eq_dec v xs) as [|N]; [discriminate|];
        destruct (in_dec Nat.eq_dec v ys) as [I|];
        [exfalso; exact (N (Permutation_in _ (Permutation_sym P) I))|]
    end;
    injection E as <-; eexists; (split; [reflexivity|]);
    auto using Permutation_map, perm_skip.
Qed.

Lemma path_requirements p cmds out pre :
  path p cmds -> require_flow p out = Some pre ->
  forall ys, Permutation out ys ->
  exists zs, trace_back cmds ys = Some zs /\ Permutation pre zs.
Proof.
  intro Route. revert out pre. induction Route as [|c|l r a b _ L _ R|x l r a _ L|x l r a _ R];
    intros out pre C ys P; cbn [require_flow] in C.
  - injection C as <-. now exists ys.
  - exact (reorder_command _ _ _ _ P C).
  - destruct (require_flow r out) as [mid|] eqn:H; [|discriminate].
    destruct (R _ _ H _ P) as (zs & Z & Same).
    rewrite (trace_append _ _ _ _ Z). exact (L _ _ C _ Same).
  - destruct (require_flow l out) as [A|] eqn:H; [|discriminate].
    destruct (require_flow r out); [|discriminate].
    destruct (agree _ _); [|discriminate]. injection C as <-. exact (L _ _ H _ P).
  - destruct (require_flow l out); [|discriminate].
    destruct (require_flow r out) as [B|] eqn:H; [|discriminate].
    destruct (agree _ _) eqn:X; [|discriminate]. injection C as <-.
    destruct (R _ _ H _ P) as (zs & Z & Q).
    exists zs. split; [exact Z|]. etransitivity; [exact (agree_perm _ _ X)|exact Q].
Qed.

Lemma trips_requirements p cmds head back :
  trips p cmds -> require_flow p head = Some back -> agree head back = true ->
  forall ys, Permutation head ys ->
  exists zs, trace_back cmds ys = Some zs /\ Permutation head zs.
Proof.
  intros Route C Same. induction Route as [|a b Visit _ IH]; intros ys P.
  - now exists ys.
  - destruct (IH _ P) as (mid & E & M). rewrite (trace_append _ _ _ _ E).
    destruct (path_requirements _ _ _ _ Visit C _ M) as (zs & Z & Q).
    exists zs. split; [exact Z|]. etransitivity; [exact (agree_perm _ _ Same)|exact Q].
Qed.

Lemma terminal_requirements e cmds xs req :
  terminal_path e cmds xs -> require_exits e = Some req ->
  exists zs, trace_back cmds (map fst xs) = Some zs /\ Permutation req zs.
Proof.
  intro Route. revert req. induction Route as [why p xs a P|x l r a xs _ L|x l r a xs _ R];
    intros req C; cbn [require_exits] in C.
  - destruct (different _) eqn:U; [|discriminate].
    exact (path_requirements _ _ _ _ P C _ (Permutation_refl _)).
  - destruct (require_exits l); [|discriminate]. destruct (require_exits r); [|discriminate].
    destruct (agree _ _); [|discriminate]. injection C as <-. exact (L _ eq_refl).
  - destruct (require_exits l); [|discriminate]. destruct (require_exits r); [|discriminate].
    destruct (agree _ _) eqn:X; [|discriminate]. injection C as <-.
    destruct (R _ eq_refl) as (zs & Z & Q). exists zs. split; [exact Z|].
    etransitivity; [exact (agree_perm _ _ X)|exact Q].
Qed.

Theorem every_path_linear b count prog code head cmds xs :
  check_linear b count prog = Some (code,head) ->
  complete_path prog cmds xs ->
  exists zs, trace_back cmds (map fst xs) = Some zs /\ Permutation (seq 0 count) zs.
Proof.
  intros C (a & u & c & d & A & Trips & After & Last & ->).
  unfold check_linear in C.
  destruct (require_exits _) as [out|] eqn:Exit; [|discriminate].
  destruct (require_loop _ _ _ _) as [h|] eqn:Loop; [|discriminate].
  unfold require_loop in Loop.
  destruct (require_flow (after _) _) as [hdr|] eqn:Done; [|discriminate].
  destruct (require_flow (body _) _) as [back|] eqn:Body; [|discriminate].
  destruct (require_flow (prefix _) _) as [entry|] eqn:Entry; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [Same Init].
  destruct (terminal_requirements _ _ _ _ Last Exit) as (s & S & P).
  destruct (path_requirements _ _ _ _ After Done _ P) as (t & T & Q).
  destruct (trips_requirements _ _ _ _ Trips Body Same _ Q) as (v & V & R).
  destruct (path_requirements _ _ _ _ A Entry _ R) as (z & Z & W).
  assert (Tail : trace_back (c ++ d) (map fst xs) = Some t)
    by (rewrite (trace_append _ _ _ _ S); exact T).
  assert (Rest : trace_back (u ++ c ++ d) (map fst xs) = Some v)
    by (rewrite (trace_append _ _ _ _ Tail); exact V).
  exists z. split; [rewrite (trace_append _ _ _ _ Rest); exact Z|].
  etransitivity; [exact (agree_perm _ _ Init)|exact W].
Qed.

Theorem direct_path_linear width count pre e q final a d xs :
  check_direct width count pre e = Some (q,final) ->
  path pre a -> terminal_path e d xs ->
  exists zs, trace_back (a ++ d) (map fst xs) = Some zs /\ Permutation (seq 0 count) zs.
Proof.
  unfold check_direct. destruct (require_exits _) as [out|] eqn:Exit; [|discriminate].
  destruct (require_flow _ _) as [entry|] eqn:Entry; [|discriminate].
  destruct (_ && _) eqn:OK; [|discriminate]. apply andb_true_iff in OK as [_ Init].
  intros _ A D. destruct (terminal_requirements _ _ _ _ D Exit) as (s & S & P).
  destruct (path_requirements _ _ _ _ A Entry _ P) as (t & T & Q).
  exists t. split; [rewrite (trace_append _ _ _ _ S); exact T|].
  etransitivity; [exact (agree_perm _ _ Init)|exact Q].
Qed.
