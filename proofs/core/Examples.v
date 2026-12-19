(* Executable regression cases. No native compiler or memory is involved. *)
From Stdlib Require Import ZArith List Lia Bool.
Require Import ReadAt Elision Bytes Storage Slices Witness.
Import ListNotations.
Open Scope Z_scope.

Definition alice : principal := 0%nat.
Definition bob : principal := 1%nat.
Definition base_ptr := Ptr (Some 0%nat) 16.
Definition granted_block bs g := Block 16 bs (only alice g).
Definition full_read := Grant 16 24 Shared.
Definition read_bytes bs := load64 (allocate empty (granted_block bs full_read)) alice base_ptr.

(* Literal bytes check the endianness independently of the encoder. *)
Example little_endian :
  read_bytes (map (@Some Z) [2; 1; 0; 0; 0; 0; 0; 0]) = Some 258.
Proof. reflexivity. Qed.
Example lowest_signed :
  read_bytes (map (@Some Z) [0; 0; 0; 0; 0; 0; 0; 128]) = Some (-(2^63)).
Proof. reflexivity. Qed.
Example highest_signed :
  read_bytes (map (@Some Z) [255;255;255;255;255;255;255;127]) = Some (2^63 - 1).
Proof. reflexivity. Qed.
Example missing_byte :
  read_bytes (repeat (Some 0) 7 ++ [None]) = None.
Proof. reflexivity. Qed.
Example short_block : read_bytes (repeat (Some 0) 7) = None.
Proof. reflexivity. Qed.

Definition old_block := block_at 16 [] [24; 42] [] alice.
Definition old_heap := allocate empty old_block.
Definition second_ptr := offset base_ptr 8.

Example unaligned : load64 old_heap alice (offset base_ptr 1) = None.
Proof. reflexivity. Qed.
Example no_right : load64 old_heap bob base_ptr = None.
Proof. reflexivity. Qed.
Example partial_right :
  load64 (allocate empty (granted_block (encode64 7) (Grant 16 23 Shared)))
         alice base_ptr = None.
Proof. reflexivity. Qed.
Example integer_round_trip :
  load64 old_heap alice (from_integer (address second_ptr)) = None.
Proof. reflexivity. Qed.
Example shared_is_not_write : permits old_block alice Exclusive 16 8 = false.
Proof. reflexivity. Qed.
Example exclusive_allows_read :
  load64 (allocate empty (granted_block (encode64 7) (Grant 16 24 Exclusive)))
         alice base_ptr = Some 7.
Proof. reflexivity. Qed.

Definition adjacent_heap := allocate old_heap (block_at 32 [] [77] [] alice).
Example adjacent_allocation :
  load64 adjacent_heap alice (offset base_ptr 16) = None /\
  load64 adjacent_heap alice (Ptr (Some 1%nat) 32) = Some 77.
Proof. split; reflexivity. Qed.

Lemma old_heap_valid : well_formed old_heap.
Proof.
  apply allocate_wf; [exact empty_wf | ].
  split; [apply block_at_valid; [lia | apply Z.leb_le; reflexivity] | intros; discriminate].
Qed.

(* Reuse address 16 with the same principal and a different identity. *)
Definition new_block := block_at 16 [] [99] [] alice.
Definition later_heap := allocate (retire old_heap 0%nat) new_block.
Example reuse_well_formed : well_formed later_heap.
Proof.
  apply allocate_wf.
  - apply retire_wf. exact old_heap_valid.
  - split.
    + apply block_at_valid; [lia | apply Z.leb_le; reflexivity].
    + intros k c. unfold old_heap. cbn [retire allocate empty live next_id].
      destruct (Nat.eq_dec k 0%nat); discriminate.
Qed.
Example before_reuse : load64 old_heap alice base_ptr = Some 24.
Proof. reflexivity. Qed.
Example stale_after_reuse : load64 later_heap alice base_ptr = None.
Proof. reflexivity. Qed.
Example fresh_after_reuse :
  load64 later_heap alice (Ptr (Some 1%nat) 16) = Some 99.
Proof. reflexivity. Qed.

(* An allocated sub-slice between uninitialized prefix and suffix bytes. *)
Definition prefix : list cell := repeat None 8.
Definition subheap := allocate empty (block_at 8 prefix [24; -37] [None] alice).
Definition subview := first_view 8 prefix [24; -37].
Example subview_valid : represents subheap alice subview [24; -37].
Proof.
  apply make_view.
  - lia.
  - change (16 < 2^64). lia.
  - reflexivity.
  - change (33 <= 2^64). lia.
  - change (2 <= 2^62). lia.
  - repeat constructor; unfold i64; lia.
Qed.
Example subview_read :
  mem_run OmitBounds subheap alice subview 1 read_at = Some (Returned (-37)).
Proof. reflexivity. Qed.

(* A slice bound can be stricter than either the allocation or its grant. *)
Definition short_view := Slice base_ptr 1.
Example short_view_valid : represents old_heap alice short_view [24].
Proof.
  constructor.
  - exact old_heap_valid.
  - reflexivity.
  - apply Z.leb_le. reflexivity.
  - repeat constructor; unfold i64; lia.
  - change (0 < 16 < 2^64). lia.
  - reflexivity.
  - right. exists old_block, ([] : list cell), (image [42]), (Grant 16 32 Shared).
    split; [reflexivity | ]. split; [reflexivity | ]. split; [reflexivity | ].
    split; [reflexivity | ]. split; apply Z.leb_le; reflexivity.
Qed.
Example checked_stops : load_slice KeepBounds old_heap alice short_view 1 = Some (T01 1 1).
Proof. reflexivity. Qed.
Example blind_elision_is_wrong :
  load_slice OmitBounds old_heap alice short_view 1 = Some (Returned 42).
Proof. reflexivity. Qed.
Example guarded_rejection :
  mem_run OmitBounds old_heap alice short_view 1 read_at = Some Outside.
Proof. reflexivity. Qed.
Example bad_access_is_not_a_trap :
  mem_run KeepBounds old_heap bob short_view 0 read_at = None.
Proof. reflexivity. Qed.

Definition sentinel := Slice (from_integer 8) 0.
Example empty_valid : represents empty alice sentinel [].
Proof.
  constructor; [exact empty_wf | reflexivity | change (0 <= 2^62); lia |
                constructor | change (0 < 8 < 2^64); lia | reflexivity | now left].
Qed.
Example empty_reads_nothing :
  mem_run OmitBounds empty alice sentinel 0 read_at = Some Outside.
Proof. reflexivity. Qed.
