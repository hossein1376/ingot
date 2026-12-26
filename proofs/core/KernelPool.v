(* Interleavings within a single published job. Participant 0 is the
   caller, 1..h are persistent helpers. Lists represent disjoint sets
   of participants. Their order does not constrain scheduling. *)
From Stdlib Require Import List Arith Lia Permutation ZArith.
Import ListNotations.
Open Scope nat_scope.

Record job := Job {
  unseen : list nat;
  ready : list nat;
  running : list (nat * nat);
  stopped : list nat;
  released : list nat;
  completed : list nat;
  next : nat;
  outstanding : nat
}.
Definition publish h := Job (seq 1 h) [0] [] [] [] [] 0 h.
Definition live s := unseen s ++ ready s ++ map fst (running s) ++ stopped s.
Definition team s := live s ++ released s.
Definition issued s := map snd (running s) ++ completed s.
Definition helper i := match i with 0 => 0 | S _ => 1 end.

(* Snapshot and Leave are protected by the mutex. Take and Stop are
   linearized at fetch_add, which increments even for terminal claims.
   A callback may overlap other participants' claims and callbacks. *)
Inductive step k : job -> job -> Prop :=
| Snapshot a i z q b f r d n m :
    step k (Job (a ++ i::z) q b f r d n m)
           (Job (a ++ z) (i::q) b f r d n m)
| Take z a i q b f r d n m :
    n < k ->
    step k (Job z (a ++ i::q) b f r d n m)
           (Job z (a ++ q) ((i,n)::b) f r d (S n) m)
| Return z q a i j b f r d n m :
    step k (Job z q (a ++ (i,j)::b) f r d n m)
           (Job z (i::q) (a ++ b) f r (j::d) n m)
| Stop z a i q b f r d n m :
    k <= n ->
    step k (Job z (a ++ i::q) b f r d n m)
           (Job z (a ++ q) b (i::f) r d (S n) m)
| Leave z q b a i f r d n m :
    step k (Job z q b (a ++ i::f) r d n (helper i + m))
           (Job z q b (a ++ f) (i::r) d n m).

Inductive reachable h k : job -> Prop :=
| Start : reachable h k (publish h)
| Advance s t : reachable h k s -> step k s t -> reachable h k t.

Lemma count_head (i x : nat) xs :
  count_occ Nat.eq_dec (i::xs) x =
  (if Nat.eq_dec i x then 1 else 0) + count_occ Nat.eq_dec xs x.
Proof. cbn. destruct (Nat.eq_dec i x); reflexivity. Qed.

Theorem participants h k s :
  reachable h k s -> Permutation (team s) (seq 0 (S h)).
Proof.
  intro H. induction H as [|s t H IH T].
  - unfold team, live, publish. cbn. rewrite app_nil_r. symmetry. apply Permutation_cons_append.
  - transitivity (team s); [|exact IH]. apply (proj2 (Permutation_count_occ Nat.eq_dec _ _)).
    intro x. destruct T; unfold team, live;
      cbn [unseen ready running stopped released];
      rewrite ?map_app; cbn [map fst]; rewrite !count_occ_app, !count_head; lia.
Qed.

Theorem claims h k s :
  reachable h k s -> Permutation (issued s) (seq 0 (Nat.min (next s) k)).
Proof.
  intro H. induction H as [|s t H IH T]; [reflexivity|].
  destruct T; unfold issued in *; cbn [running completed next] in *; try exact IH.
  - rewrite Nat.min_l in IH by lia. rewrite Nat.min_l by lia. rewrite seq_S.
    etransitivity; [apply perm_skip; exact IH|apply Permutation_cons_append].
  - rewrite map_app in IH |- *. cbn [map snd] in IH.
    rewrite <- app_assoc in IH |- *.
    etransitivity; [|exact IH]. apply Permutation_app_head.
    symmetry. apply Permutation_middle.
  - rewrite Nat.min_r in IH by lia. rewrite Nat.min_r by lia. exact IH.
Qed.

(* The physical counter counts helpers, including those that have not
   yet taken a snapshot and those between terminal fetch and Leave. *)
Theorem counters h k s :
  reachable h k s ->
  length (live s) = outstanding s + count_occ Nat.eq_dec (live s) 0 /\
  next s = Nat.min (next s) k + length (stopped s) + length (released s).
Proof.
  intro H. induction H as [|s t H [L N] T].
  - unfold live, publish. cbn.
    assert (E : count_occ Nat.eq_dec (seq 1 h) 0 = 0).
    { apply (proj1 (count_occ_not_In _ _ _)). rewrite in_seq. lia. }
    rewrite length_app, length_seq, count_occ_app, E. cbn. lia.
  - split.
    + destruct T; unfold live in *;
        cbn [unseen ready running stopped released outstanding] in *;
        rewrite ?map_app in *; cbn [map fst] in *;
        rewrite !length_app, !count_occ_app, ?count_head in L |- *;
        cbn [length] in *; try lia.
      destruct i; cbn in *; lia.
    + destruct T; cbn [next stopped released] in *; rewrite ?length_app in N |- *;
        cbn [length] in *; lia.
Qed.

Theorem issued_once h k s i :
  reachable h k s ->
  count_occ Nat.eq_dec (map snd (running s)) i + count_occ Nat.eq_dec (completed s) i =
    if i <? Nat.min (next s) k then 1 else 0.
Proof.
  intro H. rewrite <- count_occ_app. fold (issued s).
  rewrite (proj1 (Permutation_count_occ Nat.eq_dec _ _) (claims _ _ _ H) i).
  destruct (i <? _) eqn:B.
  - apply Nat.ltb_lt in B.
    apply (proj1 (NoDup_count_occ' _ _) (seq_NoDup _ _)). rewrite in_seq. lia.
  - apply Nat.ltb_ge in B. apply (proj1 (count_occ_not_In _ _ _)). rewrite in_seq. lia.
Qed.

Theorem bounds h k s :
  reachable h k s -> h <= 63 -> k <= 1024 ->
  outstanding s <= h /\ next s <= 1088.
Proof.
  intros H W K. destruct (counters _ _ _ H) as [L N].
  pose proof (Permutation_length (participants _ _ _ H)) as Size.
  unfold team in Size. rewrite length_app, length_seq in Size.
  assert (D : In 0 (live s) \/ In 0 (released s)).
  { apply in_app_iff. apply (Permutation_in 0 (Permutation_sym (participants _ _ _ H))).
    now left. }
  assert (C : outstanding s <= h).
  { destruct D as [D|D].
    - apply (proj1 (count_occ_In Nat.eq_dec _ _)) in D. lia.
    - destruct (released s); [contradiction|cbn [length] in Size; lia]. }
  unfold live in Size. rewrite !length_app in Size. lia.
Qed.

Theorem cannot_underflow h k s i :
  reachable h k s -> In (S i) (stopped s) -> 0 < outstanding s.
Proof.
  intros H I. pose proof (proj1 (counters _ _ _ H)) as L.
  assert (M : In (S i) (live s)) by (unfold live; rewrite !in_app_iff; tauto).
  destruct (in_split _ _ M) as (a & b & E). rewrite E, length_app, count_occ_app in L.
  rewrite count_occ_cons_neq in L by discriminate. cbn [length] in L.
  pose proof (count_occ_bound Nat.eq_dec 0 a). pose proof (count_occ_bound Nat.eq_dec 0 b).
  lia.
Qed.

Definition barrier s := In 0 (released s) /\ outstanding s = 0.

(* No pending snapshot, fetch, callback or acknowledgement remains.
   Every participant has taken one final out-of-range ticket. *)
Theorem joined h k s :
  reachable h k s -> barrier s ->
  exists r d, s = Job [] [] [] [] r d (k + S h) 0 /\
    Permutation r (seq 0 (S h)) /\ Permutation d (seq 0 k).
Proof.
  intros H [Caller Zero]. pose proof (participants _ _ _ H) as P.
  pose proof (claims _ _ _ H) as C. destruct (counters _ _ _ H) as [L N].
  pose proof (Permutation_NoDup (Permutation_sym P) (seq_NoDup _ _)) as D.
  apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x := 0) in D.
  unfold team in D. rewrite count_occ_app in D.
  apply (proj1 (count_occ_In Nat.eq_dec _ _)) in Caller.
  assert (E : length (live s) = 0) by lia.
  destruct s as [z q b f r d n m]. unfold live in E.
  cbn [unseen ready running stopped] in E. rewrite !length_app, length_map in E.
  assert (Z : z = []) by (apply length_zero_iff_nil; lia).
  assert (Q : q = []) by (apply length_zero_iff_nil; lia).
  assert (B : b = []) by (apply length_zero_iff_nil; lia).
  assert (F : f = []) by (apply length_zero_iff_nil; lia).
  subst z q b f. cbn [team live issued unseen ready running stopped released
    completed next outstanding map app length] in P, C, Zero, N.
  pose proof (Permutation_length P) as Size. rewrite length_seq in Size.
  assert (Full : k <= n) by lia. rewrite Nat.min_r in C by exact Full.
  exists r,d. split; [f_equal; lia|auto].
Qed.

Corollary quiescent h k s :
  reachable h k s -> barrier s -> forall t, ~ step k s t.
Proof.
  intros H J. destruct (joined _ _ _ H J) as (r & d & -> & _).
  intros t T. inversion T; match goal with
  | E : _ ++ _ = [] |- _ => apply app_eq_nil in E as [_ E]; discriminate
  end.
Qed.

(* Every helper has seen the previous generation at publication.
   Only Snapshot removes it from unseen. Adjacent epochs differ even
   when the wrapping u64 counter returns to zero. *)
Definition bump (g : Z) := if Z.eqb g (2^64-1) then 0%Z else (g+1)%Z.
Definition seen g s i :=
  if in_dec Nat.eq_dec i (unseen s) then g else bump g.

Lemma different g : g <> bump g.
Proof.
  unfold bump. destruct (Z.eqb _ _) eqn:E; [apply Z.eqb_eq in E|]; lia.
Qed.

Theorem snapshot_guard g s i :
  seen g s i <> bump g <-> In i (unseen s).
Proof.
  unfold seen. destruct (in_dec _ _ _); [split; auto using different|intuition].
Qed.

Theorem snapshot_once g h k a i z q b f r d n m :
  let s := Job (a ++ i::z) q b f r d n m in
  let t := Job (a ++ z) (i::q) b f r d n m in
  reachable h k s -> seen g s i = g /\ seen g t i = bump g.
Proof.
  intros s t H. pose proof (Permutation_NoDup (Permutation_sym
    (participants _ _ _ H)) (seq_NoDup _ _)) as D.
  unfold s, team, live in D. cbn [unseen ready running stopped released] in D.
  apply (proj1 (NoDup_count_occ Nat.eq_dec _)) with (x := i) in D.
  rewrite !count_occ_app, count_occ_cons_eq in D by reflexivity.
  assert (E : ~ In i (a ++ z)).
  { apply (proj2 (count_occ_not_In Nat.eq_dec _ _)). rewrite count_occ_app. lia. }
  unfold seen, s, t. cbn [unseen].
  destruct (in_dec _ _ (a ++ i::z)); [|exfalso; auto using in_elt].
  destruct (in_dec _ _ (a ++ z)); [contradiction|auto].
Qed.

Lemma seen_stable g k s t i :
  step k s t -> seen g s i = bump g -> seen g t i = bump g.
Proof.
  intros T Match. destruct (Z.eq_dec (seen g t i) (bump g)) as [E|E]; [exact E|].
  apply (proj1 (snapshot_guard _ _ _)) in E.
  assert (I : In i (unseen s)).
  { destruct T; [|exact E..]. cbn [unseen] in E |- *.
    rewrite in_app_iff in E |- *. cbn [In]. tauto. }
  exact (False_rect _ (proj2 (snapshot_guard g s i) I Match)).
Qed.

Theorem reuse g h k s :
  reachable h k s -> barrier s ->
  forall i, 1 <= i <= h ->
    seen g s i = bump g /\ seen (bump g) (publish h) i = seen g s i /\
    seen g s i <> bump (bump g).
Proof.
  intros H J i I. destruct (joined _ _ _ H J) as (r & d & -> & _).
  unfold seen. cbn [unseen publish]. destruct (in_dec Nat.eq_dec i []) as [[]|_].
  destruct (in_dec Nat.eq_dec i (seq 1 h)) as [_|No]; [auto using different|].
  exfalso. apply No. rewrite in_seq. lia.
Qed.
