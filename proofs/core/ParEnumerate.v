(* A lawful Split denotes its remaining items. Index bases and lengths
   are nonnegative, including the exclusive end of an exhausted input. *)
From Stdlib Require Import List Arith ZArith Lia Permutation.
Require Import Storage Loans.
Require ParRange KernelPool SharedChunks ParZip.
Import ListNotations.
Open Scope nat_scope.

Definition fits b n :=
  (Z.of_nat b <= ParRange.limit /\ Z.of_nat n <= ParRange.limit - Z.of_nat b)%Z.

Theorem bounds b n m :
  fits b n -> m <= n ->
  (0 <= ParRange.limit - Z.of_nat b <= ParRange.limit)%Z /\
  fits b m /\ fits (b+m) (n-m) /\
  (Z.of_nat b + Z.of_nat m = Z.of_nat (b+m) /\ Z.of_nat (b+m) <= ParRange.limit)%Z /\
  (m < n -> (Z.of_nat (b+m) < ParRange.limit /\
             Z.of_nat (b+m) + 1 <= ParRange.limit)%Z).
Proof. unfold fits. intros. repeat split; lia. Qed.

Section Iterator.
Context {A : Type}.

Definition number b (xs : list A) := combine (seq b (length xs)) xs.
Lemma size b xs : length (number b xs) = length xs.
Proof. unfold number. now rewrite length_combine, length_seq, Nat.min_id. Qed.

Theorem ordered b xs :
  split (number b xs) = (seq b (length xs), xs) /\
  NoDup (map fst (number b xs)).
Proof.
  unfold number. split; [apply combine_split, length_seq|].
  replace (map fst (combine (seq b (length xs)) xs)) with (seq b (length xs)).
  - apply seq_NoDup.
  - revert b. induction xs; intro b; cbn; [reflexivity|f_equal; apply IHxs].
Qed.

Theorem ordinal b xs j k x :
  nth_error (number b xs) j = Some (k,x) <->
  nth_error xs j = Some x /\ k = b+j.
Proof.
  unfold number. rewrite ParZip.ordinal, nth_error_seq.
  destruct (j <? length xs) eqn:E.
  - intuition congruence.
  - apply Nat.ltb_ge in E. rewrite (proj2 (nth_error_None _ _) E). intuition congruence.
Qed.

(* A miss leaves both base and input untouched. On success exactly one
   underlying next supplies the head, and only then is base incremented. *)
Definition pull b (xs : list A) :=
  match xs with
  | [] => (None,b,xs)
  | x::tail => (Some (b,x),S b,tail)
  end.

Theorem next b xs :
  fits b (length xs) ->
  match xs with
  | [] => pull b xs = (None,b,xs)
  | x::tail => pull b xs = (Some (b,x),S b,tail) /\
               fits (S b) (length tail) /\ number b xs = (b,x)::number (S b) tail
  end.
Proof.
  destruct xs; [reflexivity|]. unfold fits. cbn [length]. intro F.
  split; [reflexivity|]. split; [lia|reflexivity].
Qed.

(* The last possible index is MAX-1. Empty polls at MAX never add one. *)
Theorem final b (x : A) :
  Z.of_nat b = (ParRange.limit-1)%Z ->
  fits b 1 /\ pull b [x] = (Some (b,x),S b,[]) /\
  Z.of_nat (S b) = ParRange.limit /\ fits (S b) 0 /\
  pull (S b) [] = (None,S b,[]).
Proof. unfold fits. intro B. repeat split; try reflexivity; lia. Qed.

Theorem split_at b xs m :
  fits b (length xs) -> m <= length xs ->
  let l := firstn m xs in let r := skipn m xs in
  fits b (length l) /\ fits (b+m) (length r) /\
  number b l = firstn m (number b xs) /\
  number (b+m) r = skipn m (number b xs) /\
  number b l ++ number (b+m) r = number b xs.
Proof.
  intros F M. cbv zeta. destruct (bounds _ _ _ F M) as (_ & L & R & _).
  unfold number. rewrite length_firstn, Nat.min_l by exact M. rewrite length_skipn.
  destruct (ParZip.split_at (seq b (length xs)) xs m
    ltac:(unfold ParZip.remaining; rewrite length_seq; lia)) as (_ & _ & X & Y & Z).
  assert (P : firstn m (seq b (length xs)) = seq b m).
  { replace (length xs) with (m + (length xs - m)) by lia.
    rewrite seq_app, firstn_app, length_seq, Nat.sub_diag, firstn_all2 by (rewrite length_seq; lia).
    now rewrite firstn_O, app_nil_r. }
  rewrite P in X,Z. rewrite skipn_seq in Y,Z. auto.
