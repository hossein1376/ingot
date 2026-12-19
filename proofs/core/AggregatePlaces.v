(* Binary products encode fields and tuple positions. A tagged value
   stores just its active payload. A hole holds no value or obligation. *)
From Stdlib Require Import List Bool Arith Sorting.Permutation.
Import ListNotations.

Inductive aggregate (A : Type) :=
| Hole
| Field (item : A)
| Product (first second : aggregate A)
| Variant (tag : nat) (payload : aggregate A).
Arguments Hole {A}.
Arguments Field {A}.
Arguments Product {A}.
Arguments Variant {A}.

Inductive projection := LeftField | RightField | Payload (tag : nat).
Definition place_path := list projection.

Section Places.
Context {A : Type}.

Fixpoint fields (x : aggregate A) :=
  match x with
  | Hole => []
  | Field a => [a]
  | Product l r => fields l ++ fields r
  | Variant _ v => fields v
  end.

Fixpoint whole (x : aggregate A) :=
  match x with
  | Hole => false
  | Field _ => true
  | Product l r => whole l && whole r
  | Variant _ v => whole v
  end.

Fixpoint project (p : place_path) (x : aggregate A) : option (aggregate A) :=
  match p with
  | [] => Some x
  | e::rest =>
      match e,x with
      | LeftField, Product l _ => project rest l
      | RightField, Product _ r => project rest r
      | Payload i, Variant j v => if i =? j then project rest v else None
      | _,_ => None
      end
  end.

(* The checker establishes the path before writing. *)
Fixpoint replace_at (p : place_path) (x y : aggregate A) :=
  match p with
  | [] => y
  | e::rest =>
      match e,x with
      | LeftField, Product l r => Product (replace_at rest l y) r
      | RightField, Product l r => Product l (replace_at rest r y)
      | Payload i, Variant j v => if i =? j then Variant j (replace_at rest v y) else x
      | _,_ => x
      end
  end.

Fixpoint separate_paths (p q : place_path) :=
  match p,q with
  | LeftField::_, RightField::_ | RightField::_, LeftField::_ => true
  | LeftField::a, LeftField::b | RightField::a, RightField::b => separate_paths a b
  | Payload i::a, Payload j::b => (i =? j) && separate_paths a b
  | _,_ => false
  end.

Lemma separate_symmetric p q : separate_paths p q = separate_paths q p.
Proof.
  revert q. induction p as [|[| |i] p IH]; intros [|[| |j] q]; try reflexivity;
    cbn [separate_paths]; now rewrite IH, ?(Nat.eqb_sym i j).
Qed.

Lemma project_nested p q (x v : aggregate A) :
  project p x = Some v -> project (p ++ q) x = project q v.
Proof.
  revert x. induction p as [|[| |i] p IH]; intros [|a|l r|j u] E;
    cbn [app project] in *; try discriminate; try (now injection E as <-); try (now apply IH).
  destruct (i =? j); [now apply IH|discriminate].
Qed.

Lemma project_replace p (x v y : aggregate A) :
  project p x = Some v -> project p (replace_at p x y) = Some y.
Proof.
  revert x. induction p as [|[| |i] p IH]; intros [|a|l r|j u] E;
    cbn [project replace_at] in *; try discriminate; try reflexivity; try (now apply IH).
  destruct (i =? j) eqn:J; [|discriminate]. cbn [project]. rewrite J. now apply IH.
Qed.

Lemma project_other p q (x y : aggregate A) :
  separate_paths p q = true -> project q (replace_at p x y) = project q x.
Proof.
  revert q x. induction p as [|[| |i] p IH]; intros [|[| |j] q] [|a|l r|k u] E;
    cbn [separate_paths project replace_at] in *; try discriminate; try reflexivity; try (now apply IH).
  rewrite andb_true_iff, Nat.eqb_eq in E. destruct E as [-> E].
  destruct (j =? k) eqn:K; cbn [project]; rewrite K; [now apply IH|reflexivity].
Qed.

(* The part outside the selected subtree is identical on both sides
   of the write. These two permutations count entire field values. *)
Lemma field_split p (x a y : aggregate A) :
  project p x = Some a ->
  Permutation (fields x) (fields a ++ fields (replace_at p x Hole)) /\
  Permutation (fields (replace_at p x y)) (fields y ++ fields (replace_at p x Hole)).
