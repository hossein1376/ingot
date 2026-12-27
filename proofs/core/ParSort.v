(* Sorting safety. Comparisons need not be consistent, or even a
   relation on elements. Each answer selects exactly one branch. *)
From Stdlib Require Import List Arith ZArith Lia Permutation.
Require SliceSplit KernelPool.
Import ListNotations.
Open Scope nat_scope.

Section Elements.
Context {A : Type}.

(* Internal calls use ordered indices. Equal slots are a no-op. *)
Definition swap (xs : list A) i j :=
  if i =? j then Some xs else SliceSplit.exchange xs i j.

Lemma move xs i j : i <= j < length xs ->
  exists ys, swap xs i j = Some ys /\ Permutation xs ys /\
    nth_error ys i = nth_error xs j /\ nth_error ys j = nth_error xs i /\
    forall k, j < k -> nth_error ys k = nth_error xs k.
Proof.
  intros I. unfold swap. destruct (i =? j) eqn:E.
  - apply Nat.eqb_eq in E. subst. exists xs. auto.
  - apply Nat.eqb_neq in E.
    destruct (SliceSplit.exchange_exact xs i j ltac:(lia)) as
      (pre & x & mid & y & post & P & M & X & S & B).
    eexists. split; [exact S|]. split; [exact B|].
    rewrite X. rewrite length_app in M. cbn [length] in M.
    assert (D : j-length pre = Datatypes.S (length mid)) by lia.
    repeat split; try (rewrite !nth_error_app2 by lia).
    + rewrite D, <- P, Nat.sub_diag, nth_error_cons_succ.
      now rewrite nth_error_app2, Nat.sub_diag.
    + rewrite D, <- P, Nat.sub_diag, nth_error_cons_succ.
      now rewrite nth_error_app2, Nat.sub_diag.
    + intros k K. rewrite !nth_error_app2 by lia.
      destruct (k-length pre) eqn:U; [lia|]. rewrite !nth_error_cons_succ, !nth_error_app2 by lia.
      destruct (n-length mid) eqn:V; [lia|reflexivity].
Qed.

(* At entry lt <= i <= gt = i + fuel <= last. The pivot stays
   parked until the last swap. Each branch consumes one unknown. *)
Fixpoint scan (answer : nat -> comparison) fuel xs lt i :=
  match fuel with
  | 0 => match swap xs i (length xs - 1) with
         | Some ys => Some (ys, lt, S i)
         | None => None end
  | S k => match answer k with
           | Eq => scan answer k xs lt (S i)
           | Lt => match swap xs lt i with
                   | Some ys => scan answer k ys (S lt) (S i)
                   | None => None end
           | Gt => match swap xs i (i+k) with
                   | Some ys => scan answer k ys lt i
                   | None => None end
           end
  end.

Definition safe_band xs answer k lt i :=
  exists ys a b, scan answer k xs lt i = Some (ys,a,b) /\
    Permutation xs ys /\ a < b <= length xs /\
    nth_error ys (b-1) = nth_error xs (length xs-1).

Lemma shrinking answer k xs lt i :
  lt <= i -> i+k < length xs -> safe_band xs answer k lt i.
Proof.
  revert xs lt i. induction k as [|k IH]; intros xs lt i L N.
  - destruct (move xs i (length xs-1) ltac:(lia)) as (ys & E & P & Q & _).
    exists ys,lt,(S i). cbn [scan]. rewrite E. replace (S i - 1) with i by lia. repeat split; auto; lia.
  - unfold safe_band. cbn [scan]. destruct (answer k).
    + apply IH; lia.
    + destruct (move xs lt i ltac:(lia)) as (zs & E & P & _ & _ & T).
      rewrite E. pose proof (Permutation_length P) as M.
      destruct (IH zs (S lt) (S i) ltac:(lia) ltac:(lia)) as (ys & a & b & R & Q & U & V).
      exists ys,a,b. rewrite V,T,<- M by lia. repeat split; try lia; eauto using Permutation_trans.
    + destruct (move xs i (i+k) ltac:(lia)) as (zs & E & P & _ & _ & T).
      rewrite E. pose proof (Permutation_length P) as M.
      destruct (IH zs lt i L ltac:(lia)) as (ys & a & b & R & Q & U & V).
      exists ys,a,b. rewrite V,T,<- M by lia. repeat split; try lia; eauto using Permutation_trans.
Qed.

Definition partition xs pivot answer :=
  match swap xs pivot (length xs-1) with
  | None => None
  | Some ys => scan answer (length xs-1) ys 0 0
  end.

Theorem partition_total xs pivot answer :
  pivot < length xs ->
  exists ys a b, partition xs pivot answer = Some (ys,a,b) /\
    Permutation xs ys /\ a < b <= length xs /\
    nth_error ys (b-1) = nth_error xs pivot.
