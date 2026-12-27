(* Bulk writes refine an incremental byte stream. A list at a block
   boundary denotes the word decoded from those bytes in that order. *)
From Stdlib Require Import List Arith Lia.
Import ListNotations.

Section Stream.
Context {byte digest : Type}.
Variable fnv : digest -> byte -> digest.
Variable block finish_tail : digest -> list byte -> digest.
Variable length_byte : nat -> nat -> byte.

(* Public = used -1. Early k has k+1 bytes left of the FNV prefix.
   Words pending = used 32 + length pending, with the low bytes filled. *)
Inductive phase := Public | Early (k : nat) | Words (pending : list byte).
Definition state := (digest * phase)%type.
Definition prefix n := match n with 0 => Words [] | S k => Early k end.
Definition for_map (basis : digest) : state := (basis,prefix 32).
Definition valid (s : state) :=
  match snd s with Public => True | Early k => k < 32 | Words t => length t < 8 end.

Definition step (s : state) b : state :=
  let h := fst s in
  match snd s with
  | Public => (fnv h b, Public)
  | Early k => (fnv h b, prefix k)
  | Words t => if length t =? 7 then (block h (t ++ [b]), Words [])
               else (h, Words (t ++ [b]))
  end.
Definition finish (s : state) :=
  match snd s with Words t => finish_tail (fst s) t | _ => fst s end.

Lemma step_valid s b : valid s -> valid (step s b).
Proof.
  destruct s as [h [|[|k]|t]];
    cbn [valid step prefix fst snd length]; try tauto; try lia.
  destruct (length t =? 7) eqn:E; cbn [valid fst snd length]; [lia|].
  apply Nat.eqb_neq in E. rewrite length_app. cbn. lia.
Qed.

(* Each complete load gives two consecutive 8-byte words. Any residual
   0..15 bytes go through the scalar step, including a possible block. *)
Fixpoint pairs (h : digest) (xs : list byte) : state :=
  match xs with
  | a0::a1::a2::a3::a4::a5::a6::a7::b0::b1::b2::b3::b4::b5::b6::b7::rest =>
      let first := block h [a0;a1;a2;a3;a4;a5;a6;a7] in
      pairs (block first [b0;b1;b2;b3;b4;b5;b6;b7]) rest
  | _ => fold_left step xs (h,Words [])
  end.

Lemma pairs_exact h xs : pairs h xs = fold_left step xs (h,Words []).
Proof.
  revert h xs. fix IH 2. intros h xs.
  do 16 (destruct xs as [|? xs]; [reflexivity|]).
  (* Both words reduce to the same block calls, with the tail empty. *)
  apply (IH _ xs).
Qed.

(* Finish the prefix or a previously pending word before vector loads. *)
Fixpoint align (s : state) (xs : list byte) : state :=
  match xs with
  | [] => s
  | b::rest => match snd s with
               | Words [] => pairs (fst s) xs
               | _ => align (step s b) rest
               end
  end.

Lemma align_exact s xs : align s xs = fold_left step xs s.
Proof.
  revert s. induction xs as [|b xs IH]; [reflexivity|].
  intros [h [|k|[|a t]]]; try apply IH. apply pairs_exact.
Qed.

Definition size_bytes (xs : list byte) := map (length_byte (length xs)) (seq 0 8).
Definition frame xs := size_bytes xs ++ xs.

(* xs contains the low bytes of a raw word, least significant first.
   Only public mode or a word fitting entirely in the prefix uses fnv_word. *)
Definition write_word (s : state) xs :=
  match snd s with
  | Public => (fold_left fnv xs (fst s),Public)
  | Early k => if length xs <=? S k
               then (fold_left fnv xs (fst s), prefix (S k - length xs))
               else fold_left step xs s
  | Words [] => if length xs =? 8 then (block (fst s) xs,Words []) else fold_left step xs s
  | Words (_::_) => fold_left step xs s
  end.

Definition slow s xs := align (write_word s (size_bytes xs)) xs.
Definition fast h xs := fold_left fnv xs (fold_left fnv (size_bytes xs) h).
Definition write (s : state) xs :=
  match snd s with
  | Public => (fast (fst s) xs,Public)
  | Early k => if length xs + 8 <=? S k
               then (fast (fst s) xs, prefix (S k - (length xs + 8)))
               else slow s xs
  | Words _ => slow s xs
  end.

