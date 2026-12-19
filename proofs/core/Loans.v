(* A loan ID is local to an allocation. The owner has ID zero.
   Ancestors are stored nearest first, so checking descent is finite. *)
From Stdlib Require Import List ZArith Lia Bool.
Require Import Storage.
Import ListNotations.
Open Scope Z_scope.

Record loan := Loan {
  tag : principal;
  ancestors : list principal;
  region : grant
}.
Record book := Book {
  next_loan : principal;
  loans : list loan
}.
Definition owner a z := Loan 0%nat [] (Grant a z Exclusive).
Definition initial a z := Book 1%nat [owner a z].
Definition child B p g := Loan (next_loan B) (tag p :: ancestors p) g.

Definition subset (g p : grant) :=
  lo p <= lo g /\ lo g < hi g /\ hi g <= hi p /\
  (access g = Exclusive -> access p = Exclusive).
Definition compatible (g h : grant) :=
  hi g <= lo h \/ hi h <= lo g \/ (access g = Shared /\ access h = Shared).

(* A stored path must actually lead to the owner through live loans. *)
Definition linked (B : book) (l : loan) :=
  match ancestors l with
  | [] => tag l = 0%nat
  | i :: rest => exists p, In p (loans B) /\ tag p = i /\
      ancestors p = rest /\ subset (region l) (region p)
  end.
Record sound_book a z B : Prop := {
  has_owner : In (owner a z) (loans B);
  unique_tag : forall x y, In x (loans B) -> In y (loans B) -> tag x = tag y -> x = y;
  issued : forall x, In x (loans B) -> (tag x < next_loan B)%nat;
  older : forall x i, In x (loans B) -> In i (ancestors x) -> (i < tag x)%nat;
  connected : forall x, In x (loans B) -> linked B x;
  contained : forall x, In x (loans B) -> a <= lo (region x) /\
    lo (region x) < hi (region x) /\ hi (region x) <= z;
  separated : forall x y, In x (loans B) -> In y (loans B) ->
    (tag x < tag y)%nat ->
    In (tag x) (ancestors y) \/ compatible (region x) (region y)
}.

Lemma initial_sound a z : a < z -> sound_book a z (initial a z).
Proof.
  intro H. constructor; cbn; intros; intuition subst; cbn in *; auto; lia.
Qed.

Definition get B (u : principal) :=
  find (fun l => Nat.eqb (tag l) u) (loans B).
Definition below (u : principal) (l : loan) :=
  existsb (Nat.eqb u) (ancestors l).
Definition busy B u := existsb (below u) (loans B).
Definition effective B u :=
  match get B u with
  | None => None
  | Some l =>
      match access (region l) with
      | Shared => Some (region l)
      | Exclusive => if busy B u then None else Some (region l)
      end
  end.

Lemma get_some B u l : get B u = Some l -> In l (loans B) /\ tag l = u.
Proof.
  unfold get. intro H. apply find_some in H. now rewrite Nat.eqb_eq in H.
Qed.
Lemma get_exact a z B l : sound_book a z B -> In l (loans B) ->
  get B (tag l) = Some l.
Proof.
  intros S Hin. unfold get. destruct (find _ _) as [x|] eqn:F.
  - apply find_some in F. destruct F as [Hx E]. apply Nat.eqb_eq in E.
    now rewrite (unique_tag _ _ _ S x l Hx Hin E).
  - pose proof (find_none _ _ F l Hin) as H. cbn beta in H. now rewrite Nat.eqb_refl in H.
Qed.

Lemma below_spec u l : below u l = true <-> In u (ancestors l).
Proof.
  unfold below. rewrite existsb_exists. split.
  - intros [x [H E]]. apply Nat.eqb_eq in E. now subst.
  - intro H. exists u. now rewrite Nat.eqb_refl.
Qed.
Lemma idle_spec B u : busy B u = false <->
  forall l, In l (loans B) -> ~ In u (ancestors l).
