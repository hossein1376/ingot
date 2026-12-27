(* One bin of byte_counts. Positions are absolute throughout. *)
From Stdlib Require Import ZArith Lia.
Open Scope Z_scope.

Fixpoint loop (reduce : Z -> Z) (base : Z) (f : Z -> Z) (steps : nat) :=
  match steps with
  | O => base
  | S k => reduce (loop reduce base f k + f (Z.of_nat k))
  end.
Definition sum n f := loop (fun x => x) 0 f (Z.to_nat n).
Definition wrapping modulus base n f :=
  loop (fun x => x mod modulus) base f (Z.to_nat n).

Lemma snoc n f : 0 <= n -> sum (Z.succ n) f = sum n f + f n.
Proof.
  intro H. unfold sum. rewrite Z2Nat.inj_succ by lia.
  cbn [loop]. now rewrite Z2Nat.id by lia.
Qed.

Lemma up (P : Z -> Prop) :
  P 0 -> (forall k, 0 <= k -> P k -> P (Z.succ k)) -> forall n, 0 <= n -> P n.
Proof. apply Z.le_ind. now intros ? ? ->. Qed.

Lemma bounded n f limit :
  0 <= n -> (forall k, 0 <= k < n -> 0 <= f k <= limit) ->
  0 <= sum n f <= n * limit.
Proof.
  intro N. pattern n. apply up; [| |exact N].
  - intro. change (0 <= 0 <= 0 * limit). lia.
  - intros j H IH F. rewrite snoc by lia.
    specialize (IH ltac:(intros; apply F; lia)). specialize (F j ltac:(lia)).
    rewrite Z.mul_succ_l. lia.
Qed.

(* Each evaluated addition, including intermediate partial sums, fits. *)
Theorem no_wrap m a n f limit :
  0 <= n -> (forall k, 0 <= k < n -> 0 <= f k <= limit) ->
  0 <= a -> a + n * limit < m ->
  wrapping m a n f = a + sum n f.
Proof.
  intro N. pattern n. apply up; [| |exact N].
  - intros. change (a = a + 0). lia.
  - intros j H IH F A B. pose proof (F j ltac:(lia)) as Fm.
    assert (G : forall k, 0 <= k < j -> 0 <= f k <= limit) by (intros; apply F; lia).
    pose proof (bounded _ _ _ H G).
    rewrite Z.mul_succ_l in B. rewrite snoc by lia.
    unfold wrapping in *. rewrite Z2Nat.inj_succ by lia. cbn [loop].
    rewrite Z2Nat.id, IH, Z.mod_small by (try assumption; lia). lia.
Qed.

Corollary addition_fits m a n f limit k :
  (forall j, 0 <= j < n -> 0 <= f j <= limit) ->
  0 <= a -> a + n * limit < m -> 0 <= k < n ->
  0 <= wrapping m a k f + f k < m.
Proof.
  intros F A B K. pose proof (F k K).
  assert (G : forall j, 0 <= j < k -> 0 <= f j <= limit) by (intros; apply F; lia).
  pose proof (bounded k _ _ ltac:(lia) G).
  rewrite (no_wrap m a k _ _ ltac:(lia) G) by nia. nia.
Qed.

Lemma append i n f : 0 <= i -> 0 <= n ->
  sum (i+n) f = sum i f + sum n (fun j => f (i+j)).
Proof.
  intros I N. pattern n. apply up; [| |exact N].
  - rewrite Z.add_0_r. change (sum i f = sum i f + 0). lia.
  - intros j H IH. rewrite Z.add_succ_r, !snoc, IH by lia. lia.
Qed.

Lemma combine n f g h : 0 <= n -> (forall k, f k = g k + h k) ->
  sum n f = sum n g + sum n h.
Proof.
  intros N E. pattern n. apply up; [| |exact N]; [reflexivity|].
  intros j H IH. rewrite !snoc, IH, E by lia. lia.
Qed.

Section Bin.
Variable data : Z -> Z.
Variable bin : Z.
Definition hit i := if data i =? bin then 1 else 0.
Lemma bit i : 0 <= hit i <= 1.
Proof. unfold hit. destruct (_ =? _); lia. Qed.

Definition lane i l j := hit (i+j*8+l).
Definition bank i g l := wrapping (2^16) 0 g (lane i l).
Definition lane_sum i g l := sum g (lane i l).
Definition merge i g a := wrapping (2^64) a 8 (bank i g).
Definition tail i n a := wrapping (2^64) a (n-i) (fun j => hit (i+j)).

(* One row of eight visits precisely the next eight serial positions. *)
Lemma transpose i g : 0 <= i -> 0 <= g ->
  sum i hit + sum 8 (lane_sum i g) = sum (i+g*8) hit.
Proof.
  intros I G. pattern g. apply up; [| |exact G].
  - change (sum i hit + 0 = sum (i+0) hit). now rewrite !Z.add_0_r.
  - intros j H IH.
    rewrite (combine 8 (lane_sum i (Z.succ j)) (lane_sum i j)
      (fun l => hit (i+j*8+l)) ltac:(lia)) by (intro; unfold lane_sum; now rewrite snoc).
    rewrite Z.add_assoc, IH, <- append by lia. f_equal. lia.
