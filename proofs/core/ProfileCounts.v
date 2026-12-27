(* One profiling epoch. A thread identifier denotes a native thread
   lifetime. Counter row zero is reserved for overflow traffic. *)
From Stdlib Require Import List Arith ZArith Lia.
Import ListNotations.
Open Scope nat_scope.

Definition put {A} (f : nat -> A) i (v : A) := fun j => if Nat.eq_dec j i then v else f j.
Lemma here {A} (f : nat -> A) i v : put f i v i = v.
Proof. unfold put. now destruct (Nat.eq_dec i i). Qed.
Lemma away {A} (f : nat -> A) i v j : j <> i -> put f i v j = f j.
Proof. unfold put. destruct (Nat.eq_dec j i); congruence. Qed.

Record registry := Reg { used : nat; tls : nat -> nat }.
Definition fresh := Reg 0 (fun _ => 0).
Definition row cap R t := if tls R t <=? cap then tls R t else 0.
Definition reserve cap R t :=
  let k := used R in Reg (Nat.min cap (S k)) (put (tls R) t (S k)).

Record safe cap R : Prop := {
  bounded : used R <= cap;
  issued : forall t, tls R t <= used R \/ (used R = cap /\ tls R t = S cap);
  unique : forall i j, 0 < tls R i <= cap -> tls R i = tls R j -> i = j
}.

Lemma initial cap : safe cap fresh.
Proof. constructor; cbn; intros; lia. Qed.

Theorem assign cap R t :
  safe cap R -> tls R t = 0 ->
  safe cap (reserve cap R t) /\
  (forall u, tls R u <> 0 -> tls (reserve cap R t) u = tls R u) /\
  (used R < cap -> row cap (reserve cap R t) t = S (used R)) /\
  (used R = cap -> row cap (reserve cap R t) t = 0).
Proof.
  intros [B I U] T. unfold row, reserve. cbn [tls used]. rewrite here.
  split.
  - constructor; cbn [tls used]; [lia| |].
    + intro i. unfold put. specialize (I i). destruct (Nat.eq_dec i t); lia.
    + intros i j. unfold put. pose proof (I i). pose proof (I j).
      destruct (Nat.eq_dec i t), (Nat.eq_dec j t); [congruence|lia|lia|apply U].
  - split; [intros; apply away; congruence|].
    destruct (S (used R) <=? cap) eqn:E; [apply Nat.leb_le in E|apply Nat.leb_gt in E]; lia.
Qed.

Theorem routing cap R t :
  safe cap R -> tls R t <> 0 ->
  (0 < row cap R t <= used R /\ row cap R t = tls R t) \/
  (used R = cap /\ tls R t = S cap /\ row cap R t = 0).
Proof.
  intros [B I U] T. specialize (I t). unfold row.
  destruct (tls R t <=? cap) eqn:E; [apply Nat.leb_le in E|apply Nat.leb_gt in E]; lia.
Qed.

Theorem private cap R t u :
  safe cap R -> 0 < row cap R t -> row cap R t = row cap R u -> t = u.
Proof.
  intros S. unfold row. destruct (tls R t <=? cap) eqn:L, (tls R u <=? cap); try lia.
  apply Nat.leb_le in L. intros. eapply unique; eauto; lia.
Qed.

(* Physical offsets in u64 slots, with any padding between rows. *)
Theorem padding n : n <= 16*((n+15)/16) < n+16.
Proof.
  pose proof (Nat.div_mod (n+15) 16 ltac:(lia)).
  pose proof (Nat.mod_upper_bound (n+15) 16 ltac:(lia)). lia.
Qed.

Theorem layout cap stride r s i j :
  r <= cap -> s <= cap -> i < stride -> j < stride ->
  r*stride+i < (cap+1)*stride /\
  (r*stride+i = s*stride+j -> r=s /\ i=j).
Proof.
  intros. split; [nia|]. destruct (Nat.lt_trichotomy r s) as [L|[->|L]]; nia.
Qed.