Proof.
  unfold busy. rewrite <- not_true_iff_false, existsb_exists.
  split.
  - intros H l Hm Ha. apply H. exists l. now rewrite below_spec.
  - intros H [l [Hm D]]. apply below_spec in D. exact (H l Hm D).
Qed.

Theorem effective_spec a z B u g :
  sound_book a z B ->
  (effective B u = Some g <->
   exists l, In l (loans B) /\ tag l = u /\ region l = g /\
     (access g = Exclusive -> busy B u = false)).
Proof.
  intro S. unfold effective. split.
  - destruct (get B u) as [l|] eqn:E; [|discriminate].
    apply get_some in E. intro G. exists l. destruct (access (region l)) eqn:M.
    + injection G as <-. intuition congruence.
    + destruct (busy B u) eqn:H; [discriminate|].
      injection G as <-. intuition congruence.
  - intros [l [Hl [<- [<- H]]]]. rewrite (get_exact _ _ _ _ S Hl).
    destruct (access (region l)); [reflexivity | now rewrite (H eq_refl)].
Qed.

Lemma exclusive_ancestors a z B x y :
  sound_book a z B -> In x (loans B) -> In y (loans B) ->
  access (region x) = Exclusive -> In (tag y) (ancestors x) ->
  access (region y) = Exclusive.
Proof.
  intros S X Y M. remember (ancestors x) as path eqn:P.
  revert x X M P. induction path as [|i path IH]; intros x X M P D; [contradiction|].
  pose proof (connected _ _ _ S x X) as L. unfold linked in L. rewrite <- P in L.
  destruct L as (p & Hp & E & A & _ & _ & _ & W).
  destruct D as [Eq | D].
  - rewrite Eq in E. rewrite <- (unique_tag _ _ _ S p y Hp Y E). auto.
  - exact (IH p Hp (W M) (eq_sym A) D).
Qed.

Theorem effective_coherent a z B base bs :
  sound_book a z B -> coherent (Block base bs (effective B)).
Proof.
  intros S u v g h Huv G H M. cbn in G, H.
  apply (effective_spec _ _ _ _ _ S) in G, H.
  destruct G as (x & X & <- & <- & I), H as (y & Y & <- & <- & J).
  specialize (I M). apply (proj1 (idle_spec _ _)) with (l:=y) in I; [|exact Y].
  destruct (Nat.lt_ge_cases (tag x) (tag y)) as [L|L].
  - destruct (separated _ _ _ S x y X Y L) as [D|[D|[D|[D _]]]]; auto; try congruence.
  - assert (K : (tag y < tag x)%nat) by lia.
    destruct (separated _ _ _ S y x Y X K) as [D|[D|[D|[_ D]]]]; auto; try congruence.
    specialize (J (exclusive_ancestors _ _ _ x y S X Y M D)).
    exfalso. exact (proj1 (idle_spec _ _) J x X D).
Qed.

Definition sharedb m := match m with Shared => true | Exclusive => false end.
Definition subsetb g p :=
  (lo p <=? lo g) && (lo g <? hi g) && (hi g <=? hi p) &&
  (sharedb (access g) || negb (sharedb (access p))).
Definition compatibleb g h :=
  (hi g <=? lo h) || (hi h <=? lo g) ||
  (sharedb (access g) && sharedb (access h)).

Lemma subsetb_spec g p : subsetb g p = true <-> subset g p.
Proof.
  unfold subsetb, subset. rewrite !andb_true_iff, !Z.leb_le, Z.ltb_lt.
  destruct (access g), (access p); cbn; intuition congruence.
Qed.
Lemma compatibleb_spec g h : compatibleb g h = true <-> compatible g h.
Proof.
  unfold compatibleb, compatible. rewrite !orb_true_iff, !Z.leb_le.
  destruct (access g), (access h); cbn; intuition congruence.
Qed.

(* Check all non-ancestors, including suspended loans. Otherwise revocation
   could restore an exclusive right overlapping a surviving sibling. *)