Proof.
  intro N. unfold partition.
  destruct (move xs pivot (length xs-1) ltac:(lia)) as (zs & P & U & _ & V & _).
  rewrite P. pose proof (Permutation_length U) as L.
  destruct (shrinking answer (length xs-1) zs 0 0 ltac:(lia) ltac:(lia))
    as (ys & a & b & E & Q & H & B).
  exists ys,a,b. rewrite B, <- L,V. repeat split; try lia; eauto using Permutation_trans.
Qed.

(* A leaf only moves elements by checked swaps. This also applies
   to the final sequential call on a still-large subtree. *)
Inductive swaps : list A -> list A -> Prop :=
| Stop xs : swaps xs xs
| Step xs ys zs i j : i <= j < length xs -> swap xs i j = Some ys ->
    swaps ys zs -> swaps xs zs.

Theorem leaf xs ys : swaps xs ys -> Permutation xs ys.
Proof.
  intro S. induction S as [|xs ys zs i j B E _ P]; [reflexivity|].
  destruct (move _ _ _ B) as (t & D & Q & _). rewrite D in E. injection E as ->.
  now transitivity ys.
Qed.

(* Return values a,b are relative to the current interval. Both
   subproblems shrink, and the recursive one has at most (n-1)/2 items. *)
Theorem progress lo n a b :
  a < b <= n ->
  lo <= lo+a < lo+b /\ lo+b <= lo+n /\
  Nat.max a (n-b) < n /\ 2 * Nat.min a (n-b) < n /\
  a + (b-a) + (n-b) = n.
Proof. lia. Qed.

Lemma pivot_slots n : 0 < n -> 0 < n /\ n/2 < n /\ n-1 < n.
Proof. pose proof (Nat.div_mod n 2 ltac:(lia)). lia. Qed.

(* sort_depth halves n while adding two. Its budget is tiny even for
   the maximum signed length. *)
Theorem depth n :
  0 < n -> n < 2^63 ->
  2 * Nat.log2 n <= 124 /\
  (1 < n -> 0 < n/2 < n /\ 2 + 2 * Nat.log2 (n/2) = 2 * Nat.log2 n).
Proof.
  intros N L. apply (proj1 (Nat.log2_lt_pow2 _ _ N)) in L.
  split; [lia|]. intro B. pose proof (Nat.div_mod n 2 ltac:(lia)) as H.
  pose proof (Nat.mod_upper_bound n 2 ltac:(lia)).
  assert (D : 0 < n/2 < n) by lia. split; [exact D|].
  assert (P : n = 2*(n/2) \/ n = 2*(n/2) + 1) by lia.
  destruct P as [P|P]; rewrite P at 2.
  - rewrite Nat.log2_double by lia. lia.
  - rewrite Nat.log2_succ_double by lia. lia.
Qed.

Lemma insertion n i j : i < n -> 0 < j <= i ->
  j-1 < j < n /\ n-(i+1) < n-i.
Proof. lia. Qed.

Lemma heap_step start last :
  last > 1 -> start <= last/2 ->
  (if start =? 0 then start + (last-1) else (start-1)+last) < start+last /\
  (start = 0 -> 0 < last-1 < last) /\ (0 < start -> start-1 < last).
Proof.
  pose proof (Nat.div_mod last 2 ltac:(lia)). intros.
  destruct (start =? 0) eqn:E; [apply Nat.eqb_eq in E|apply Nat.eqb_neq in E]; lia.
Qed.

Lemma descend parent last :
  parent < last/2 ->
  parent < 2*parent+1 < last /\ 2*parent+2 <= last /\
  forall child, 2*parent+1 <= child < last -> last-child < last-parent.
Proof. pose proof (Nat.div_mod last 2 ltac:(lia)). repeat split; intros; lia. Qed.

(* Keep all pieces in slice order. Retired spans are ghost data,
   including empty and singleton children. Only ready spans get IDs. *)
Record span := Span { base : nat; data : list A; ready : bool }.
Definition child a xs := Span a xs (1 <? length xs).
Definition positions p := seq (base p) (length (data p)).
Definition work := filter ready.
Definition values := flat_map data.
Definition slots := flat_map positions.

Inductive report (allow : bool) (p : span) : list span -> Prop :=
| Sorted ys : swaps (data p) ys -> report allow p [Span (base p) ys false]
| Divided pivot answer ys a b :
    allow = true -> pivot < length (data p) ->
    partition (data p) pivot answer = Some (ys,a,b) ->
    report allow p [child (base p) (firstn a ys);
                    Span (base p+a) (firstn (b-a) (skipn a ys)) false;
                    child (base p+b) (skipn b ys)].