Lemma short h n xs :
  length xs <= n ->
  fold_left step xs (h,prefix n) = (fold_left fnv xs h,prefix (n - length xs)).
Proof.
  revert h n. induction xs as [|b xs IH]; intros h n B.
  - now rewrite Nat.sub_0_r.
  - destruct n; [cbn in B; lia|]. apply IH. cbn in B. lia.
Qed.

Lemma public_bytes h xs :
  fold_left step xs (h,Public) = (fold_left fnv xs h,Public).
Proof. revert h. induction xs; [reflexivity|]. intro h. apply IHxs. Qed.

Theorem write_word_exact s xs : write_word s xs = fold_left step xs s.
Proof.
  destruct s as [h [|k|[|b t]]]; cbn [write_word fst snd]; [| | |reflexivity].
  - symmetry. apply public_bytes.
  - destruct (length xs <=? S k) eqn:B; [|reflexivity].
    symmetry. apply (short h (S k)). now apply Nat.leb_le.
  - destruct (length xs =? 8) eqn:E; [|reflexivity].
    do 8 (destruct xs as [|? xs]; [discriminate|]).
    destruct xs; [reflexivity|discriminate].
Qed.

Theorem write_exact s xs : write s xs = fold_left step (frame xs) s.
Proof.
  assert (Long : slow s xs = fold_left step (frame xs) s).
  { unfold slow, frame. now rewrite align_exact, write_word_exact, fold_left_app. }
  assert (Fast : forall h, fast h xs = fold_left fnv (frame xs) h).
  { intro h. unfold fast, frame. now rewrite fold_left_app. }
  destruct s as [h [|k|t]]; cbn [write fst snd]; [| |exact Long].
  - rewrite Fast. symmetry. apply public_bytes.
  - destruct (length xs + 8 <=? S k) eqn:B; [|exact Long].
    apply Nat.leb_le in B.
    assert (L : length (frame xs) = length xs + 8).
    { unfold frame, size_bytes. rewrite length_app, length_map, length_seq. lia. }
    rewrite Fast, <- L. symmetry. apply (short h (S k)). lia.
Qed.

(* The length belongs to the entire slice, even with a split payload. *)
Corollary split_write s xs ys :
  write s (xs ++ ys) =
    fold_left step ys (fold_left step xs (fold_left step (size_bytes (xs ++ ys)) s)).
Proof. rewrite write_exact. unfold frame. now rewrite !fold_left_app. Qed.

(* Raw scalar and word writes carry no framing. Every slice write,
   including an empty one, contributes its own eight-byte length. *)
Inductive feed := Raw (bs : list byte) | Slice (bs : list byte).
Definition encode f := match f with Raw bs => bs | Slice bs => frame bs end.
Definition emit s f := match f with Raw bs => write_word s bs | Slice bs => write s bs end.
Definition stream fs := flat_map encode fs.

Theorem feeds_exact s fs :
  fold_left emit fs s = fold_left step (stream fs) s /\
  (valid s -> valid (fold_left emit fs s)).
Proof.
  assert (E : fold_left emit fs s = fold_left step (stream fs) s).
  { revert s. induction fs as [|f fs IH]; [reflexivity|].
    intro s. unfold stream. cbn [flat_map fold_left]. rewrite fold_left_app, IH.
    destruct f; cbn [emit encode]; [now rewrite write_word_exact|now rewrite write_exact]. }
  rewrite E. clear E. split; [reflexivity|]. generalize (stream fs). intro xs.
  revert s. induction xs as [|b xs IH]; [tauto|]. intros s H. apply IH, step_valid, H.
Qed.

Corollary public_fnv h fs :
  fold_left emit fs (h,Public) = (fold_left fnv (stream fs) h,Public).
Proof. now rewrite (proj1 (feeds_exact _ _)), public_bytes. Qed.

Corollary map_valid basis fs : valid (fold_left emit fs (for_map basis)).
Proof. apply (proj2 (feeds_exact _ _)). unfold for_map. cbn. lia. Qed.

Corollary equal_feeds s left right :
  stream left = stream right ->
  finish (fold_left emit left s) = finish (fold_left emit right s).
Proof.
  intro E. now rewrite (proj1 (feeds_exact s left)), (proj1 (feeds_exact s right)), E.
Qed.
End Stream.