Definition fits B p g :=
  subsetb g (region p) &&
  forallb (fun x => below (tag x) (child B p g) || compatibleb (region x) g) (loans B).
Definition issue B p g := Book (S (next_loan B)) (child B p g :: loans B).
Definition delegate B u g :=
  match get B u with
  | None => None
  | Some p => if fits B p g then Some (issue B p g) else None
  end.

Lemma delegate_inv B u g C :
  delegate B u g = Some C ->
  exists p, In p (loans B) /\ tag p = u /\ subset g (region p) /\
    (forall x, In x (loans B) ->
      In (tag x) (ancestors (child B p g)) \/ compatible (region x) g) /\
    C = issue B p g.
Proof.
  unfold delegate. destruct (get B u) as [p|] eqn:E; [|discriminate].
  destruct (fits B p g) eqn:F; [|discriminate]. intro H. injection H as <-.
  apply get_some in E. unfold fits in F.
  rewrite andb_true_iff, subsetb_spec, forallb_forall in F.
  destruct F as [G F]. exists p. split; [tauto | ]. split; [tauto | ].
  split; [exact G|]. split; [|reflexivity].
  intros x X. specialize (F x X).
  now rewrite orb_true_iff, below_spec, compatibleb_spec in F.
Qed.

Theorem delegate_sound a z B u g C :
  sound_book a z B -> delegate B u g = Some C -> sound_book a z C.
Proof.
  intros H D. destruct (delegate_inv _ _ _ _ D) as (p & P & E & G & F & ->).
  destruct H as [R U T A L K J]. constructor; cbn [issue loans next_loan In].
  - now right.
  - intros x y [<-|X] [<-|Y] Q; cbn [child tag] in Q; auto.
    + specialize (T y Y). lia.
    + specialize (T x X). lia.
  - intros x [<-|X]; cbn [child tag]; [lia|specialize (T x X); lia].
  - intros x i [<-|X] I; [|exact (A x i X I)].
    cbn [child tag ancestors In] in *. specialize (T p P).
    destruct I as [<-|I]; [assumption|specialize (A p i P I); lia].
  - intros x [<-|X].
    + exists p. cbn [issue loans In child ancestors region]. auto.
    + specialize (L x X). unfold linked in *. destruct (ancestors x); [assumption|].
      destruct L as (q & Q & R1 & R2 & R3).
      exists q. cbn [issue loans In]. auto.
  - intros x [<-|X]; [|exact (K _ X)].
    cbn [child region]. specialize (K p P). unfold subset in G. lia.
  - intros x y [<-|X] [<-|Y] I; cbn [child tag] in I.
    + lia.
    + specialize (T y Y). lia.
    + exact (F x X).
    + exact (J x y X Y I).
Qed.

Theorem issued_grant a z B u g C :
  sound_book a z B -> delegate B u g = Some C ->
  effective C (next_loan B) = Some g.
Proof.
  intros H D. apply (effective_spec _ _ _ _ _ (delegate_sound _ _ _ _ _ _ H D)).
  destruct (delegate_inv _ _ _ _ D) as (p & P & E & G & F & ->).
  exists (child B p g). split; [now left|]. split; [reflexivity|].
  split; [reflexivity|]. intro. apply idle_spec.
  intros x [<-|X] I.
  - cbn [child ancestors In] in I. pose proof (issued _ _ _ H p P).
    destruct I as [I|I]; [lia | pose proof (older _ _ _ H p _ P I); lia].
  - pose proof (issued _ _ _ H x X). pose proof (older _ _ _ H x _ X I). lia.
Qed.

Theorem exclusive_suspended a z B u g C p :
  sound_book a z B -> get B u = Some p -> access (region p) = Exclusive ->
  delegate B u g = Some C -> effective C u = None.
