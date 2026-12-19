(* Track just occupancy, products and active tags at compile time. *)
From Stdlib Require Import List Bool Arith Sorting.Permutation.
Require Import LinearExit AggregatePlaces.
Import ListNotations.

Fixpoint skeleton {A} (x : aggregate A) : aggregate unit :=
  match x with
  | Hole => Hole
  | Field _ => Field tt
  | Product l r => Product (skeleton l) (skeleton r)
  | Variant i v => Variant i (skeleton v)
  end.

Lemma skeleton_whole {A} (x : aggregate A) : whole (skeleton x) = whole x.
Proof. induction x; cbn; congruence. Qed.

Lemma skeleton_project {A} p (x : aggregate A) :
  project p (skeleton x) = option_map skeleton (project p x).
Proof.
  revert x. induction p as [|[| |i] p IH]; intros [|a|l r|j u]; try reflexivity;
    cbn [project skeleton]; try apply IH. destruct (i =? j); auto.
Qed.

Lemma skeleton_replace {A} p (x y : aggregate A) :
  replace_at p (skeleton x) (skeleton y) = skeleton (replace_at p x y).
Proof.
  revert x. induction p as [|[| |i] p IH]; intros [|a|l r|j u]; try reflexivity;
    cbn [replace_at skeleton]; try (now rewrite IH).
  destruct (i =? j); cbn [skeleton]; congruence.
Qed.

Definition check_edit op (s : aggregate unit) := option_map fst (edit_fields op s).

Theorem check_edit_exact {A} op (x : aggregate A) :
  check_edit op (skeleton x) =
  option_map (fun pair => skeleton (fst pair)) (edit_fields op x).
Proof.
  unfold check_edit. destruct op as [p q|p]; cbn [edit_fields]; rewrite !skeleton_project.
  - destruct (project p x) as [v|], (project q x) as [[| | |]|]; try reflexivity.
    cbn [option_map skeleton]. rewrite skeleton_whole. destruct (_ && _); [|reflexivity].
    cbn [option_map fst]. change (@Hole unit) with (skeleton (@Hole A)).
    now rewrite !skeleton_replace.
  - destruct (project p x) as [[| | |]|]; try reflexivity.
    all: cbn [option_map fst skeleton]; change (@Hole unit) with (skeleton (@Hole A));
      now rewrite skeleton_replace.
Qed.

(* At exit the caller may receive one complete subtree. All other
   obligations must have been discharged explicitly on that path. *)
Definition cleared {A} (x : aggregate A) :=
  match fields x with [] => true | _ => false end.

Definition handoff {A} out (x : aggregate A) :=
  match out with
  | None => if cleared x then Some Hole else None
  | Some p =>
      match project p x with
      | Some v => if whole v && cleared (replace_at p x Hole) then Some v else None
      | None => None
      end
  end.

Lemma cleared_spec {A} (x : aggregate A) : cleared x = true <-> fields x = [].
Proof. unfold cleared. destruct (fields x); intuition discriminate. Qed.

Lemma skeleton_cleared {A} (x : aggregate A) : cleared (skeleton x) = cleared x.
Proof.
  assert (H : length (fields (skeleton x)) = length (fields x)).
  { induction x; cbn [fields skeleton]; try reflexivity; try assumption.
    now rewrite !length_app, IHx1, IHx2. }
  unfold cleared. destruct (fields (skeleton x)), (fields x); try reflexivity; discriminate.
Qed.

Lemma skeleton_handoff {A} out (x : aggregate A) :
  handoff out (skeleton x) = option_map skeleton (handoff out x).
Proof.
  unfold handoff. destruct out as [p|].
  - rewrite skeleton_project. destruct (project p x); [|reflexivity].
    cbn [option_map]. change (@Hole unit) with (skeleton (@Hole A)).
    rewrite skeleton_whole, skeleton_replace, skeleton_cleared. now destruct (_ && _).
  - rewrite skeleton_cleared. now destruct (cleared x).
Qed.

Theorem handoff_exact {A} out (x y : aggregate A) :
  handoff out x = Some y -> Permutation (fields x) (fields y).
Proof.
  unfold handoff. destruct out as [p|].
  - destruct (project p x) as [a|] eqn:P; [|discriminate].
    destruct (_ && _) eqn:B; [|discriminate]. intro E. injection E as <-.
    apply andb_true_iff in B as [_ K]. apply cleared_spec in K.
    pose proof (proj1 (field_split _ _ _ Hole P)) as H. now rewrite K, app_nil_r in H.
  - destruct (cleared x) eqn:C; [|discriminate]. intro E. injection E as <-.
    now rewrite (proj1 (cleared_spec _) C).
Qed.

Inductive field_program :=
| StepField (op : field_op) (rest : field_program)
| OnResult (success failure : field_program)
| ExitFields (why : exit_kind) (out : option place_path).

Fixpoint check_fields (s : aggregate unit) p :=
  match p with
  | StepField op rest =>
      match check_edit op s with Some t => check_fields t rest | None => false end
  | OnResult l r => check_fields s l && check_fields s r
  | ExitFields _ out => match handoff out s with Some _ => true | None => false end
  end.