Record hit := Hit { thread : nat; site : nat; weight : Z }.
Definition table := nat -> nat -> Z.
Open Scope Z_scope.
Definition modulus := 2^64.
Definition wrap n := n mod modulus.
Lemma nonzero : modulus <> 0.
Proof. discriminate. Qed.
Definition delta x i := if Nat.eqb (site x) i then weight x else 0.
Definition store (c : table) r x v := put c r (put (c r) (site x) v).
Definition add (c : table) r x := store c r x (wrap (c r (site x) + weight x)).
Definition zero : table := fun _ _ => 0.

Fixpoint sum (xs : list hit) i :=
  match xs with [] => 0 | x::tail => sum tail i + delta x i end.
Fixpoint rows (k : nat) (c : table) i :=
  match k with O => 0 | S r => wrap (rows r c i + c r i) end.

Lemma untouched n c r x i :
  (n <= r)%nat -> rows n (add c r x) i = rows n c i.
Proof.
  induction n as [|n IH]; [reflexivity|]. intro N. cbn [rows].
  rewrite IH by lia. unfold add, store. now rewrite away by lia.
Qed.

Lemma increment n c r x i :
  (r < n)%nat ->
  rows n (add c r x) i = wrap (rows n c i + delta x i).
Proof.
  induction n as [|n IH]; [lia|]. intro N. cbn [rows].
  destruct (Nat.eq_dec n r) as [->|D].
  - rewrite untouched by lia. unfold add, store. rewrite here.
    unfold delta,wrap. rewrite Z.add_mod_idemp_l by exact nonzero.
    destruct (Nat.eqb (site x) i) eqn:E.
    + apply Nat.eqb_eq in E. subst i. rewrite here,Z.add_mod_idemp_r by exact nonzero.
      now rewrite Z.add_assoc.
    + apply Nat.eqb_neq in E. rewrite away by congruence. now rewrite Z.add_0_r.
  - rewrite IH by lia. unfold add, store. rewrite away by lia.
    unfold wrap. rewrite !Z.add_mod_idemp_l by exact nonzero. f_equal. lia.
Qed.

Lemma zeros n i : rows n zero i = 0.
Proof. induction n; [reflexivity|]. cbn [rows]. now rewrite IHn. Qed.

Definition assigned cap R r xs := filter (fun x => Nat.eqb (row cap R (thread x)) r) xs.
Definition registered R xs := Forall (fun x => tls R (thread x) <> 0%nat) xs.
Definition accounts cap R c xs :=
  forall r i, c r i = wrap (sum (assigned cap R r xs) i).

Lemma stable cap R t xs r :
  safe cap R -> tls R t = 0%nat -> registered R xs ->
  assigned cap (reserve cap R t) r xs = assigned cap R r xs.
Proof.
  intros S T D. destruct (assign _ _ _ S T) as (_ & K & _).
  unfold assigned, row. induction D; [reflexivity|]. cbn [filter]. now rewrite K, IHD by assumption.
Qed.

Lemma accounted cap R c xs x :
  accounts cap R c xs ->
  accounts cap R (add c (row cap R (thread x)) x) (x::xs).
Proof.
  intros A r i. unfold assigned. cbn [filter]. unfold add, store.
  destruct (Nat.eqb (row cap R (thread x)) r) eqn:E.
  - apply Nat.eqb_eq in E. subst r. rewrite here. cbn [sum]. unfold delta.
    destruct (Nat.eqb (site x) i) eqn:I.
    + apply Nat.eqb_eq in I. subst i. rewrite here, A. unfold wrap.
      now rewrite Z.add_mod_idemp_l by exact nonzero.
    + apply Nat.eqb_neq in I. rewrite away by congruence. rewrite Z.add_0_r. apply A.
  - apply Nat.eqb_neq in E. rewrite away by congruence. apply A.
Qed.

(* Each successful reservation linearizes once. Failed retries and
   inactive probes change neither the assignment nor any counter. *)
Inductive run cap : registry -> table -> list hit -> Prop :=
| Start : run cap fresh zero []
| Bind R c xs t : run cap R c xs -> tls R t = 0%nat ->
    run cap (reserve cap R t) c xs
