(* Locals are natural numbers. A place names a local or the word reached
   through one. Only the evaluator knows addresses and runtime handles. *)
From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames.
Import ListNotations.

Definition local := nat.
Inductive place := Local (x : local) | Through (x : local).
Definition root_of p := match p with Local x | Through x => x end.
Inductive value :=
| Number (v : Z)
| Handle (slot : alloc_id) (addr : Z) (id : principal).
Inductive shape := Scalar | View (path : chain).
Definition env A := local -> option A.
Definition context := env shape.
Definition registers := env value.
Definition set_local {A} (e : env A) x v : env A :=
  fun y => if Nat.eq_dec y x then v else e y.

(* [] denotes the owner. A view's origins include every enclosing borrow.
   Root zero represents ownership and is never a revocable loan. *)
Definition origins (t : shape) : list principal :=
  match t with Scalar => [] | View p => map fst p end.

Inductive embodies k a : shape -> value -> Prop :=
| word_value z : i64 z -> embodies k a Scalar (Number z)
| view_value p : embodies k a (View p) (Handle k a (key p)).

(* Forgotten registers may contain dead bits. No instruction can recover
   them without a new definition. *)
Definition agrees k a (G : context) (r : registers) :=
  forall x t, G x = Some t -> exists v, r x = Some v /\ embodies k a t v.

Record disciplined s (G : context) : Prop := {
  supported : forall x p, G x = Some (View p) -> tail_of p s;
  affine : forall x y p, G x = Some (View p) -> G y = Some (View p) ->
    kind p = Exclusive -> x = y
}.
Record matches w k a n s G r : Prop := {
  memory_ok : frame w k a n s;
  locals_ok : disciplined s G;
  values_okay : agrees k a G r
}.

Lemma lookup_view k a G r x p :
  agrees k a G r -> G x = Some (View p) -> r x = Some (Handle k a (key p)).
Proof.
  intros A H. destruct (A _ _ H) as [v [V E]]. inversion E; subst. exact V.
Qed.
Lemma lookup_word k a G r x :
  agrees k a G r -> G x = Some Scalar ->
  exists z, r x = Some (Number z) /\ i64 z.
Proof.
  intros A H. destruct (A _ _ H) as [v [V E]]. inversion E; subst. eauto.
Qed.

(* Origin coverage (I1) is exact here. Resolve the concrete tag through
   the actual heap and recover precisely the non-owner part of its path. *)
Theorem origin_coverage w k a n s G r x p :
  matches w k a n s G r -> G x = Some (View p) ->
  exists c l, r x = Some (Handle k a (tag l)) /\ slots w k = Some c /\
    get (ledger c) (tag l) = Some l /\
    tag l :: ancestors l = origins (View p) ++ [0%nat] /\ access (region l) = kind p.
Proof.
  intros [F D A] X. destruct (content _ _ _ _ _ F) as (z & Z & K).
  exists (cell_at a z n s), (node a p).
  split; [exact (lookup_view _ _ _ _ _ _ A X)|]. split; [exact K|].
  split.
  - exact (get_exact _ _ _ _ (framed_book _ _ _ _ _ F)
           (node_in _ _ _ (supported _ _ D _ _ X))).
  - destruct p as [|[u m] p]; split; reflexivity.
Qed.

Lemma forget_disciplined s G x :
  disciplined s G -> disciplined s (set_local G x None).
Proof.
  intros [T U]. constructor.
  - intros y p. unfold set_local. destruct (Nat.eq_dec y x); [discriminate|apply T].
  - intros y z p. unfold set_local. destruct (Nat.eq_dec y x), (Nat.eq_dec z x);
      intros; try discriminate. eauto.
Qed.

Definition admissible s (G : context) t :=
  match t with
  | Scalar => True
  | View p => tail_of p s /\ (kind p = Exclusive -> forall y, G y <> Some t)
  end.

Lemma bind_disciplined s G d t :
  disciplined s G -> admissible s G t ->
  disciplined s (set_local G d (Some t)).
Proof.
  intros [T U] H. constructor.
  - intros x p. unfold set_local. destruct (Nat.eq_dec x d); [|apply T].
    intro E. injection E as ->. exact (proj1 H).
  - intros x y p. unfold set_local. destruct (Nat.eq_dec x d) as [->|X],
      (Nat.eq_dec y d) as [->|Y]; intros P Q K; auto.
    + injection P as ->. exfalso. exact (proj2 H K y Q).
    + injection Q as ->. exfalso. exact (proj2 H K x P).
    + exact (U _ _ _ P Q K).
Qed.

Lemma bind_agrees k a G r d t v :
  agrees k a G r -> embodies k a t v ->
  agrees k a (set_local G d (Some t)) (set_local r d (Some v)).
Proof.
  intros A E x t'. unfold set_local. destruct (Nat.eq_dec x d); [|apply A].
  intro H. injection H as <-. eauto.