Theorem reported allow p ys :
  report allow p ys ->
  Permutation (data p) (values ys) /\ slots ys = positions p /\
  length (work ys) <= if allow then 2 else 0.
Proof.
  intro R. destruct R as [ys S|pivot answer ys a b -> P R].
  - pose proof (leaf _ _ S) as Q. pose proof (Permutation_length Q) as N.
    unfold slots,values,positions,work. cbn. rewrite !app_nil_r,N. destruct allow; auto.
  - destruct (partition_total _ _ answer P) as (zs & x & y & D & Q & H & _).
    rewrite R in D. injection D as <- <- <-.
    pose proof (Permutation_length Q) as N.
    unfold slots,values,positions,work,child. cbn [flat_map filter data ready base].
    rewrite !app_nil_r. split.
    + replace (skipn b ys) with (skipn (b-a) (skipn a ys))
        by (rewrite skipn_skipn; f_equal; lia).
      now rewrite !firstn_skipn.
    + split.
      * rewrite !length_firstn, !length_skipn.
        replace (Nat.min a (length ys)) with a by lia.
        replace (Nat.min (b-a) (length ys-a)) with (b-a) by lia.
        replace (base p+b) with (base p+a+(b-a)) by lia.
        rewrite <- !seq_app. f_equal. lia.
      * destruct (1 <? _), (1 <? _); cbn; lia.
Qed.

(* The caller installs reports only after the barrier. Work IDs skip
   retired pieces. Interleaving order never affects placement. *)
Fixpoint install xs (f : nat -> list span) :=
  match xs with
  | [] => []
  | x::tail => if ready x
               then f 0 ++ install tail (fun i => f (S i))
               else x :: install tail f
  end.

Lemma assemble allow xs f :
  (forall i p, nth_error (work xs) i = Some p -> report allow p (f i)) ->
  let ys := install xs f in
  Permutation (values xs) (values ys) /\ slots xs = slots ys /\
  length (work ys) <= length (work xs) * (if allow then 2 else 0).
Proof.
  cbv zeta. unfold work, values, slots. revert f.
  induction xs as [|p xs IH]; intros f F; [cbn; auto|].
  cbn [install filter flat_map] in *. destruct (ready p) eqn:E.
  - destruct (reported _ _ _ (F 0 p eq_refl)) as (P & S0 & H).
    destruct (IH (fun i => f (S i)) (fun i => F (S i))) as (Q & S1 & K).
    rewrite !flat_map_app, filter_app, length_app. cbn [length].
    unfold values in P. unfold slots in S0. unfold work in H.
    split; [now apply Permutation_app|]. split; [now rewrite S0,S1|]. nia.
  - destruct (IH f F) as (Q & S0 & K).
    cbn [flat_map filter]. rewrite E. split; [now apply Permutation_app|].
    split; [now rewrite S0|exact K].
Qed.

Definition returned allow s xs f :=
  forall id p, In id (KernelPool.completed s) ->
    nth_error (work xs) id = Some p -> report allow p (f id).

Theorem wave allow s xs f h :
  KernelPool.reachable h (length (work xs)) s ->
  KernelPool.barrier s -> returned allow s xs f ->
  KernelPool.live s = [] /\
  (forall t, ~ KernelPool.step (length (work xs)) s t) /\
  Permutation (values xs) (values (install xs f)) /\ slots xs = slots (install xs f) /\
  length (work (install xs f)) <= length (work xs) * (if allow then 2 else 0).
Proof.
  intros K B R. destruct (KernelPool.joined _ _ _ K B) as (r & d & Eq & _ & P).
  split; [now rewrite Eq|]. split; [exact (KernelPool.quiescent _ _ _ K B)|].
  apply assemble. intros i p I. apply R; [|exact I].
  rewrite Eq. cbn. apply (Permutation_in _ (Permutation_sym P)). rewrite in_seq.
  assert (i < length (work xs)) by (rewrite <- nth_error_Some; congruence). lia.
Qed.

Lemma apart xs ys (x : nat) : NoDup (xs ++ ys) -> In x xs -> ~In x ys.
Proof.
  intros D X Y. pose proof (proj1 (NoDup_count_occ Nat.eq_dec _) D x) as N.
  rewrite count_occ_app in N.
  apply (proj1 (count_occ_In Nat.eq_dec _ _)) in X,Y. lia.
Qed.

Lemma uses_slot xs i p x :
  nth_error (work xs) i = Some p -> In x (positions p) -> In x (slots xs).
Proof.
  intros I X. apply nth_error_In in I. unfold work in I. apply filter_In in I.
  unfold slots. apply in_flat_map. exists p. tauto.
Qed.

