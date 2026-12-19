(* A root is a symbolic input allocation. A layout instantiates roots
   with distinct allocation IDs and base addresses only at execution. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker.
Import ListNotations.
Open Scope nat_scope.

Definition root := nat.
Record layout := Layout {
  slot : root -> alloc_id;
  addr : root -> Z;
  distinct : forall i j, slot i = slot j -> i = j
}.

(* A reference alternative keeps the holder's path together with the
   allocation's current chain and fresh counter. Never combine a path
   from one predecessor with a permission from another. *)
Inductive fact :=
| Unavailable
| Integer
| Points (home : root) (path : chain) (next : nat) (active : chain).
Definition fact_eq (x y : fact) : {x = y} + {x <> y}.
Proof. decide equality; auto using chain_eq, Nat.eq_dec. Defined.
Definition alternatives := list fact.
Definition summary := local -> alternatives.
Definition finite_union (l r : alternatives) := nodup fact_eq (l ++ r).
Definition merge (L R : summary) : summary := fun x => finite_union (L x) (R x).
Definition includes (A B : summary) := forall x f, In f (A x) -> In f (B x).

Lemma merge_cases L R x f :
  In f (merge L R x) <-> In f (L x) \/ In f (R x).
Proof. unfold merge, finite_union. now rewrite nodup_In, in_app_iff. Qed.
Lemma merge_left L R : includes L (merge L R).
Proof. intros x f H. apply merge_cases. auto. Qed.
Lemma merge_right L R : includes R (merge L R).
Proof. intros x f H. apply merge_cases. auto. Qed.
Theorem merge_least L R B :
  includes L B -> includes R B -> includes (merge L R) B.
Proof. intros A C x f H. apply merge_cases in H as [H|H]; auto. Qed.

Definition origin := (root * principal)%type.
Definition footprint f : list origin :=
  match f with
  | Points i p _ _ => map (fun u => (i,u)) (map fst p)
  | _ => []
  end.
Definition origin_set (G : summary) x := flat_map footprint (G x).

Theorem merged_origins L R x o :
  In o (origin_set (merge L R) x) <->
  In o (origin_set L x) \/ In o (origin_set R x).
Proof.
  unfold origin_set. rewrite !in_flat_map. split.
  - intros (f & H & O). apply merge_cases in H as [H|H]; [left|right]; eauto.
  - intros [(f & H & O)|(f & H & O)]; exists f; rewrite merge_cases; auto.
Qed.

Inductive move_state := Bottom | Moved | Init | Maybe.
Definition present f := match f with Unavailable => false | _ => true end.
Definition classify has_value has_hole :=
  match has_value, has_hole with
  | false, false => Bottom
  | false, true => Moved
  | true, false => Init
  | true, true => Maybe
  end.
Definition status (ts : alternatives) :=
  classify (existsb present ts) (existsb (fun f => negb (present f)) ts).
Definition join_move a b :=
  match a, b with
  | Bottom, x | x, Bottom => x
  | Moved, Moved => Moved
  | Init, Init => Init
  | _, _ => Maybe
  end.

Lemma union_exists test L R :
  existsb test (finite_union L R) = existsb test L || existsb test R.
Proof.
  apply eq_true_iff_eq. rewrite orb_true_iff, !existsb_exists.
  unfold finite_union. split.
  - intros (f & H & O). rewrite nodup_In, in_app_iff in H. destruct H; [left|right]; eauto.
  - intros [(f & H & O)|(f & H & O)]; exists f; rewrite nodup_In, in_app_iff; auto.
Qed.

Theorem merged_moves L R x :
  status (merge L R x) = join_move (status (L x)) (status (R x)).
Proof.
  unfold status, merge. rewrite !union_exists.
  destruct (existsb present (L x)), (existsb present (R x)),
    (existsb (fun f => negb (present f)) (L x)),
    (existsb (fun f => negb (present f)) (R x)); reflexivity.
Qed.

Definition all_init (ts : alternatives) :=
  match status ts with Init => true | _ => false end.
Definition all_moved (ts : alternatives) :=
  match status ts with Moved => true | _ => false end.
Lemma init_present ts f : all_init ts = true -> In f ts -> present f = true.
Proof.
  unfold all_init, status. destruct (existsb present ts); cbn [classify];
    destruct (existsb _ _) eqn:E; try discriminate.
  intros _ H. destruct (present f) eqn:P; [reflexivity|].
  exfalso. apply (proj2 (not_true_iff_false _) E). apply existsb_exists.
  exists f. now rewrite P.
Qed.
Lemma moved_empty ts f : all_moved ts = true -> In f ts -> f = Unavailable.
Proof.
  unfold all_moved, status. destruct (existsb present ts) eqn:E;
    destruct (existsb (fun t => negb (present t)) ts); try discriminate.
  intros _ H. destruct f as [| |i p n s]; [reflexivity| |]; exfalso;
    apply (proj2 (not_true_iff_false _) E); apply existsb_exists.
  - exists Integer. auto.
  - exists (Points i p n s). auto.
Qed.

Definition realizes (D : layout) w t (v : option value) :=
  match t with
  | Unavailable => True
  | Integer => exists z, v = Some (Number z) /\ i64 z
  | Points i p n s =>
      v = Some (Handle (slot D i) (addr D i) (key p)) /\
      tail_of p s /\ frame w (slot D i) (addr D i) n s
  end.
Definition covered D w ts v := exists f, In f ts /\ realizes D w f v.
Definition models D G w (r : registers) :=
  safe w /\ forall x, covered D w (G x) (r x).

Lemma weaken D G H w r :
  includes G H -> models D G w r -> models D H w r.
Proof.
  intros Sub [S A]. split; [exact S|]. intro x. destruct (A x) as (f & X & V).
  exists f. auto.
Qed.

(* Concrete non-owner origins stay paired with their allocation. *)
Theorem actual_origins D G w r x j a u :
  models D G w r -> all_init (G x) = true -> r x = Some (Handle j a u) ->
  exists i c l, slot D i = j /\ addr D i = a /\ slots w j = Some c /\
    get (ledger c) u = Some l /\
    forall id, In id (tag l :: ancestors l) -> id <> 0 ->
      In (i,id) (origin_set G x).
Proof.
  intros [_ A] Ready V. destruct (A x) as (f & X & R).
  pose proof (init_present _ _ Ready X).
  destruct f as [| |i p n s]; [discriminate| |].
  - destruct R as (z & E & _). congruence.
  - destruct R as (E & P & F). rewrite V in E. injection E as -> -> ->.
    destruct (content _ _ _ _ _ F) as (z & Z & K).
    exists i, (cell_at (addr D i) z n s), (node (addr D i) p).
    split; [reflexivity|]. split; [reflexivity|]. split; [exact K|]. split.
    + exact (get_exact _ _ _ _ (framed_book _ _ _ _ _ F) (node_in _ _ _ P)).
    + intros id L N. unfold origin_set. apply in_flat_map.
      exists (Points i p n s). split; [exact X|]. cbn [footprint].
      assert (T : tag (node (addr D i) p) :: ancestors (node (addr D i) p)
                  = map fst p ++ [0]) by (destruct p as [|[h m] t]; reflexivity).
      rewrite T, in_app_iff in L. apply in_map. cbn [In] in L. intuition congruence.
Qed.
