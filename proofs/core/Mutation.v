(* Refinement of a byte block by an allocation with a live loan tree. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt Bytes Storage Loans.
Import ListNotations.
Open Scope Z_scope.

Record allocation := Alloc {
  base : Z;
  cells : list cell;
  ledger : book
}.
Definition expose c := Block (base c) (cells c) (effective (ledger c)).
Definition top c := finish (expose c).
Definition valid_alloc c :=
  0 < base c /\ top c <= limit /\ sound_book (base c) (top c) (ledger c).
Definition same_extent c d := base c = base d /\ top c = top d.

Lemma expose_valid c : valid_alloc c -> valid_block (expose c).
Proof.
  intros [P [F H]]. split; [exact P|]. split; [exact F|]. split.
  - exact (effective_coherent _ _ _ _ _ H).
  - intros u g E. apply (effective_spec _ _ _ _ _ H) in E.
    destruct E as (x & X & _ & <- & _).
    pose proof (contained _ _ _ H x X) as R.
    change (base c <= lo (region x) /\ lo (region x) <= hi (region x) /\
            hi (region x) <= top c). lia.
Qed.

Definition rebook c B := Alloc (base c) (cells c) B.
Definition position c a := Z.to_nat (a - base c).
Definition overwrite (bs : list cell) n v :=
  firstn n bs ++ encode64 v ++ skipn (n + 8) bs.
Definition write c a v :=
  Alloc (base c) (overwrite (cells c) (position c a) v) (ledger c).
Definition writable c u a v :=
  within64 (expose c) a && permits (expose c) u Exclusive a 8 &&
  (-(2^63) <=? v) && (v <? 2^63).

Lemma write_facts c u a v :
  writable c u a v = true ->
  within64 (expose c) a = true /\ permits (expose c) u Exclusive a 8 = true /\
  i64 v /\ base c <= a /\ a + 8 <= top c /\ a mod 8 = 0.
Proof.
  unfold writable, i64. rewrite !andb_true_iff, Z.leb_le, Z.ltb_lt.
  intros [[[W G] L] R]. split; [assumption|].
  unfold within64 in W. rewrite !andb_true_iff, !Z.leb_le, Z.eqb_eq in W.
  unfold top. change (base c) with (start (expose c)). tauto.
Qed.

Lemma write_fits c u a v :
  writable c u a v = true -> (position c a + 8 <= length (cells c))%nat.
Proof.
  intro W. destruct (write_facts _ _ _ _ W) as (_ & _ & _ & L & R & _).
  unfold position. change (a + 8 <= base c + Z.of_nat (length (cells c))) in R. lia.
Qed.
Lemma overwrite_length bs n v :
  (n + 8 <= length bs)%nat -> length (overwrite bs n v) = length bs.
Proof.
  intro H. unfold overwrite. rewrite !length_app, length_firstn, length_skipn.
  assert (length (encode64 v) = 8%nat) by reflexivity. lia.
Qed.

Theorem write_extent c u a v :
  writable c u a v = true -> same_extent c (write c a v).
Proof.
  intro W. split; [reflexivity|].
  unfold top, finish. cbn [expose write start storage base cells].
  now rewrite (overwrite_length _ _ v (write_fits _ _ _ _ W)).
Qed.
Theorem write_valid c u a v :
  valid_alloc c -> writable c u a v = true -> valid_alloc (write c a v).
Proof.
  intros [P [F H]] W. destruct (write_extent _ _ _ _ W) as [A T].
  unfold valid_alloc. rewrite <- A, <- T. auto.
Qed.

Lemma write_readable b u a :
  permits b u Exclusive a 8 = true -> permits b u Shared a 8 = true.
Proof.
  unfold permits. destruct (rights b u) as [[l h m]|]; [destruct m|];
    cbn [access]; rewrite ?andb_false_r; intuition congruence.
Qed.

Lemma overwrite_reads bs n v :
  (n + 8 <= length bs)%nat -> i64 v ->
  decode64 (skipn n (overwrite bs n v)) = Some v.
Proof.
  intros F V. unfold overwrite. rewrite skipn_app.
  rewrite skipn_all2 by (rewrite length_firstn; lia).
  rewrite length_firstn. replace (n - Nat.min n (length bs))%nat with 0%nat by lia.
  exact (signed_roundtrip v _ V).
Qed.

(* An untouched interval keeps its bytes and its starting offset. *)
Lemma overwrite_frame pre xs post n v :
  (n + 8 <= length pre \/ length pre + length xs <= n)%nat ->
  exists pre' post', length pre' = length pre /\
    overwrite (pre ++ xs ++ post) n v = pre' ++ xs ++ post'.
Proof.
  intros [L|R].
  - exists (overwrite pre n v), post. split; [now apply overwrite_length|].
    unfold overwrite. rewrite firstn_app, skipn_app.
    replace (n - length pre)%nat with 0%nat by lia.
    replace (n + 8 - length pre)%nat with 0%nat by lia.
    cbn [firstn skipn]. rewrite app_nil_r, !app_assoc. reflexivity.
  - exists pre, (overwrite post (n - (length pre + length xs)) v).
    split; [reflexivity|]. rewrite !app_assoc. unfold overwrite.
    rewrite firstn_app, skipn_app, firstn_all2, skipn_all2, !length_app
      by (rewrite length_app; lia).
    replace (n + 8 - (length pre + length xs))%nat
      with (n - (length pre + length xs) + 8)%nat by lia.
    cbn [app]. now rewrite !app_assoc.
Qed.
