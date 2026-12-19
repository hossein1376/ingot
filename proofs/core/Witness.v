(* Constructive witnesses. The representation predicate is inhabited for
   every list fitting at a legal address, with arbitrary surrounding bytes. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt Elision Bytes Storage Slices.
Import ListNotations.
Open Scope Z_scope.

Definition only (u : principal) (g : grant) : principal -> option grant :=
  fun v => if Nat.eq_dec v u then Some g else None.
Definition block_at a pre xs post u :=
  let p := a + Z.of_nat (length pre) in
  Block a (pre ++ image xs ++ post)
    (only u (Grant p (p + 8 * lengthZ xs) Shared)).
Definition first_view a (pre : list cell) xs :=
  Slice (Ptr (Some 0%nat) (a + Z.of_nat (length pre))) (lengthZ xs).

Lemma block_end a pre xs post u :
  finish (block_at a pre xs post u) =
  a + Z.of_nat (length pre) + 8 * lengthZ xs + Z.of_nat (length post).
Proof.
  unfold finish, block_at, lengthZ. cbn [start storage].
  rewrite !length_app, image_size. lia.
Qed.

Lemma block_at_valid a pre xs post u :
  0 < a -> finish (block_at a pre xs post u) <= limit ->
  valid_block (block_at a pre xs post u).
Proof.
  intros Ha Hend. split; [exact Ha | ]. split; [exact Hend | ]. split.
  - intros v w g k Hvw Hg Hk. unfold block_at, only in Hg, Hk.
    cbn [rights] in Hg, Hk.
    destruct (Nat.eq_dec v u), (Nat.eq_dec w u); congruence.
  - intros v g Hv. rewrite block_end. cbn [block_at rights only] in Hv.
    unfold only in Hv. destruct (Nat.eq_dec v u); [|discriminate].
    assert (g = Grant (a + Z.of_nat (length pre))
                      (a + Z.of_nat (length pre) + 8 * lengthZ xs) Shared)
      by congruence.
    subst g. cbn [block_at start lo hi]. unfold lengthZ. lia.
Qed.

Theorem make_view a pre xs post u :
  0 < a ->
  a + Z.of_nat (length pre) < limit ->
  (a + Z.of_nat (length pre)) mod 8 = 0 ->
  a + Z.of_nat (length pre) + 8 * lengthZ xs + Z.of_nat (length post) <= limit ->
  lengthZ xs <= 2^62 -> Forall i64 xs ->
  represents (allocate empty (block_at a pre xs post u)) u (first_view a pre xs) xs.
Proof.
  intros Ha Hptr Halign Hend Hlen Hv. constructor.
  - apply allocate_wf; [apply empty_wf | ]. split.
    + apply block_at_valid; [assumption | ]. now rewrite block_end.
    + intros. discriminate.
  - reflexivity.
  - exact Hlen.
  - exact Hv.
  - cbn [first_view address data]. lia.
  - exact Halign.
  - right. exists (block_at a pre xs post u), pre, post,
      (Grant (a + Z.of_nat (length pre))
             (a + Z.of_nat (length pre) + 8 * lengthZ xs) Shared).
    split; [reflexivity | ]. split; [reflexivity | ]. split; [reflexivity | ].
    split.
    + cbn [block_at rights]. unfold only. destruct (Nat.eq_dec u u); congruence.
    + cbn [lo hi first_view data address count]. lia.
Qed.

(* A simpler corollary using a whole block at address 8. *)
Corollary representable xs u :
  Forall i64 xs -> lengthZ xs <= 2^62 -> 8 + 8 * lengthZ xs <= limit ->
  exists h s, represents h u s xs.
Proof.
  intros Hwords Hlen Hfit.
  exists (allocate empty (block_at 8 [] xs [] u)), (first_view 8 [] xs).
  apply make_view; try assumption.
  - lia.
  - change (8 < 2^64). lia.
  - reflexivity.
  - change (8 + 0 + 8 * lengthZ xs + 0 <= limit). lia.
Qed.

(* The representation hides physical placement, prefix, suffix and
   unrelated allocations. These cannot affect the read_at result. *)
Theorem representation_independent h u s h' u' s' xs i mode mode' :
  represents h u s xs -> represents h' u' s' xs ->
  mem_run mode h u s i read_at = mem_run mode' h' u' s' i read_at.
Proof.
  intros A B. rewrite (read_at_refines mode h u s xs i A).
  symmetry. now apply read_at_refines.
Qed.