Qed.
End Iterator.

(* A worker materializes the item directly at one local ordinal. Each
   enumerate contributes its own base, even underneath another zip. *)
Inductive plan :=
| Chunk (v : ParZip.view)
| Zip (l r : plan)
| Enumerate (b : nat) (p : plan).

Inductive item :=
| Slot (v : ParZip.view) (j : nat)
| Pair (x y : item)
| Indexed (k : nat) (x : item).

Fixpoint count p :=
  match p with
  | Chunk v => ParZip.items v
  | Zip l r => Nat.min (count l) (count r)
  | Enumerate _ q => count q
  end.

Fixpoint sequence p :=
  match p with
  | Chunk v => map (Slot v) (seq 0 (ParZip.items v))
  | Zip l r => map (fun t => Pair (fst t) (snd t)) (combine (sequence l) (sequence r))
  | Enumerate b q => map (fun t => Indexed (fst t) (snd t)) (number b (sequence q))
  end.

Fixpoint direct p j :=
  match p with
  | Chunk v => Slot v j
  | Zip l r => Pair (direct l j) (direct r j)
  | Enumerate b q => Indexed (b+j) (direct q j)
  end.

Fixpoint checked p :=
  match p with
  | Chunk v => fits 0 (ParZip.items v)
  | Zip l r => checked l /\ checked r
  | Enumerate b q => fits b (count q) /\ checked q
  end.

Fixpoint bounded x :=
  match x with
  | Slot v j => j < ParZip.items v
  | Pair x y => bounded x /\ bounded y
  | Indexed k x => (Z.of_nat k < ParRange.limit)%Z /\ bounded x
  end.

Lemma length_sequence p : length (sequence p) = count p.
Proof.
  induction p; cbn [sequence count]; rewrite length_map.
  - apply length_seq.
  - now rewrite length_combine, IHp1, IHp2.
  - now rewrite size.
Qed.

Theorem alignment p j :
  checked p -> j < count p ->
  nth_error (sequence p) j = Some (direct p j) /\ bounded (direct p j).
Proof.
  induction p as [v|l L r R|b q Q]; cbn [checked count sequence direct bounded].
  - intros _ J. rewrite nth_error_map, nth_error_seq, (proj2 (Nat.ltb_lt _ _) J).
    now split.
  - intros [A B] J. destruct (L A ltac:(lia)) as [X M], (R B ltac:(lia)) as [Y N].
    rewrite nth_error_map, (proj2 (ParZip.ordinal _ _ _ _ _) (conj X Y)). auto.
  - intros [F C] J. destruct (Q C J) as [X M].
    rewrite nth_error_map, (proj2 (ordinal b _ _ _ _) (conj X eq_refl)).
    split; [reflexivity|]. unfold fits in F. split; [lia|exact M].
Qed.

(* Adding indices preserves the input footprint. In particular the
   callback still receives the same slice permissions in the same order. *)
Fixpoint erase p :=
  match p with
  | Chunk v => Chunk v
  | Zip l r => Zip (erase l) (erase r)
  | Enumerate _ q => erase q
  end.
Fixpoint grants x :=
  match x with
  | Slot v j => [ParZip.piece v j]
  | Pair x y => grants x ++ grants y
  | Indexed _ x => grants x
  end.

Theorem unchanged p j :
  count (erase p) = count p /\ grants (direct (erase p) j) = grants (direct p j).
Proof. induction p; cbn [count erase direct grants]; intuition congruence. Qed.

Definition jobs p g := Z.to_nat (ParRange.count (Z.of_nat (count p)) g).
Definition owns p g id j :=
  ParRange.owns (Z.of_nat (count p)) g (Z.of_nat id) (Z.of_nat j).
Definition active H p g s worker r :=
  exists id j, In (worker,id) (KernelPool.running s) /\ owns p g id j /\
    (In r (grants (direct p j)) \/ (SharedChunks.authorized H r /\ access r = Shared)).

(* Equality of the job count and access relation transports pairwise
   compatibility from the same plan without numbering. *)
Theorem preservation H p g s worker r :
  jobs (erase p) g = jobs p g /\
  (active H (erase p) g s worker r <-> active H p g s worker r).