Lemma disjoint xs i j p q x :
  NoDup (slots xs) ->
  nth_error (work xs) i = Some p -> nth_error (work xs) j = Some q ->
  In x (positions p) -> In x (positions q) -> i = j.
Proof.
  revert i j. induction xs as [|r xs IH]; intros i j D I J X Y.
  - destruct i; discriminate.
  - change (NoDup (positions r ++ slots xs)) in D.
    pose proof (NoDup_app_remove_l _ _ D) as D1.
    unfold work in I,J. cbn [filter] in I,J. destruct (ready r).
    + destruct i,j; cbn in I,J; [reflexivity| | |f_equal; eapply IH; eauto].
      * injection I as ->. exact (False_rect _ (apart _ _ _ D X (uses_slot _ _ _ _ J Y))).
      * injection J as ->. exact (False_rect _ (apart _ _ _ D Y (uses_slot _ _ _ _ I X))).
    + eapply IH; eauto.
Qed.

(* In-place descriptor table. During a splitting round, read slot i
   before adding its zero, one or two children to the left of the
   suffix produced by higher slots. Only [0,i) is still unread. *)
Theorem backward k n i used children :
  k < 6 -> n <= 2^k -> i < n ->
  used <= 2 * (n - S i) -> children <= 2 ->
  n <= 32 /\ used+children <= 2*(n-i) /\
  i <= 64-used-children /\ 64-used-children+children = 64-used.
Proof.
  intros K N I U C.
  assert (P : 2^k <= 2^5) by (apply Nat.pow_le_mono_r; lia).
  cbn in P. lia.
Qed.

(* Read the suffix forward before writing each destination slot. *)
Theorem compact n i :
  n <= 64 -> i < n ->
  i <= 64-n+i < 64 /\ forall j, i < j < n -> i < 64-n+j.
Proof. intros. split; intros; lia. Qed.

Section Schedule.
Context (input : list A).

Inductive rounds : nat -> list span -> Prop :=
| Begin : rounds 0 [child 0 input]
| Advance k xs h s f : rounds k xs -> k < 6 ->
    KernelPool.reachable h (length (work xs)) s -> KernelPool.barrier s ->
    returned true s xs f -> rounds (S k) (install xs f).

Theorem frontier k xs : rounds k xs ->
  Permutation input (values xs) /\ slots xs = seq 0 (length input) /\
  length (work xs) <= 2^k /\ 2^k <= 64.
Proof.
  intro R. induction R as [|k xs h s f R [P [I [C D]]] K T B F].
  - unfold values,slots,positions,work,child. cbn. rewrite !app_nil_r.
    destruct (length input) as [|[|n]]; cbn; repeat split; try reflexivity; lia.
  - destruct (wave _ _ _ _ _ T B F) as (_ & _ & Q & J & W).
    split; [now transitivity (values xs)|]. split; [congruence|].
    split; [rewrite Nat.pow_succ_r by lia; lia|].
    change (2^(S k) <= 2^6). apply Nat.pow_le_mono_r; lia.
Qed.

(* Ticket uniqueness includes still-running jobs. Any two descriptors
   that can touch the same logical slot have the same ticket. *)
Theorem workers k xs h s :
  rounds k xs -> KernelPool.reachable h (length (work xs)) s ->
  NoDup (KernelPool.issued s) /\
  (forall i j p q x, nth_error (work xs) i = Some p ->
     nth_error (work xs) j = Some q -> In x (positions p) -> In x (positions q) -> i = j).
Proof.
  intros R K. split.
  - exact (Permutation_NoDup (Permutation_sym (KernelPool.claims _ _ _ K)) (seq_NoDup _ _)).
  - intros i j p q x. apply (disjoint xs i j p q x).
    rewrite (proj1 (proj2 (frontier _ _ R))). apply seq_NoDup.
Qed.

Theorem finish k xs h s f :
  rounds k xs -> KernelPool.reachable h (length (work xs)) s ->
  KernelPool.barrier s -> returned false s xs f ->
  let ys := install xs f in
  work ys = [] /\ slots ys = seq 0 (length input) /\
  Permutation input (values ys) /\
  (forall (id : A -> nat), NoDup (map id input) -> NoDup (map id (values ys))).
Proof.
  intros R T B F ys. destruct (frontier _ _ R) as (P & I & _).
  destruct (wave _ _ _ _ _ T B F) as (_ & _ & Q & J & W). fold ys in Q,J,W.
  split; [apply length_zero_iff_nil; lia|]. split; [congruence|].
  assert (U : Permutation input (values ys)) by (now transitivity (values xs)).
  split; [exact U|]. intros id D. exact (Permutation_NoDup (Permutation_map id U) D).
Qed.
End Schedule.
End Elements.