Proof.
  intros H E M. unfold delegate. rewrite E. destruct (fits B p g); [|discriminate].
  intro D. injection D as <-. apply get_some in E as T. destruct T as [P T].
  assert (A : busy (issue B p g) u = true).
  { unfold busy. apply existsb_exists. exists (child B p g).
    split; [now left|]. apply below_spec. now left. }
  unfold effective, get. cbn [issue loans find].
  unfold get in E. rewrite E.
  destruct (Nat.eqb (tag (child B p g)) u) eqn:J.
  - apply Nat.eqb_eq in J. cbn [child tag] in J.
    pose proof (issued _ _ _ H p P). lia.
  - now rewrite M, A.
Qed.

(* End a non-owner leaf. The high water mark never decreases. *)
Definition remove_loan B u :=
  Book (next_loan B) (filter (fun x => negb (Nat.eqb (tag x) u)) (loans B)).
Definition revoke B u :=
  match get B u with
  | None => None
  | Some _ =>
      if Nat.eqb u 0 || busy B u then None else Some (remove_loan B u)
  end.

Lemma remains B u x :
  In x (loans (remove_loan B u)) <-> In x (loans B) /\ tag x <> u.
Proof.
  cbn [remove_loan loans]. now rewrite filter_In, negb_true_iff, Nat.eqb_neq.
Qed.
Lemma revoke_inv B u C :
  revoke B u = Some C -> u <> 0%nat /\ busy B u = false /\ C = remove_loan B u.
Proof.
  unfold revoke. destruct (get B u); [|discriminate].
  destruct (Nat.eqb u 0 || busy B u) eqn:E; [discriminate|].
  rewrite orb_false_iff, Nat.eqb_neq in E. intro H. injection H as <-. tauto.
Qed.

Theorem revoke_sound a z B u C :
  sound_book a z B -> revoke B u = Some C -> sound_book a z C.
Proof.
  intros [R U T A L K J] D. destruct (revoke_inv _ _ _ D) as [N [I ->]].
  constructor.
  - rewrite remains. split; [exact R | cbn; congruence].
  - intros x y X Y. rewrite remains in X,Y. exact (U x y (proj1 X) (proj1 Y)).
  - intros x X. rewrite remains in X. exact (T x (proj1 X)).
  - intros x i X. rewrite remains in X. exact (A x i (proj1 X)).
  - intros x X. rewrite remains in X. specialize (L x (proj1 X)).
    unfold linked in *. destruct (ancestors x) as [|i rest] eqn:E; [assumption|].
    destruct L as (p & P & H & Hp & G). exists p. rewrite remains.
    assert (tag p <> u).
    { intro Eq. apply (proj1 (idle_spec _ _) I x (proj1 X)).
      rewrite E. left. congruence. }
    auto.
  - intros x X. rewrite remains in X. exact (K x (proj1 X)).
  - intros x y X Y. rewrite remains in X,Y. exact (J x y (proj1 X) (proj1 Y)).
Qed.

Definition expired B u := (u < next_loan B)%nat /\ get B u = None.

Theorem revoked_expires a z B u C :
  sound_book a z B -> revoke B u = Some C -> expired C u.
Proof.
  intros H D. pose proof (revoke_inv _ _ _ D) as [_ [_ ->]].
  split.
  - unfold revoke in D. destruct (get B u) eqn:E; [|discriminate].
    apply get_some in E as [P <-]. exact (issued _ _ _ H _ P).
  - destruct (get _ _) eqn:E; [|reflexivity].
    apply get_some in E as [P Q]. rewrite remains in P. tauto.
Qed.

(* When no other descendants remain, even an exclusive parent resumes. *)
Theorem parent_resumes a z B u C p :
  sound_book a z B -> revoke B u = Some C ->
  In p (loans B) -> tag p <> u ->
  (forall x, In x (loans B) -> In (tag p) (ancestors x) -> tag x = u) ->
  effective C (tag p) = Some (region p).
Proof.
  intros H D P N Last. apply (effective_spec _ _ _ _ _ (revoke_sound _ _ _ _ _ H D)).
  destruct (revoke_inv _ _ _ D) as [_ [_ ->]].
  exists p. rewrite remains. repeat split; auto.
  intro. apply idle_spec. intros x X I. rewrite remains in X.
  exact (proj2 X (Last x (proj1 X) I)).