Proof.
  unfold jobs, active, owns. rewrite (proj1 (unchanged p 0)). split; [reflexivity|].
  split; intros (id & j & I & O & R); exists id,j; refine (conj I (conj O _)).
  - now rewrite (proj2 (unchanged p j)) in R.
  - now rewrite (proj2 (unchanged p j)).
Qed.

Lemma limit p : checked p -> (Z.of_nat (count p) <= ParRange.limit)%Z.
Proof.
  induction p; cbn [checked count]; unfold fits in *; intros; intuition lia.
Qed.

Theorem worker p g id j :
  checked p -> (g <= ParRange.limit)%Z -> owns p g id j ->
  j < count p /\ nth_error (sequence p) j = Some (direct p j) /\ bounded (direct p j).
Proof.
  intros P G O. assert (J : j < count p).
  { pose proof (limit p P). unfold owns in O.
    destruct (Nat.eq_dec (count p) 0) as [E|E].
    - rewrite E in O. exfalso. exact (proj2 (ParRange.empty g) _ _ O).
    - pose proof (ParRange.item_bound (Z.of_nat (count p)) _ _ _ ltac:(lia) G O). lia. }
  exact (conj J (alignment _ _ P J)).
Qed.

Theorem joined H p g h s :
  checked p -> (g <= ParRange.limit)%Z ->
  KernelPool.reachable h (jobs p g) s -> KernelPool.barrier s ->
  (forall j, j < length (sequence p) ->
    exists id, count_occ Nat.eq_dec (KernelPool.completed s) id = 1 /\ owns p g id j /\
               forall other, owns p g other j -> other = id) /\
  (forall i r, ~ active H p g s i r) /\ (forall t, ~ KernelPool.step (jobs p g) s t).
Proof.
  intros P G K B. split.
  - rewrite length_sequence. intros j J.
    assert (N : (0 < Z.of_nat (count p) <= ParRange.limit)%Z) by (pose proof (limit p P); lia).
    exact (proj1 (ParRange.after_join _ _ _ _ N G K B) (Z.of_nat j) ltac:(lia)).
  - split; [|exact (KernelPool.quiescent _ _ _ K B)].
    destruct (KernelPool.joined _ _ _ K B) as (xs & ys & -> & _).
    intros i r [id [j [[] _]]].
Qed.

(* Check each leaf once and every pair of exclusive inputs at the zip
   that first brings them together, even if two leaves name one view. *)
Fixpoint leaves p :=
  match p with
  | Chunk v => [v]
  | Zip l r => leaves l ++ leaves r
  | Enumerate _ q => leaves q
  end.
Definition apart l r :=
  forall a b, In a (leaves l) -> In b (leaves r) -> ParZip.independent a b.
Fixpoint valid H p :=
  match p with
  | Chunk v => ParZip.valid H v
  | Zip l r => valid H l /\ valid H r /\ apart l r
  | Enumerate _ q => valid H q
  end.

Lemma source H p j x :
  valid H p -> j < count p -> In x (grants (direct p j)) ->
  exists v, In v (leaves p) /\ ParZip.valid H v /\
            j < ParZip.items v /\ x = ParZip.piece v j.
Proof.
  induction p as [v|l L r R|b q Q]; cbn [valid count direct grants leaves].
  - intros V J [<-|[]]. exists v. cbn. auto.
  - intros [A [B D]] J X. rewrite in_app_iff in X. destruct X as [X|X].
    + destruct (L A ltac:(lia) X) as (v & I & T). exists v. rewrite in_app_iff. auto.
    + destruct (R B ltac:(lia) X) as (v & I & T). exists v. rewrite in_app_iff. auto.
  - exact Q.
Qed.

Theorem cross H l r i j x y :
  well_formed H -> valid H (Zip l r) -> i < count l -> j < count r ->
  In x (grants (direct l i)) -> In y (grants (direct r j)) -> compatible x y.
Proof.
  intros F [L [R D]] I J X Y.
  destruct (source _ _ _ _ L I X) as (a & A & V & M & ->).
  destruct (source _ _ _ _ R J Y) as (b & B & W & N & ->).
  exact (ParZip.paired H a b i j F V W (D a b A B) M N).
Qed.

Lemma distinct H p i j x y :
  well_formed H -> valid H p -> i < count p -> j < count p -> i <> j ->
  In x (grants (direct p i)) -> In y (grants (direct p j)) -> compatible x y.
