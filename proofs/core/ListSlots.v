(* Typed storage for a contiguous array. Moving an element carries its
   complete value, including the resource and loan fields. *)
From Stdlib Require Import List Bool Arith Lia.
Import ListNotations.

Section Array.
Context {A : Type}.

Definition slot_image (xs : list A) cap :=
  map (@Some A) xs ++ repeat None (cap - length xs).

(* Read a live source and write a vacant destination, first to last.
   The returned pair exposes both blocks before the old one is freed. *)
Fixpoint move_slots n (src dst : list (option A)) :=
  match n with
  | 0 => Some (src,dst)
  | S i =>
      match src,dst with
      | Some v::ss, None::ds =>
          match move_slots i ss ds with
          | Some (s,d) => Some (None::s,Some v::d)
          | None => None
          end
      | _,_ => None
      end
  end.

Fixpoint store_last n (slots : list (option A)) (x : A) :=
  match n,slots with
  | 0,None::tail => Some (Some x::tail)
  | S i,Some v::tail => option_map (cons (Some v)) (store_last i tail x)
  | _,_ => None
  end.

Lemma move_prefix (xs : list A) src dst :
  move_slots (length xs) (map (@Some A) xs ++ src) (repeat None (length xs) ++ dst) =
    Some (repeat None (length xs) ++ src, map (@Some A) xs ++ dst).
Proof.
  induction xs; [reflexivity|]. cbn [length move_slots map repeat app]. now rewrite IHxs.
Qed.

Theorem move_all_exact (xs : list A) cap bigger :
  length xs <= cap -> cap <= bigger ->
  move_slots (length xs) (slot_image xs cap) (repeat None bigger) =
    Some (repeat None cap,slot_image xs bigger).
Proof.
  intros L C. unfold slot_image.
  assert (E : repeat (@None A) bigger =
    repeat None (length xs) ++ repeat None (bigger - length xs)).
  { rewrite <- repeat_app. f_equal. lia. }
  rewrite E, move_prefix, <- repeat_app.
  now replace (length xs + (cap - length xs)) with cap by lia.
Qed.

Lemma extend_slots (xs : list A) cap bigger :
  length xs <= cap -> cap <= bigger ->
  slot_image xs cap ++ repeat None (bigger-cap) = slot_image xs bigger.
Proof.
  intros L C. unfold slot_image. rewrite <- app_assoc, <- repeat_app.
  now replace (cap - length xs + (bigger - cap)) with (bigger - length xs) by lia.
Qed.

Theorem store_last_exact (xs : list A) cap x :
  length xs < cap ->
  store_last (length xs) (slot_image xs cap) x = Some (slot_image (xs ++ [x]) cap).
Proof.
  revert cap. induction xs as [|v xs IH]; intros [|cap] L; try lia.
  - unfold slot_image. cbn. now rewrite Nat.sub_0_r.
  - cbn [slot_image map app length store_last Nat.sub]. specialize (IH cap ltac:(cbn in L; lia)).
    unfold slot_image in IH. now rewrite IH.
Qed.

Theorem slot_at_index (xs : list A) cap i :
  length xs <= cap ->
  nth_error (slot_image xs cap) i =
    if i <? length xs then option_map (@Some A) (nth_error xs i)
    else if i <? cap then Some None else None.
Proof.
  intro L. unfold slot_image. destruct (i <? length xs) eqn:B.
  - apply Nat.ltb_lt in B. rewrite nth_error_app1 by (rewrite length_map; lia).
    now rewrite nth_error_map.
  - apply Nat.ltb_ge in B. rewrite nth_error_app2, length_map by (rewrite length_map; lia).
    destruct (i <? cap) eqn:C.
    + apply Nat.ltb_lt in C. now apply nth_error_repeat; lia.
    + apply Nat.ltb_ge in C. apply nth_error_None. rewrite repeat_length. lia.
Qed.
End Array.
