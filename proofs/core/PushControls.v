From Stdlib Require Import List ZArith Lia.
Require Import ReadAt Storage Machine ListLayout ListBuffer ListGrowth ListPush ListReceiver
  ListBorrow PhaseSyntax PhaseFlow PhaseData PhaseCheck PhaseExec PhaseContracts PhaseControls
  PushTypes PushExec PushRuns PushResults.
Import ListNotations.
Open Scope nat_scope.

Definition full : words := Vector (Some (Backing 0 64)) 1 1 [Some 24%Z].
Definition heap := reserve Machine.vacant 64 8.
Definition refuse := Offer false None.
Definition resize := Offer true None.
Definition relocate_offer := Offer false (Some 128%Z).

Lemma full_rep : represented heap full [24%Z].
Proof.
  assert (Fits : fits_buffer Machine.vacant word_layout 64 1 = true) by reflexivity.
  apply (fits_buffer_spec _ _ _ _ vacant_safe) in Fits as [Room Align].
  split; [constructor|constructor; [unfold i64; lia|constructor]].
  - unfold good_layout,max_bytes. cbn. repeat split; try lia. exists 3. reflexivity.
  - constructor; try reflexivity.
    + vm_compute. discriminate.
    + split; [now vm_compute|]. split; [exact Align|apply reserved_slot].
  - constructor.
    + repeat constructor.
    + split; [exact (reserve_safe _ _ _ vacant_safe Room)|]. split; constructor.
    + intros k [].
Qed.

Definition attempt offer :=
  settlement (replay ActivationOnly push_between offer heap full).
Example in_place_success :
  match attempt resize with
  | (Some r,Done z y) => z = 1%Z /\ alloc_fail r = None /\
      storage_ref y = storage_ref full /\ retired_buffers r = [] /\
      Machine.slots (push_world r) 0 = Some (blank 64 32) /\
      entries y = [Some 24%Z;Some 24%Z;None;None]
  | _ => False end.
Proof. vm_compute. repeat split. Qed.

Example relocated_reader :
  match attempt relocate_offer with
  | (Some r,Done z y) =>
      let q := method_window full Items in
      z = 1%Z /\ alloc_fail r = None /\ storage_ref y = Some (Backing 1 128) /\
      entries y = [Some 24%Z;Some 24%Z;None;None] /\
      retired_buffers r = [0] /\ Machine.slots (push_world r) 0 = None /\
      Machine.slots (push_world r) 1 = Some (blank 128 32) /\
      resolve (siblings full) initial_view = Some (Shared,q) /\
      index_inside 0 (slot_count q) = true /\ ~ in_list y q
  | _ => False end.
Proof. vm_compute. repeat split. intros [H _]. discriminate. Qed.

Example refused_scalar :
  match attempt refuse with
  | (Some r,Done z y) => z = (-1)%Z /\ alloc_fail r = Some (OutOfMemory,24%Z) /\
      y = full /\ push_world r = heap /\ retired_buffers r = []
  | _ => False end.
Proof. vm_compute. repeat split. Qed.

(* Insert a copy before reservation. Only the copy is used on success.
   Both continuations end its storage. *)
Definition retained :=
  let g := Graph (name push_between) (methods push_between) (entry push_between)
    (locals push_between ++ [(User,SliceTy)]) (blocks push_between) in
  let h := splice g 4 4 0 [Start 14;Assign 14 (Use (Copy 3))] in
  splice (splice h 7 2 0 [Stop 14]) 8 0 0 [CheckAt 14 (Num 0);Stop 14].
Definition only_check := replace push_through 8 7 (Assign 14 (Use (Num 7))).
Definition neither := splice only_check 8 5 1 [].
Definition try_call g := observe (replay ActivationOnly g resize heap full).

Example retained_alias :
  push_supported retained = true /\ held_at retained 4 12 0 = Some [14] /\
  conflicts_of (delayed retained) = [((4,12),Some 1,(0,E1102))] /\
  try_call retained = Denied (4,12).
Proof. vm_compute. repeat split. Qed.

Example later_check_counts :
  push_supported only_check = true /\ held_at only_check 4 10 0 = Some [3] /\
  accepted (delayed only_check) = false /\ try_call only_check = Denied (4,10) /\
  push_supported neither = true /\ held_at neither 4 10 0 = Some [] /\
  accepted (delayed neither) = true /\
  try_call neither = Done 7 (Vector (storage_ref full) 2 4 [Some 24%Z;Some 24%Z;None;None]).
Proof. vm_compute. repeat split. Qed.

(* Probe the outer pending handle while the nested len receiver is
   still in demand. The actual nested call never activates it. *)
Example early_activation :
  submit (0,6) [(1,Pending initial_view);(2,Reader pending)] (siblings full)
     full resize heap (Move 1) (Num 0) 5 (fun _ _ _ _ => Stuck) =
     Trace (Activate (0,6) initial_view) (Denied (0,6)) /\
  push_supported (replace push_len 0 6 (Call LenCall (Move 1) 3 1)) = false.
Proof. vm_compute. repeat split. Qed.

Example invalid_calls :
  push_supported (replace push_between 4 10 (Push (Copy 8) (Copy 9) 10 5)) = false /\
  push_supported (replace push_between 4 10 (Push (Move 8) (Copy 3) 10 5)) = false /\
  push_supported (replace push_between 5 3 (Switch (Copy 12) [(0,7);(1,6)] 7)) = false /\
  push_supported (replace push_between 6 2 (Assign 13 (Use (Payload 10 1)))) = false /\
  push_supported (replace push_between 7 1 (Discard (Payload 10 0))) = false /\
  push_supported (splice push_between 7 2 0 [Discard (Payload 10 1)]) = false /\
  push_supported (replace push_between 6 3 (Assign 11 (Use (Payload 10 0)))) = false /\
  push_supported (splice push_between 7 1 1 []) = false /\
  push_supported (splice push_between 8 2 1 []) = false.
Proof. vm_compute. repeat split. Qed.

(* Change just the activation point. The diagnostic and verdict are
   identical because the first occurrence wins. *)
Definition edit_second (edit : point -> point) :=
  let e := push_through_claims in
  let ps := points e in
  let rs := nth 4 ps [] in
  let changed := firstn 10 rs ++ map edit (skipn 10 rs) in
  Evidence (accepted e) (reports e) (tickets e) (firstn 4 ps ++ [changed] ++ skipn 5 ps).
Definition erase_conflict p :=
  Point (number p) (moves p) (origins p) (demand p) (live p)
    (map (fun a => Access (act a) (base a) (through a) (activation a) [] (location a))
       (accesses p)).
Definition stale_witness p :=
  Point (number p) (moves p) (origins p) (demand p)
    (map (fun '(k,m,s) => (k,m,if Nat.eqb k 0 then (166,173) else s)) (live p))
    (accesses p).
Example hidden_conflict :
  analyze push_through <> edit_second erase_conflict /\
  analyze push_through <> edit_second stale_witness.
Proof.
  split; intro H;
    apply (f_equal (fun e => nth_error (nth 4 (points e) []) 10)) in H;
    vm_compute in H; discriminate.
Qed.
