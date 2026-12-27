(* The dense prefix owns whole entries. Slots contain only their ordinals.
   A plan supplies the outcomes of the two fallible reservations. *)
From Stdlib Require Import List Arith Lia.
Require Import MapIndex ListSlots.
Import ListNotations.

Record header := Header { cap : nat; width : nat; cells : table }.
Record plan := Plan { fresh : option nat; dense : option nat }.
Definition fits b n := n <= cap b /\ n <= width b / 2.

Definition commit b need size t p :=
  match dense p with
  | Some c => if Nat.max need (cap b) <=? c
              then (true, Header c size t) else (false,b)
  | None => (false,b)
  end.

Lemma half_le n : n / 2 <= n.
Proof. apply Nat.Div0.div_le_upper_bound. lia. Qed.

Section Map.
Context {E K : Type} (key : E -> K) (hash : K -> nat)
  (eq : forall a b : K, {a = b} + {a <> b}).
Implicit Types (xs : list E) (x : E) (b : header).

Definition valid b xs :=
  fits b (length xs) /\ indexed key hash eq (width b) xs (cells b).

Lemma init_valid : valid (Header 0 0 blank) [].
Proof. split; [split; reflexivity|apply empty_index]. Qed.

(* None is a stuck internal operation. An ordinary error returns the
   original header, including both capacities. Zero extra is a no-op. *)
Definition reserve b xs extra p :=
  let need := length xs + extra in
  if extra =? 0 then Some (true,b) else
  if need <=? width b / 2 then Some (commit b need (width b) (cells b) p) else
  match fresh p with
  | Some size =>
      if need <=? size / 2 then
        option_map (fun it => commit b need size (snd it) p) (rebuild key hash size xs)
      else Some (false,b)
  | None => Some (false,b)
  end.

Definition reserved b xs need (r : bool * header) :=
  let y := snd r in
  if fst r then
    fits y need /\ cap b <= cap y /\ indexed key hash eq (width y) xs (cells y) /\
    (need <= width b / 2 -> width y = width b /\ cells y = cells b)
  else y = b.

Lemma commit_ok b xs need size t p :
  need <= size / 2 -> indexed key hash eq size xs t ->
  (need <= width b / 2 -> size = width b /\ t = cells b) ->
  reserved b xs need (commit b need size t p).
Proof.
  intros L I Same. unfold commit. destruct (dense p) as [c|]; [|reflexivity].
  destruct (_ <=? c) eqn:C; [|reflexivity]. apply Nat.leb_le in C.
  cbn [reserved fits fst snd width cells cap]. unfold fits. cbn [cap width].
  intuition lia.
Qed.

Theorem reserve_exact b xs extra p :
  valid b xs -> exists r, reserve b xs extra p = Some r /\ reserved b xs (length xs + extra) r.
Proof.
  intros [F I]. unfold reserve. destruct (extra =? 0) eqn:Z.
  - apply Nat.eqb_eq in Z. subst extra. rewrite Nat.add_0_r.
    eexists. split; [reflexivity|]. cbn [reserved fst snd]. auto.
  - destruct (_ <=? width b / 2) eqn:H.
    + eexists. split; [reflexivity|]. apply commit_ok; [now apply Nat.leb_le|exact I|auto].
    + apply Nat.leb_gt in H. destruct (fresh p) as [size|]; [|eexists; split; reflexivity].
      destruct (_ <=? size / 2) eqn:S; [|eexists; split; reflexivity].
      apply Nat.leb_le in S.
      assert (B : length xs <= size) by (pose proof (half_le size); lia).
      destruct (rehash key hash eq size xs (unique_keys _ _ _ _ _ _ I) B)
        as [t [R J]]. rewrite R. eexists. split; [reflexivity|].
      apply commit_ok; [exact S|exact J|lia].
Qed.

(* The old half-full test and the post-reserve width check agree.
   The original vacancy can be reused only in the unchanged case. *)
Theorem reserve_width b xs y :
  valid b xs -> reserved b xs (length xs + 1) (true,y) ->
  if length xs =? width b / 2 then width y <> width b
  else width y = width b /\ cells y = cells b.
Proof.
  intros [[_ L] _] Post. cbn [reserved fst snd] in Post.
  destruct Post as [[_ B] [_ [_ Same]]]. destruct (_ =? _) eqn:H.
  - apply Nat.eqb_eq in H. intro W. rewrite W in B. lia.
  - apply Nat.eqb_neq in H. apply Same. lia.
Qed.

(* Both ways of growing the dense List preserve the entire prefix. In
   the relocating case every slot at the old address becomes vacant. *)
Theorem reserve_dense b xs extra p r :
  valid b xs -> reserve b xs extra p = Some r ->
  let y := snd r in
  valid y xs /\
  slot_image xs (cap b) ++ repeat None (cap y - cap b) = slot_image xs (cap y) /\
  move_slots (length xs) (slot_image xs (cap b)) (repeat None (cap y)) =
    Some (repeat None (cap b),slot_image xs (cap y)).
Proof.
  intros V Run y. pose proof V as [[C _] _].
  destruct (reserve_exact _ _ extra p V) as [u [R Post]]. rewrite Run in R. injection R as <-.
  assert (H : valid y xs /\ cap b <= cap y).
  { unfold reserved in Post. fold y in Post.
    destruct (fst r).
    - destruct Post as [[A B] [Grow [I _]]]. split; [|exact Grow].
      split; [unfold fits; lia|exact I].
    - rewrite Post. auto. }
  destruct H as [W G]. split; [exact W|]. split; [now apply extend_slots|now apply move_all_exact].
Qed.

