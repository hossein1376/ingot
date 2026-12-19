(* Move one value out of the live prefix. The continuation receives
   the suffix immediately following the hole and must close the gap. *)
From Stdlib Require Import List Bool Arith Lia Sorting.Permutation.
Require Import ListSlots.
Import ListNotations.

Inductive removal := ShiftDown | SwapLast.

Section Slots.
Context {A : Type}.
Implicit Types (xs ys pre post : list A) (tail : list (option A)).

Fixpoint take_slot (close : list (option A) -> option (list (option A))) i es :=
  match es with
  | Some x::rest =>
      match i with
      | 0 => option_map (pair x) (close rest)
      | S j =>
          match take_slot close j rest with
          | Some (y,out) => Some (y,Some x::out)
          | None => None
          end
      end
  | _ => None
  end.

(* The vacancy moves one step right with each shift. *)
Fixpoint slide_left count tail :=
  match count with
  | 0 => Some (None::tail)
  | S n => match tail with
           | Some y::rest => option_map (cons (Some y)) (slide_left n rest)
           | _ => None
           end
  end.

Definition close_gap how count tail :=
  match how,count with
  | ShiftDown,_ => slide_left count tail
  | SwapLast,0 => Some (None::tail)
  | SwapLast,S n =>
      match take_slot (slide_left 0) n tail with
      | Some (last,rest) => Some (Some last::rest)
      | None => None
      end
  end.

(* Independent sequence specification for the surviving suffix. *)
Definition survivors how post :=
  match how with
  | ShiftDown => post
  | SwapLast =>
      match rev post with
      | [] => []
      | last::rest => last::rev rest
      end
  end.

Lemma swap_suffix post last :
  survivors SwapLast (post ++ [last]) = last::post.
Proof. unfold survivors. rewrite rev_app_distr. cbn. now rewrite rev_involutive. Qed.

Lemma survivors_perm how post : Permutation post (survivors how post).
Proof.
  destruct how; [reflexivity|]. induction post using rev_ind; [reflexivity|].
  rewrite swap_suffix. symmetry. apply Permutation_cons_append.
Qed.

Lemma take_prefix close pre x tail out :
  close tail = Some out ->
  take_slot close (length pre) (map (@Some A) pre ++ Some x::tail) =
    Some (x,map (@Some A) pre ++ out).
Proof.
  intro E. induction pre; cbn [length map app take_slot]; [now rewrite E|now rewrite IHpre].
Qed.

Lemma slide_exact post tail :
  slide_left (length post) (map (@Some A) post ++ tail) =
    Some (map (@Some A) post ++ None::tail).
Proof.
  induction post; [reflexivity|]. cbn [length map app slide_left]. now rewrite IHpost.
Qed.

Theorem close_gap_exact how post tail :
  close_gap how (length post) (map (@Some A) post ++ tail) =
    Some (map (@Some A) (survivors how post) ++ None::tail).
Proof.
  destruct how; [apply slide_exact|]. induction post as [|last post _] using rev_ind.
  - reflexivity.
  - rewrite swap_suffix, length_app, map_app, <- app_assoc, Nat.add_1_r.
    cbn [close_gap map app]. rewrite (take_prefix (slide_left 0) post last tail _ eq_refl).
    reflexivity.
Qed.

Theorem take_slot_exact how pre x post cap :
  length (pre ++ x::post) <= cap ->
  take_slot (close_gap how (length post)) (length pre) (slot_image (pre ++ x::post) cap) =
    Some (x,slot_image (pre ++ survivors how post) cap).
Proof.
  intros N. pose proof (Permutation_length (survivors_perm how post)) as L.
  unfold slot_image. rewrite !map_app, !length_app, <- !app_assoc. rewrite length_app in N.
  cbn [length map app] in *.
  replace (cap - (length pre + length (survivors how post)))
    with (S (cap - (length pre + S (length post)))) by lia.
  apply take_prefix. apply close_gap_exact.
Qed.

Theorem take_partition how pre x post :
  Permutation (pre ++ x::post) ((pre ++ survivors how post) ++ [x]).
Proof.
  rewrite <- app_assoc. apply Permutation_app_head.
  etransitivity; [apply Permutation_cons_append|].
  apply Permutation_app_tail, survivors_perm.
Qed.
End Slots.
