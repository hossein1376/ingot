(* Little-endian storage. None stands for an uninitialized byte. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt.
Import ListNotations.
Open Scope Z_scope.

Definition cell := option Z.
Definition limit : Z := 2^64.
Definition sign_bit : Z := 2^63.

Fixpoint radix (n : nat) : Z :=
  match n with O => 1 | S k => 256 * radix k end.

Fixpoint pack (n : nat) (u : Z) : list cell :=
  match n with
  | O => []
  | S k => Some (u mod 256) :: pack k (u / 256)
  end.

(* Read n bytes and ignore the trailing bytes. Reject malformed cells. *)
Fixpoint unpack (n : nat) (bs : list cell) : option Z :=
  match n with
  | O => Some 0
  | S k =>
      match bs with
      | Some b :: rest =>
          if (0 <=? b) && (b <? 256)
          then option_map (fun u => b + 256 * u) (unpack k rest)
          else None
      | _ => None
      end
  end.

Definition encode64 (z : Z) : list cell :=
  pack 8 (if z <? 0 then z + limit else z).
Definition signed (u : Z) : Z := if u <? sign_bit then u else u - limit.
Definition decode64 (bs : list cell) := option_map signed (unpack 8 bs).
Definition image (xs : list Z) := flat_map encode64 xs.

Lemma unpack_pack n u tail :
  0 <= u < radix n -> unpack n (pack n u ++ tail) = Some u.
Proof.
  revert u. induction n as [| k IH]; intros u Hu.
  - change (0 <= u < 1) in Hu. replace u with 0 by lia. reflexivity.
  - change (0 <= u < 256 * radix k) in Hu.
    pose proof (Z.mod_pos_bound u 256 ltac:(lia)) as Hb.
    assert (Hq : 0 <= u / 256 < radix k).
    { split; [apply Z.div_pos | apply Z.div_lt_upper_bound]; lia. }
    cbn [pack app unpack].
    rewrite (proj2 (Z.leb_le 0 _) (proj1 Hb)),
            (proj2 (Z.ltb_lt _ 256) (proj2 Hb)), (IH _ Hq).
    cbn [option_map andb]. f_equal.
    pose proof (Z.div_mod u 256 ltac:(lia)). lia.
Qed.

Theorem signed_roundtrip v tail :
  i64 v -> decode64 (encode64 v ++ tail) = Some v.
Proof.
  intro Hv. change (-sign_bit <= v < sign_bit) in Hv.
  assert (Hlim : limit = 2 * sign_bit) by reflexivity.
  assert (Hradix : radix 8 = limit) by reflexivity.
  unfold encode64, decode64. destruct (v <? 0) eqn:Hv0.
  - apply Z.ltb_lt in Hv0.
    rewrite unpack_pack by lia. cbn [option_map]. unfold signed.
    rewrite (proj2 (Z.ltb_ge (v + limit) sign_bit) ltac:(lia)). f_equal. lia.
  - apply Z.ltb_ge in Hv0.
    rewrite unpack_pack by lia. cbn [option_map]. unfold signed.
    rewrite (proj2 (Z.ltb_lt _ _) (proj2 Hv)). reflexivity.
Qed.

Lemma image_size xs : length (image xs) = (8 * length xs)%nat.
Proof.
  induction xs as [| v xs IH].
  - reflexivity.
  - change (length (encode64 v ++ image xs) = (8 * S (length xs))%nat).
    rewrite length_app, IH.
    assert (length (encode64 v) = 8%nat) by reflexivity. lia.
Qed.

(* Skip a byte prefix, then take the kth encoded element. *)
Lemma skip_prefix (pre tail : list cell) n :
  skipn (length pre + n) (pre ++ tail) = skipn n tail.
Proof.
  induction pre as [| b pre IH]; [reflexivity | exact IH].
Qed.

Lemma image_lookup xs k v tail :
  nth_error xs k = Some v -> i64 v ->
  decode64 (skipn (8 * k) (image xs ++ tail)) = Some v.
Proof.
  revert xs. induction k as [| k IH]; intros [| x xs] H Hv;
    cbn [nth_error] in H; try discriminate.
  - inversion H; subst x. change (decode64 ((encode64 v ++ image xs) ++ tail) = Some v).
    rewrite <- app_assoc. apply signed_roundtrip. exact Hv.
  - change (decode64 (skipn (8 * S k) ((encode64 x ++ image xs) ++ tail)) = Some v).
    rewrite <- app_assoc.
    replace (8 * S k)%nat with (length (encode64 x) + 8 * k)%nat
      by (assert (length (encode64 x) = 8%nat) by reflexivity; lia).
    rewrite skip_prefix. exact (IH xs H Hv).
Qed.