Proof.
  intro F. induction p as [v|l L r R|b q Q]; cbn [valid count direct grants].
  - intros V I J D [<-|[]] [<-|[]]. exact (ParZip.different_items _ _ _ _ V I J D).
  - intros V I J D X Y. rewrite in_app_iff in X,Y.
    destruct X as [X|X], Y as [Y|Y].
    + exact (L (proj1 V) ltac:(lia) ltac:(lia) D X Y).
    + exact (cross H l r i j x y F V ltac:(lia) ltac:(lia) X Y).
    + apply ParZip.flip. exact (cross H l r j i y x F V ltac:(lia) ltac:(lia) Y X).
    + exact (R (proj1 (proj2 V)) ltac:(lia) ltac:(lia) D X Y).
  - exact Q.
Qed.

Theorem concurrent H p g h s i j r t :
  well_formed H -> valid H p -> checked p -> (g <= ParRange.limit)%Z ->
  KernelPool.reachable h (jobs p g) s ->
  i <> j -> active H p g s i r -> active H p g s j t -> compatible r t.
Proof.
  intros F V P G K D (a & x & A & X & R) (b & y & B & Y & T).
  pose proof (proj1 (worker _ _ _ _ P G X)) as I.
  pose proof (proj1 (worker _ _ _ _ P G Y)) as J.
  destruct R as [R|[R M]], T as [T|[T N]].
  - refine (distinct _ _ _ _ _ _ F V I J _ R T). intro E. subst y.
    assert (L : (0 < Z.of_nat (count p) <= ParRange.limit)%Z) by (pose proof (limit p P); lia).
    assert (a = b) by (apply Nat2Z.inj; exact (ParRange.disjoint _ _ _ _ _ L G X Y)).
    subst b. apply D. apply (SharedChunks.one_job s i j a); [|exact A|exact B].
    exact (Permutation_NoDup (Permutation_sym (KernelPool.claims _ _ _ K)) (seq_NoDup _ _)).
  - destruct (source _ _ _ _ V I R) as (v & _ & U & C & ->).
    apply ParZip.flip. exact (ParZip.capture _ _ _ _ F U C T N).
  - destruct (source _ _ _ _ V J T) as (v & _ & U & C & ->).
    exact (ParZip.capture _ _ _ _ F U C R M).
  - right. right. auto.
Qed.

(* Three neighboring views of one allocation. Two pairs remain,
   despite a longer first source. The three bases are independent. *)
Module Example.
Definition a := ParZip.View 5 2 100 1 Exclusive.
Definition b := ParZip.View 6 3 105 1 Exclusive.
Definition c := ParZip.View 4 2 111 1 Shared.
Definition p := Enumerate 0 (Zip (Enumerate 4 (Chunk a))
                    (Zip (Enumerate 9 (Chunk b)) (Chunk c))).
Definition block := Block 100 (repeat None 15)
  (fun u => match u with
            | 0 => Some (ParZip.extent a)
            | 1 => Some (ParZip.extent b)
            | 2 => Some (ParZip.extent c)
            | _ => None end).
Definition H := Heap 1 (fun k => if k =? 0 then Some block else None).

Example numbered :
  nth_error (sequence p) 1 = Some (Indexed 1 (Pair (Indexed 5 (Slot a 1))
                                            (Pair (Indexed 10 (Slot b 1)) (Slot c 1)))) /\
  nth_error (sequence p) 2 = None.
Proof. split; reflexivity. Qed.

Example neighboring : well_formed H /\ valid H p /\ checked p.
Proof.
  split.
  - split.
    + intros [|k] d E; [|discriminate]. injection E as <-.
      split; [vm_compute; easy|]. split; [vm_compute; easy|]. split; [vm_compute; easy|]. split.
      * intros [|[|[|u]]] [|[|[|v]]] x y D X Y M; try discriminate; try congruence;
          injection X as <-; injection Y as <-; vm_compute in M |- *; intuition congruence.
      * intros [|[|[|u]]] x X; try discriminate; injection X as <-; vm_compute; intuition congruence.
    + intros [|k] [|j] d e D X Y; try discriminate; congruence.
  - split; [|vm_compute; intuition congruence].
    cbn [valid p]. repeat split; try (vm_compute; easy); try (vm_compute; lia).
    + exists 0,block,0,(ParZip.extent a). vm_compute. intuition congruence.
    + exists 0,block,1,(ParZip.extent b). vm_compute. intuition congruence.
    + exists 0,block,2,(ParZip.extent c). vm_compute. intuition congruence.
    + intros x y [<-|[]] [<-|[]]. vm_compute. intuition congruence.
    + intros x y [<-|[]] [<-|[<-|[]]]; vm_compute; intuition congruence.
Qed.
End Example.