Qed.

Theorem bank_exact i g l : 0 <= g <= 65535 ->
  bank i g l = lane_sum i g l /\ 0 <= bank i g l <= g.
Proof.
  intro G. unfold bank, lane_sum.
  assert (B : forall k, 0 <= k < g -> 0 <= lane i l k <= 1) by (intros; apply bit).
  rewrite (no_wrap (2^16) 0 g _ 1 ltac:(lia) B) by lia.
  pose proof (bounded g _ _ ltac:(lia) B). lia.
Qed.

Lemma same_sum n f g : 0 <= n -> (forall k, f k = g k) -> sum n f = sum n g.
Proof.
  intros N E. pattern n. apply up; [| |exact N]; [reflexivity|].
  intros j H IH. rewrite !snoc, IH, E by lia. reflexivity.
Qed.

Lemma serial_bound i : 0 <= i -> 0 <= sum i hit <= i.
Proof.
  intro I. pose proof (bounded i hit 1 I (fun k _ => bit k)). lia.
Qed.

Theorem merge_exact i g :
  0 <= i -> 0 <= g <= 65535 -> i+8*g < 2^63 ->
  merge i g (sum i hit) = sum (i+8*g) hit.
Proof.
  intros I G B. pose proof (serial_bound _ I). unfold merge.
  rewrite (no_wrap _ _ _ _ g) by (try lia; intros; apply (proj2 (bank_exact _ _ _ G))).
  rewrite (same_sum 8 _ (lane_sum i g)) by (try lia; intro; apply (proj1 (bank_exact _ _ _ G))).
  rewrite transpose by lia. now rewrite (Z.mul_comm g).
Qed.

Theorem tail_exact i n : 0 <= i <= n -> n < 2^63 ->
  tail i n (sum i hit) = sum n hit.
Proof.
  intros I N. unfold tail. pose proof (serial_bound i ltac:(lia)).
  rewrite (no_wrap _ _ _ _ 1) by (try lia; intros; apply bit).
  rewrite <- append by lia. f_equal. lia.
Qed.

Definition groups i n := Z.min ((n-i)/8) 65535.
Theorem window i n : 0 <= i <= n-8 ->
  1 <= groups i n <= 65535 /\ i + 8 * groups i n <= n /\
  forall j l, 0 <= j < groups i n -> 0 <= l < 8 ->
    i <= i+j*8+l < i+j*8+8 /\ i+j*8+8 <= n.
Proof.
  intro I. unfold groups.
  pose proof (Z.mul_div_le (n-i) 8 ltac:(lia)).
  assert (1 <= (n-i)/8) by (apply Z.div_le_lower_bound; lia).
  repeat split; intros; lia.
Qed.

(* Fuel bounds the number of flushes. Each one advances by at least 8. *)
Fixpoint windows (fuel : nat) (i n a : Z) :=
  if i <=? n-8 then
    match fuel with
    | O => -1 (* stuck *)
    | S k => let g := groups i n in windows k (i+8*g) n (merge i g a)
    end
  else tail i n a.

Lemma windows_exact fuel i n :
  0 <= i <= n -> n < 2^63 -> n-i < 8 * (Z.of_nat fuel + 1) ->
  windows fuel i n (sum i hit) = sum n hit.
Proof.
  revert i. induction fuel as [|fuel IH]; intros i I N F.
  all: cbn [windows]; destruct (i <=? n-8) eqn:B;
       [apply Z.leb_le in B|apply tail_exact; assumption].
  - change (n-i < 8) in F. lia.
  - destruct (window i n ltac:(lia)) as (G & L & _).
    rewrite merge_exact by lia. rewrite Nat2Z.inj_succ in F. apply IH; lia.
Qed.

Definition byte_counts n :=
  if n <? 4096 then tail 0 n 0 else windows (Z.to_nat (n/8)) 0 n 0.

Theorem byte_counts_exact n : 0 <= n < 2^63 ->
  byte_counts n = sum n hit /\ 0 <= byte_counts n <= n.
Proof.
  intro N. assert (E : byte_counts n = sum n hit).
  { unfold byte_counts. destruct (n <? 4096).
    - exact (tail_exact 0 n ltac:(lia) ltac:(lia)).
    - change (windows (Z.to_nat (n/8)) 0 n (sum 0 hit) = sum n hit).
      apply windows_exact; try lia.
      rewrite Z2Nat.id by (apply Z.div_pos; lia).
      pose proof (Z.div_mod n 8 ltac:(lia)).
      pose proof (Z.mod_pos_bound n 8 ltac:(lia)). lia. }
  rewrite E. split; [reflexivity|apply serial_bound; lia].
Qed.
Corollary serial_equivalent n : 0 <= n < 2^63 -> byte_counts n = tail 0 n 0.
Proof.
  intro N. rewrite (proj1 (byte_counts_exact _ N)).
  symmetry. exact (tail_exact 0 n ltac:(lia) ltac:(lia)).
Qed.
End Bin.