Theorem lookup_miss b xs k :
  valid b xs -> ~ In k (map key xs) ->
  let slot := probe key hash eq (width b) xs (cells b) k in
  (width b = 0 /\ slot = None) \/
  exists i, slot = Some i /\ i < width b /\ cells b i = None.
Proof.
  intros [[_ L] I] Fresh. rewrite (absent _ _ _ _ _ _ _ Fresh).
  destruct (Nat.eq_dec (width b) 0) as [Z|P].
  - rewrite Z. left. split; reflexivity.
  - right. pose proof (Nat.div_lt (width b) 2 ltac:(lia) ltac:(lia)).
    exact (first_open _ _ _ _ _ _ k I ltac:(lia)).
Qed.

Inductive reason := Duplicate | Allocation.
Record result := Done { after : header; kept : list E; failed : option (reason * E) }.

Definition store b xs x i :=
  Done (Header (cap b) (width b) (write (cells b) i (length xs))) (xs ++ [x]) None.

Definition insert b xs x p :=
  let slot := probe key hash eq (width b) xs (cells b) (key x) in
  if match slot with Some i => match cells b i with Some _ => true | _ => false end
                    | None => false end
  then Some (Done b xs (Some (Duplicate,x)))
  else match reserve b xs 1 p with
  | None => None
  | Some (false,y) => Some (Done y xs (Some (Allocation,x)))
  | Some (true,y) =>
      let dest := if length xs =? width b / 2 then vacancy hash (width y) (cells y) (key x)
                  else slot in
      option_map (store y xs x) dest
  end.

Definition outcome b xs x p r :=
  match failed r with
  | Some (why,y) => after r = b /\ kept r = xs /\ y = x /\
      match why with
      | Duplicate => In (key x) (map key xs)
      | Allocation => ~ In (key x) (map key xs) /\ reserve b xs 1 p = Some (false,b)
      end
  | None => ~ In (key x) (map key xs) /\ kept r = xs ++ [x] /\
      cap b <= cap (after r) /\
      store_last (length xs) (slot_image xs (cap (after r))) x =
        Some (slot_image (kept r) (cap (after r)))
  end.

Theorem duplicate b xs x p :
  valid b xs -> In (key x) (map key xs) ->
  insert b xs x p = Some (Done b xs (Some (Duplicate,x))).
Proof.
  intros [_ I] D. apply in_map_iff in D as (y & H & Y).
  destruct (In_nth_error _ _ Y) as [j J].
  destruct (lookup_hit _ _ _ _ _ _ _ _ I J) as (i & _ & P & T).
  unfold insert. now rewrite <- H, P, T.
Qed.

Theorem insert_exact b xs x p :
  valid b xs -> exists r, insert b xs x p = Some r /\
    valid (after r) (kept r) /\ outcome b xs x p r.
Proof.
  intro V. destruct (in_dec eq (key x) (map key xs)) as [D|Fresh].
  { exists (Done b xs (Some (Duplicate,x))). split; [exact (duplicate _ _ _ _ V D)|].
    split; [exact V|]. cbn [outcome failed after kept]. auto. }
  pose proof V as [[C L] I].
  unfold insert.
  assert (Miss : match probe key hash eq (width b) xs (cells b) (key x) with
    | Some i => match cells b i with Some _ => true | None => false end
    | None => false end = false).
  { destruct (lookup_miss _ _ _ V Fresh) as [[_ M]|(i & M & _ & Free)].
    - now rewrite M.
    - now rewrite M, Free. }
  rewrite Miss, (absent _ _ _ _ _ _ _ Fresh).
  destruct (reserve_exact _ _ 1 p V) as [[ok y] [R Post]]. rewrite R.
  destruct ok.
  - cbn [reserved fst snd] in Post. destruct Post as [[A B] [Grow [J Same]]].
    pose proof (half_le (width y)) as Limit.
    destruct (first_open _ _ _ _ _ _ (key x) J ltac:(lia)) as (i & Open & Bound & Free).
    assert (Dest : (if length xs =? width b / 2 then vacancy hash (width y) (cells y) (key x)
                    else vacancy hash (width b) (cells b) (key x)) = Some i).
    { destruct (_ =? _) eqn:H; [exact Open|]. apply Nat.eqb_neq in H.
      destruct (Same ltac:(lia)) as [W T]. now rewrite W, T in Open. }
    rewrite Dest. exists (store y xs x i). split; [reflexivity|].
    split.
    + split; cbn [store kept after cap width cells].
      * unfold fits. rewrite length_app. cbn [length]. exact (conj A B).
      * exact (place _ _ _ _ _ _ _ _ J Fresh Bound Open Free).
    + cbn [outcome failed store kept after cap]. repeat split; try assumption.
      apply store_last_exact. lia.
  - change (y = b) in Post. subst y. eexists. split; [reflexivity|].
    split; [exact V|]. cbn [outcome failed kept after]. auto.
Qed.

Definition returned r := match failed r with None => [] | Some (_,y) => [y] end.

(* Resources of the actual key and value, including distinct owners
   of equal keys. The scalar table carries no such resources. *)
Theorem owners_exact b xs x p r (owners : E -> list nat) :
  valid b xs -> insert b xs x p = Some r ->
  let before := flat_map owners (xs ++ [x]) in
  let final := flat_map owners (kept r ++ returned r) in
  final = before /\ (NoDup before -> NoDup final).
Proof.
  intros V Run. destruct (insert_exact _ _ x p V) as [u [R [_ Post]]].
  rewrite Run in R. injection R as <-. unfold outcome in Post. unfold returned.
  destruct (failed r) as [[why y]|].
  - destruct Post as [_ [-> [-> _]]]. auto.
  - destruct Post as [_ [-> _]]. rewrite app_nil_r. auto.
Qed.
End Map.