Proof.
  revert x. induction p as [|[| |i] p IH]; intros x E.
  - injection E as <-. cbn [replace_at fields]. now rewrite !app_nil_r.
  - destruct x as [|b|l r|j v]; try discriminate.
    destruct (IH _ E) as [L R]. cbn [replace_at fields]. rewrite !app_assoc.
    split; now apply Permutation_app_tail.
  - destruct x as [|b|l r|j v]; try discriminate.
    destruct (IH _ E) as [L R]. cbn [replace_at fields].
    split; etransitivity; [apply Permutation_app_head; exact L|apply Permutation_app_swap_app|
                          apply Permutation_app_head; exact R|apply Permutation_app_swap_app].
  - destruct x as [|b|l r|j v]; try discriminate. cbn [replace_at project] in *.
    destruct (i =? j); [exact (IH _ E)|discriminate].
Qed.

End Places.

Inductive field_op :=
| MoveField (src dst : place_path)
| DestroyAt (src : place_path).

(* Return the new tree and exactly the contents to destroy. Moving
   requires a complete value. Cleanup can visit a partially moved tree. *)
Definition edit_fields {A} op (x : aggregate A) : option (aggregate A * list A) :=
  match op with
  | MoveField p q =>
      match project p x, project q x with
      | Some a,Some Hole =>
          if whole a && separate_paths p q then
            Some (replace_at q (replace_at p x Hole) a,[])
          else None
      | _,_ => None
      end
  | DestroyAt p =>
      match project p x with
      | None | Some Hole => None
      | Some a => Some (replace_at p x Hole,fields a)
      end
  end.

Theorem move_subtree {A} (x y : aggregate A) p q spent :
  edit_fields (MoveField p q) x = Some (y,spent) ->
  spent = [] /\ project p y = Some Hole /\
  (forall suffix, project (q ++ suffix) y = project (p ++ suffix) x) /\
  (forall r, separate_paths p r = true -> separate_paths q r = true ->
    project r y = project r x).
Proof.
  cbn [edit_fields]. destruct (project p x) as [a|] eqn:P; [|discriminate].
  destruct (project q x) as [[| | |]|] eqn:Q; try discriminate.
  destruct (_ && _) eqn:C; [|discriminate]. apply andb_true_iff in C as [_ E].
  intro H. injection H as <- <-.
  assert (D : project q (replace_at p x Hole) = Some Hole) by (now rewrite project_other).
  split; [reflexivity|]. split.
  - rewrite project_other by (now rewrite separate_symmetric). now apply (project_replace _ _ _ _ P).
  - split.
    + intro r. rewrite (project_nested _ _ _ _ P).
      exact (project_nested _ _ _ _ (project_replace _ _ _ a D)).
    + intros r L R. now rewrite !project_other.
Qed.

Theorem edit_partition {A} op (x y : aggregate A) spent :
  edit_fields op x = Some (y,spent) ->
  Permutation (fields x) (spent ++ fields y).
Proof.
  destruct op as [p q|p]; cbn [edit_fields].
  - destruct (project p x) as [a|] eqn:P; [|discriminate].
    destruct (project q x) as [[| | |]|] eqn:Q; try discriminate.
    destruct (_ && _) eqn:C; [|discriminate]. apply andb_true_iff in C as [_ E].
    intro H. injection H as <- <-.
    assert (D : project q (replace_at p x Hole) = Some Hole) by (now rewrite project_other).
    destruct (field_split _ _ _ a D) as [U V]. cbn [fields app] in U.
    etransitivity; [exact (proj1 (field_split _ _ _ Hole P))|].
    cbn [app]. etransitivity; [apply Permutation_app_head; exact U|now symmetry].
  - destruct (project p x) as [a|] eqn:P; [|discriminate].
    pose proof (proj1 (field_split _ _ _ Hole P)) as B.
    destruct a; [discriminate| | |]; intro H; now injection H as <- <-.
Qed.

Theorem destroy_subtree {A} (x y : aggregate A) p spent :
  edit_fields (DestroyAt p) x = Some (y,spent) ->
  exists a, project p x = Some a /\ spent = fields a /\ project p y = Some Hole /\
    forall r, separate_paths p r = true -> project r y = project r x.
Proof.
  cbn [edit_fields]. destruct (project p x) as [a|] eqn:P; [|discriminate].
  pose proof (project_replace _ _ _ Hole P) as K.
  destruct a; [discriminate| | |]; intro H; injection H as <- <-.
  all: eexists; split; [reflexivity|].
  all: split; [reflexivity|].
  all: split; [exact K|intros; now apply project_other].
Qed.