Qed.
Lemma clear_agrees k a G r x :
  agrees k a G r -> agrees k a (set_local G x None) (set_local r x None).
Proof.
  intros A y t. unfold set_local. destruct (Nat.eq_dec y x); [discriminate|apply A].
Qed.

Lemma move_disciplined s G x d t :
  disciplined s G -> G x = Some t ->
  disciplined s (set_local (set_local G x None) d (Some t)).
Proof.
  intros D X. apply bind_disciplined; [now apply forget_disciplined|].
  destruct t as [|p]; [exact I|]. split; [exact (supported _ _ D _ _ X)|].
  intros M y. unfold set_local. destruct (Nat.eq_dec y x) as [|N]; [discriminate|].
  intro H. exact (N (affine _ _ D _ _ _ H X M)).
Qed.

Lemma extend_disciplined s G n m d :
  disciplined s G ->
  disciplined ((n,m)::s) (set_local G d (Some (View ((n,m)::s)))).
Proof.
  intros [T U]. apply bind_disciplined.
  - constructor; [|exact U]. intros x p X.
    destruct (T x p X) as [q ->]. exists ((n,m)::q). reflexivity.
  - split; [exists []; reflexivity|]. intros _ x X.
    destruct (T x _ X) as [q E]. apply (f_equal (@length _)) in E.
    rewrite length_app in E. cbn in E. lia.
Qed.

Lemma chain_eq (s p : chain) : {s = p} + {s <> p}.
Proof. decide equality; decide equality; decide equality. Defined.
Definition current p s := if chain_eq p s then true else false.
Definition readable p s := current p s || sharedb (kind p).
Definition movable t s := match t with Scalar => true | View p => readable p s end.
Definition copyable t := match t with Scalar => true | View p => sharedb (kind p) end.

Lemma current_eq p s : current p s = true -> p = s.
Proof. unfold current. destruct (chain_eq p s); congruence. Qed.
Lemma readable_tail p s : tail_of p s -> readable p s = true -> usable p s.
Proof.
  intro T. unfold readable. rewrite orb_true_iff. intros [H|H].
  - left. now apply current_eq.
  - right. split; [destruct (kind p); [reflexivity|discriminate]|exact T].
Qed.
Lemma readable_usable s G x p :
  disciplined s G -> G x = Some (View p) -> readable p s = true -> usable p s.
Proof. intros D X. exact (readable_tail _ _ (supported _ _ D _ _ X)). Qed.
Lemma copy_admissible s G x t :
  disciplined s G -> G x = Some t -> copyable t = true -> admissible s G t.
Proof.
  intros D X C. destruct t as [|p]; [exact I|]. split; [exact (supported _ _ D _ _ X)|].
  intro H. cbn [copyable] in C. rewrite H in C. discriminate.
Qed.

Lemma equal_length_tails s p q :
  tail_of p s -> tail_of q s -> length p = length q -> p = q.
Proof.
  intros P Q L.
  destruct P as [l P], Q as [r Q].
  assert (Len : length l = length r).
  { apply (f_equal (@length _)) in P, Q. rewrite !length_app in P,Q. lia. }
  assert (Suffix : forall prefix tail : chain, skipn (length prefix) (prefix ++ tail) = tail).
  { intros prefix tail. rewrite skipn_app, skipn_all, Nat.sub_diag. reflexivity. }
  rewrite <- (Suffix l p), <- (Suffix r q), <- P, <- Q, Len. reflexivity.
Qed.

(* Within a chain the same runtime tag cannot denote two distinct paths. *)
Lemma same_key_path a n s p q :
  sound_book a (a+8) (canonical a n s) ->
  tail_of p s -> tail_of q s -> key p = key q -> p = q.
Proof.
  intros H P Q E.
  pose proof (unique_tag _ _ _ H _ _ (node_in a _ _ P) (node_in a _ _ Q) E) as Eq.
  assert (Path : forall r, tag (node a r) :: ancestors (node a r) = lineage r)
    by (intros [|[u m] rest]; reflexivity).
  assert (L : length p = length q).
  { pose proof (Path p) as T. rewrite Eq, Path in T.
    apply (f_equal (@length _)) in T. unfold lineage in T.
    rewrite !length_app, !length_map in T. lia. }
  exact (equal_length_tails s p q P Q L).
Qed.

Theorem exclusive_unique w k a n s G r x y p q :
  matches w k a n s G r -> G x = Some (View p) -> G y = Some (View q) ->
  kind p = Exclusive -> key p = key q -> x = y.
Proof.
  intros [F D _] X Y K E.
  pose proof (same_key_path _ _ _ _ _ (framed_book _ _ _ _ _ F)
    (supported _ _ D _ _ X) (supported _ _ D _ _ Y) E) as Eq.
  subst q. exact (affine _ _ D _ _ _ X Y K).
Qed.