Qed.

Lemma missing B u :
  get B u = None <-> forall x, In x (loans B) -> tag x <> u.
Proof.
  unfold get. split.
  - intros H x X. apply Nat.eqb_neq. exact (find_none _ _ H x X).
  - intro H. destruct (find _ _) as [x|] eqn:E; [|reflexivity].
    apply find_some in E as [X T]. apply Nat.eqb_eq in T. now exfalso; apply (H x X).
Qed.

Lemma delegate_keeps_expired B C u p g :
  expired B u -> delegate B p g = Some C -> expired C u.
Proof.
  intros [I E] D. destruct (delegate_inv _ _ _ _ D) as (x & _ & _ & _ & _ & ->).
  split; [cbn [issue next_loan]; lia|]. apply missing.
  intros y [<-|Y]; [cbn [child tag]; lia|]. exact (proj1 (missing _ _) E y Y).
Qed.
Lemma revoke_keeps_expired B C u p :
  expired B u -> revoke B p = Some C -> expired C u.
Proof.
  intros [I E] D. destruct (revoke_inv _ _ _ D) as [_ [_ ->]].
  split; [exact I|]. apply missing. intros y Y. rewrite remains in Y.
  exact (proj1 (missing _ _) E y (proj1 Y)).
Qed.

(* Deallocation requires the original owner and an empty loan tree.
   The owner's address is checked separately by the memory machine. *)
Definition unborrowed B := forallb (fun l => Nat.eqb (tag l) 0) (loans B).
Lemma unborrowed_spec B :
  unborrowed B = true <-> forall x, In x (loans B) -> tag x = 0%nat.
Proof.
  unfold unborrowed. rewrite forallb_forall. split; intros H x X;
    specialize (H x X); now rewrite ?Nat.eqb_eq in *.
Qed.

(* Progress for a subgrant of any effective loan, including shared parents
   with other live shared reborrows. *)
Lemma compatible_narrow x p g :
  compatible x p -> subset g p -> compatible x g.
Proof.
  unfold compatible, subset. intros [L|[R|[X P]]] H.
  - left. lia.
  - right. left. lia.
  - right. right. destruct (access g); intuition congruence.
Qed.

Theorem can_delegate a z B u h g :
  sound_book a z B -> effective B u = Some h -> subset g h ->
  exists C, delegate B u g = Some C.
Proof.
  intros S E G. apply (effective_spec _ _ _ _ _ S) in E.
  destruct E as (p & P & <- & <- & I).
  assert (F : fits B p g = true).
  { unfold fits. rewrite andb_true_iff, subsetb_spec, forallb_forall.
    split; [exact G|]. intros x X. rewrite orb_true_iff, below_spec, compatibleb_spec.
    cbn [child ancestors In].
    destruct (Nat.lt_trichotomy (tag x) (tag p)) as [L|[Eq|L]].
    - destruct (separated _ _ _ S x p X P L); auto. right.
      now apply (compatible_narrow _ _ _ H G).
    - left. now left.
    - destruct (separated _ _ _ S p x P X L) as [D|C].
      + assert (Mp : access (region p) = Shared).
        { destruct (access (region p)); [reflexivity|].
          exfalso. exact (proj1 (idle_spec _ _) (I eq_refl) x X D). }
        assert (Mx : access (region x) = Shared).
        { destruct (access (region x)) eqn:M; [reflexivity|].
          pose proof (exclusive_ancestors _ _ _ _ _ S X P M D). congruence. }
        right. apply (compatible_narrow _ (region p) _); [|exact G]. unfold compatible. tauto.
      + right. apply (compatible_narrow _ (region p) _); [|exact G]. unfold compatible in *. tauto. }
  unfold delegate. rewrite (get_exact _ _ _ _ S P), F. eauto.
Qed.
