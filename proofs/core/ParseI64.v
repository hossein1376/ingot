(* Arithmetic of std.text.parse_i64_prefix after the optional sign. *)
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition digit d := 0 <= d <= 9.
Definition limit (negative : bool) := if negative then -(2^63) else 1-2^63.
Definition fits x := -(2^63) <= x < 2^63.
Definition wrap x := (x + 2^63) mod (2^64) - 2^63.
Definition bound n v := 1 - 10^n <= v <= 0.
Definition step v d := v*10 - d.
Definition fast v d := wrap (wrap (v*10) - d).
Definition checked negative (acc : option Z) d :=
  match acc with
  | None => None
  | Some v => if v <? Z.quot (limit negative + d) 10
              then None else Some (step v d)
  end.

(* Truncation towards zero gives a ceiling for the negative numerator. *)
Theorem threshold negative v d :
  digit d -> (Z.quot (limit negative + d) 10 <= v <-> limit negative <= step v d).
Proof.
  intros D. unfold digit in D. unfold step.
  assert (N : limit negative + d <= 0) by (destruct negative; unfold limit; lia).
  pose proof (Z.quot_rem (limit negative + d) 10 ltac:(lia)).
  pose proof (Z.rem_nonpos _ 10 ltac:(lia) N).
  pose proof (Z.rem_bound_abs (limit negative + d) 10 ltac:(lia)). lia.
Qed.

Lemma wrap_exact v : fits v -> wrap v = v.
Proof. unfold fits, wrap. intro. rewrite Z.mod_small by lia. lia. Qed.

Theorem step_safe negative n v d :
  0 <= n < 18 -> bound n v -> digit d ->
  bound (Z.succ n) (step v d) /\ fits (v*10) /\ fits (step v d) /\
  fast v d = step v d /\ checked negative (Some v) d = Some (step v d).
Proof.
  intros N V D. pose proof D as B. unfold digit in B. unfold bound in *.
  assert (L : 1 - 10^(Z.succ n) <= step v d <= 0).
  { rewrite Z.pow_succ_r by lia. unfold step. lia. }
  pose proof (Z.pow_le_mono_r 10 (Z.succ n) 18 ltac:(lia) ltac:(lia)).
  assert (M : fits (v*10)) by (unfold fits; unfold step in L; lia).
  assert (S : fits (step v d)) by (unfold fits; lia).
  assert (C : Z.quot (limit negative + d) 10 <= v).
  { apply (threshold _ _ _ D). destruct negative; unfold limit; lia. }
  split; [exact L|]. split; [exact M|]. split; [exact S|]. split.
  - unfold fast. rewrite (wrap_exact _ M). now apply wrap_exact.
  - unfold checked. now rewrite (proj2 (Z.ltb_ge _ _) C).
Qed.

Theorem prefix_exact negative xs :
  Forall digit xs -> (length xs <= 18)%nat ->
  let v := fold_left step xs 0 in
  bound (Z.of_nat (length xs)) v /\
  fold_left fast xs 0 = v /\ fold_left (checked negative) xs (Some 0) = Some v.
Proof.
  induction xs as [|d xs IH] using rev_ind; intros Digits N.
  - split; [change (0 <= 0 <= 0); lia|auto].
  - apply Forall_app in Digits as [Ds D]. apply Forall_inv in D.
    rewrite length_app in N. cbn [length] in N.
    destruct (IH Ds ltac:(lia)) as [B [Fast Check]].
    rewrite !fold_left_app, length_app, Fast, Check. cbn [length fold_left].
    rewrite Nat.add_1_r, Nat2Z.inj_succ.
    destruct (step_safe negative (Z.of_nat (length xs)) _ d ltac:(lia) B D)
      as (L & _ & _ & F & C). auto.
Qed.

(* Starting the unchanged checked loop at the same input offset preserves
   its accumulator, including a later range failure. *)
Corollary checked_suffix negative xs ys :
  Forall digit xs -> (length xs <= 18)%nat ->
  fold_left (checked negative) (xs ++ ys) (Some 0) =
  fold_left (checked negative) ys (Some (fold_left fast xs 0)).
Proof.
  intros D N. destruct (prefix_exact negative xs D N) as [_ [F C]].
  now rewrite fold_left_app, F, C.
Qed.

Corollary first_digit negative d xs :
  digit d -> Forall digit xs -> (length xs <= 17)%nat ->
  let v := fold_left fast xs (-d) in
  fits (-d) /\ fold_left (checked negative) (d :: xs) (Some 0) = Some v /\
  forall ys, fold_left (checked negative) ((d :: xs) ++ ys) (Some 0) =
             fold_left (checked negative) ys (Some v).
Proof.
  intros D Ds N v.
  destruct (step_safe negative 0 0 d ltac:(lia) ltac:(unfold bound; lia) D)
    as (_ & _ & S & E & _).
  replace (step 0 d) with (-d) in S, E by (unfold step; lia).
  destruct (prefix_exact negative (d :: xs) (Forall_cons d D Ds) ltac:(cbn; lia))
    as [_ [F C]].
  assert (A : fold_left fast (d :: xs) 0 = v) by (cbn [fold_left]; now rewrite E).
  rewrite <- F, A in C.
  split; [exact S|]. split; [exact C|]. intro ys. now rewrite fold_left_app, C.
Qed.
