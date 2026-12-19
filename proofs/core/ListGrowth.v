(* make_room(1) over a typed slot image and a byte reservation.
   A failed preflight has no mutation. None means a stuck machine,
   distinct from the two typed errors. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames ListSlots ListLayout ListBuffer.
Import ListNotations.
Open Scope nat_scope.

Record vector (A : Type) := Vector {
  storage_ref : option backing;
  used : nat;
  room_for : nat;
  entries : list (option A)
}.
Arguments Vector {A}.
Arguments storage_ref {A}.
Arguments used {A}.
Arguments room_for {A}.
Arguments entries {A}.

Inductive alloc_error := BadRequest | OutOfMemory.
Record proposal := Offer { resize_ok : bool; new_address : option Z }.
Inductive room_result (A : Type) :=
| ReadyRoom (t : world) (l : vector A) (spent : list alloc_id)
| NoRoom (e : alloc_error).
Arguments ReadyRoom {A}.
Arguments NoRoom {A}.

Section Growth.
Context {A : Type}.
Implicit Types (l : vector A) (xs : list A).

Record represents w f l xs : Prop := {
  length_exact : used l = length xs;
  length_fits : length xs <= room_for l;
  capacity_valid : within_limit f (room_for l);
  prefix_exact : entries l = slot_image xs (room_for l);
  reservation : buffer_live w f (room_for l) (storage_ref l)
}.

Definition empty_list : vector A := Vector None 0 0 [].

Lemma init_represents w f : represents w f empty_list [].
Proof.
  constructor; try reflexivity.
  - unfold within_limit, max_elems, max_bytes. apply Z.div_pos; lia.
  - change (stride f * 0 = 0)%Z. lia.
Qed.

Definition vacancy (entry : option A) := match entry with None => true | _ => false end.

Definition relocate w f l next a : option (room_result A) :=
  let m := reserve w a (extent f next) in
  match move_slots (used l) (entries l) (repeat None next) with
  | Some (old,dst) =>
      if forallb vacancy old then
        match retire_buffer m (storage_ref l) with
        | Some t => Some (ReadyRoom t
            (Vector (Some (Backing (fresh w) a)) (used l) next dst)
            (buffer_ids (storage_ref l)))
        | None => None
        end
      else None
  | None => None
  end.

Definition in_place offer w f l next :=
  match storage_ref l with
  | None => false
  | Some b => resize_ok offer && can_resize w f b next
  end.

Definition placement offer w f next :=
  match new_address offer with
  | None => None
  | Some a => if fits_buffer w f a next then Some a else None
  end.

Definition extend_entries l next :=
  Vector (storage_ref l) (used l) next (entries l ++ repeat None (next - room_for l)).

Definition make_room offer w f l : option (room_result A) :=
  match next_capacity f (used l) (room_for l) with
  | None => Some (NoRoom BadRequest)
  | Some next =>
      if room_for l =? next then Some (ReadyRoom w l []) else
      if (stride f =? 0)%Z then Some (ReadyRoom w (extend_entries l next) []) else
      if in_place offer w f l next then
        match storage_ref l with
        | Some b =>
            let t := extend_block w (buffer_id b) (buffer_address b) (extent f next) in
            Some (ReadyRoom t (extend_entries l next) [])
        | None => None
        end
      else
        match placement offer w f next with
        | Some a => relocate w f l next a
        | None => Some (NoRoom OutOfMemory)
        end
  end.

(* A checked allocation refusal is possible only for a full, positive
   stride array with no valid in-place or fresh placement. *)
Definition growth_error offer w f l e :=
  match e with
  | BadRequest => next_capacity f (used l) (room_for l) = None
  | OutOfMemory =>
      exists next, next_capacity f (used l) (room_for l) = Some next /\
        room_for l < next /\ (0 < stride f)%Z /\
        in_place offer w f l next = false /\ placement offer w f next = None
  end.

Definition room_spec offer w f l xs r :=
  match r with
  | NoRoom e => growth_error offer w f l e
  | ReadyRoom t y spent =>
      represents t f y xs /\ length xs < room_for y /\
      next_capacity f (used l) (room_for l) = Some (room_for y) /\
      block_change w (storage_ref l) t (storage_ref y) spent
  end.

Lemma extend_represents w f l xs t next :
  represents w f l xs -> room_for l <= next -> within_limit f next ->
  buffer_live t f next (storage_ref l) ->
  represents t f (extend_entries l next) xs.
Proof.
  intros [L N V E B] C W H. constructor; cbn [extend_entries used room_for entries storage_ref];
    try assumption; try lia. rewrite E. now apply extend_slots.
Qed.

Lemma relocate_exact w f l xs next a :
  safe w -> represents w f l xs -> room_for l < next -> within_limit f next ->
  fits_buffer w f a next = true ->
  exists t dst, relocate w f l next a =
      Some (ReadyRoom t dst (buffer_ids (storage_ref l))) /\
    room_for dst = next /\ represents t f dst xs /\
    block_change w (storage_ref l) t (storage_ref dst) (buffer_ids (storage_ref l)).
Proof.
  intros S [L N V E B] C W H.
  destruct (replace_buffer _ _ _ _ _ _ S B H) as (t & Free & Live & Bill).
  assert (Empty : forallb vacancy (repeat None (room_for l)) = true).
  { generalize (room_for l). intro n. induction n; cbn; auto. }
  unfold relocate. rewrite L, E, (move_all_exact _ _ _ N (Nat.lt_le_incl _ _ C)), Empty, Free.
  eexists. eexists. split; [reflexivity|]. split; [reflexivity|].
  split; [constructor; cbn; auto; lia|exact Bill].
Qed.

Theorem make_room_sound offer w f l xs :
  good_layout f -> safe w -> represents w f l xs ->
  exists r, make_room offer w f l = Some r /\ room_spec offer w f l xs r.
Proof.
  intros [G _] S V. pose proof V as [L N W E B].
  unfold make_room. destruct (next_capacity _ _ _) as [next|] eqn:C.
  2: { eexists. split; [reflexivity|exact C]. }
  destruct (capacity_success f (used l) (room_for l) next ltac:(rewrite L; exact N) W C)
    as (Spare & Cap & Good & _).
  destruct (room_for l =? next) eqn:Same.
  - apply Nat.eqb_eq in Same. subst next. eexists. split; [reflexivity|]. cbn [room_spec].
    split; [exact V|]. split; [lia|]. split; [exact C|apply same_buffer].
  - apply Nat.eqb_neq in Same. assert (Grow : room_for l < next) by lia.
    destruct (stride f =? 0)%Z eqn:Z.
    + apply Z.eqb_eq in Z. eexists. split; [reflexivity|]. cbn [room_spec].
      split.
      * eapply extend_represents; [exact V|exact Cap|exact Good|].
        destruct (storage_ref l) as [b|]; cbn [buffer_live] in B |- *; unfold byte_size in *; lia.
      * cbn [room_for storage_ref extend_entries]. split; [lia|]. split; [exact C|apply same_buffer].
    + apply Z.eqb_neq in Z. destruct (in_place _ _ _ _ _) eqn:R.
      * unfold in_place in R. destruct (storage_ref l) as [b|] eqn:P; [|discriminate].
        apply andb_true_iff in R as [_ Fits].
        destruct (resize_buffer _ _ _ _ _ S B Grow Fits) as [Live Bill].
        eexists. split; [reflexivity|]. cbn [room_spec]. split.
        -- eapply extend_represents; [exact V|exact Cap|exact Good|].
           now rewrite P.
        -- cbn [room_for storage_ref extend_entries]. split; [lia|]. split; [exact C|now rewrite P].
      * destruct (placement _ _ _ _) as [a|] eqn:At.
        -- unfold placement in At. destruct (new_address _) as [b|]; [|discriminate].
           destruct (fits_buffer _ _ _ _) eqn:Fit; [|discriminate]. injection At as ->.
           destruct (relocate_exact _ _ _ _ _ _ S V Grow Good Fit) as (t & dst & Run & D & Y & Bill).
           eexists. split; [exact Run|]. cbn [room_spec]. rewrite D. split; [exact Y|]. split; [lia|auto].
        -- eexists. split; [reflexivity|]. cbn [room_spec growth_error].
           exists next. repeat split; auto; lia.
Qed.
End Growth.