| Count R c xs x : run cap R c xs -> tls R (thread x) <> 0%nat ->
    run cap R (add c (row cap R (thread x)) x) (x::xs).

Theorem ownership cap R c xs :
  run cap R c xs -> safe cap R /\ registered R xs /\ accounts cap R c xs.
Proof.
  intro H. induction H as [|R c xs t _ [S [D A]] T|R c xs x _ [S [D A]] T].
  - split; [apply initial|]. split; [constructor|]. intros r i. reflexivity.
  - destruct (assign _ _ _ S T) as (Q & K & _). split; [exact Q|]. split.
    + unfold registered. rewrite Forall_forall. intros x X.
      pose proof (proj1 (Forall_forall _ _) D _ X) as Y. now rewrite K by exact Y.
    + intros r i. rewrite (stable _ _ _ _ _ S T D). apply A.
  - split; [exact S|]. split; [now constructor|now apply accounted].
Qed.

(* Include row zero, even with a private capacity of zero. *)
Theorem snapshot cap R c xs i :
  run cap R c xs -> rows (S cap) c i = wrap (sum xs i).
Proof.
  intro H. induction H as [|R c xs t _ IH T|R c xs x _ IH T].
  - rewrite zeros. reflexivity.
  - exact IH.
  - rewrite increment.
    + rewrite IH. cbn [sum]. unfold wrap. now rewrite Z.add_mod_idemp_l by exact nonzero.
    + unfold row. destruct (tls R (thread x) <=? cap)%nat eqn:B; [apply Nat.leb_le in B|]; lia.
Qed.

(* The runtime reads only rows zero through the last reservation. *)
Lemma unused cap R c xs r i :
  run cap R c xs -> (used R < r)%nat -> c r i = 0.
Proof.
  intros H B. destruct (ownership _ _ _ _ H) as [Q [D A]]. rewrite A.
  assert (assigned cap R r xs = []) as E.
  { clear H A. unfold assigned. induction D as [|x xs T _ IH]; [reflexivity|].
    cbn [filter]. destruct (Nat.eqb (row cap R (thread x)) r) eqn:F; [|exact IH].
    apply Nat.eqb_eq in F. pose proof (routing _ _ _ Q T). lia. }
  rewrite E. reflexivity.
Qed.

Corollary snapshot_used cap R c xs i :
  run cap R c xs -> rows (S (used R)) c i = wrap (sum xs i).
Proof.
  intro H. rewrite <- (snapshot _ _ _ _ i H).
  pose proof (bounded _ _ (proj1 (ownership _ _ _ _ H))) as B.
  enough (forall n, (used R <= n)%nat -> rows (S (used R)) c i = rows (S n) c i)
    as D by now apply D.
  intros n C. induction C as [|n C IH]; [reflexivity|].
  rewrite IH. cbn [rows]. rewrite (unused _ _ _ _ (S n) _ H) by lia.
  rewrite Z.add_0_r. unfold wrap. now rewrite Z.mod_mod by exact nonzero.
Qed.

(* One private row, two overflow threads, two sites, mixed counts and
   sizes. Overflow additions wrap while the other site stays unchanged. *)
Example overflow :
  let a := Hit 0 7 1 in let b := Hit 1 7 (modulus-1) in
  let c := Hit 2 7 3 in let d := Hit 1 8 17 in
  let R := reserve 1 (reserve 1 (reserve 1 fresh 0) 1) 2 in
  let bump := fun m x => add m (row 1 R (thread x)) x in
  let m := bump (bump (bump (bump zero a) b) c) d in
  run 1 R m [d;c;b;a] /\
  row 1 R 0 = 1%nat /\ row 1 R 1 = 0%nat /\ row 1 R 2 = 0%nat /\
  rows 2 m 7 = 3 /\ rows 2 m 8 = 17.
Proof.
  cbv zeta. split; [|repeat split; reflexivity].
  eapply Count; [|discriminate]. eapply Count; [|discriminate].
  eapply Count; [|discriminate]. eapply Count; [|discriminate].
  repeat (eapply Bind; [|reflexivity]). constructor.
Qed.
