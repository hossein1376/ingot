(* The list owns a reservation independently of the elements in it.
   A fresh block must fit alongside the old one until all moves finish. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames ListLayout.
Import ListNotations.
Open Scope nat_scope.

Record block_change w p t q spent : Prop := {
  block_bill : funded w t spent (buffer_ids p) (buffer_ids q);
  block_names :
    (p = q /\ spent = [] /\ fresh t = fresh w) \/
    (buffer_ids q = [fresh w] /\ spent = buffer_ids p /\ fresh t = Datatypes.S (fresh w));
  block_outside_list : forall j, j < fresh w -> ~ In j (buffer_ids p) ->
    slots t j = slots w j
}.

Lemma same_buffer w p : block_change w p w p [].
Proof.
  constructor; [apply no_creation; [reflexivity|apply no_release, unchanged]|auto|auto].
Qed.

Definition can_resize w f b cap :=
  fits_buffer (replace_slot w (buffer_id b) None) f (buffer_address b) cap.

Theorem resize_buffer w f b cap next :
  safe w -> buffer_live w f cap (Some b) -> cap < next ->
  can_resize w f b next = true ->
  let t := extend_block w (buffer_id b) (buffer_address b) (extent f next) in
  buffer_live t f next (Some b) /\ block_change w (Some b) t (Some b) [].
Proof.
  intros S [P [A K]] C Test t.
  assert (H : safe (replace_slot w (buffer_id b) None)).
  { eapply replace_safe; [exact S|exact K|intros; discriminate]. }
  apply (fits_buffer_spec _ _ _ _ H) in Test as [Room _].
  assert (G : (0 < byte_size f cap < byte_size f next)%Z).
  { unfold byte_size in *. nia. }
  assert (E : can_extend w (buffer_id b) (buffer_address b) (extent f cap) (extent f next)).
  { split; [exact K|]. split; [unfold extent; lia|exact Room]. }
  split.
  - split; [lia|]. split; [exact A|apply slot_here].
  - constructor.
    + apply no_creation; [reflexivity|]. apply no_release.
      exact (extend_step _ _ _ _ _ _ (unchanged w) E).
    + left. auto.
    + intros j J N. apply slot_elsewhere. intro Eq. apply N. now left.
Qed.

Definition retire_buffer w p :=
  match p with
  | None => Some w
  | Some b => perform w (buffer_id b) 0 (Free (buffer_address b))
  end.

Lemma retire_buffer_sound w f cap p :
  safe w -> buffer_live w f cap p ->
  exists t, retire_buffer w p = Some t /\ steps w t /\ fresh t = fresh w /\
    gone_forever t (buffer_ids p) /\
    forall j, ~ In j (buffer_ids p) -> slots t j = slots w j.
Proof.
  intros S. destruct p as [b|].
  - intros [_ [_ K]].
    assert (E : perform w (buffer_id b) 0 (Free (buffer_address b)) =
                Some (replace_slot w (buffer_id b) None)).
    { unfold perform. rewrite K. cbn [edit blank base]. now rewrite Z.eqb_refl. }
    eexists. split; [exact E|]. split; [exact (observed_op _ _ _ _ _ E)|].
    split; [reflexivity|]. split.
    + intros u U j [<-|[]]. exact (proj2 (free_forever _ _ _ _ _ _ S E U)).
    + intros j N. apply slot_elsewhere. intro Eq. apply N. now left.
  - intro. exists w. split; [reflexivity|]. split; [constructor|]. split; [reflexivity|].
    split; [intros u U j []|auto].
Qed.

Lemma reserved_slot w a n : slots (reserve w a n) (fresh w) = Some (blank a n).
Proof. apply slot_here. Qed.
Lemma reserve_preserves w a n j :
  j < fresh w -> slots (reserve w a n) j = slots w j.
Proof. intros L. apply slot_elsewhere. lia. Qed.

Lemma existing_buffer w f cap p :
  safe w -> buffer_live w f cap p -> forall k, In k (buffer_ids p) -> k < fresh w.
Proof.
  intros [S _]. destruct p as [b|]; [intros [_ [_ E]] k [<-|[]]|intros _ k []].
  exact (proj1 (S _ _ E)).
Qed.

Theorem replace_buffer w f cap p a next :
  safe w -> buffer_live w f cap p -> fits_buffer w f a next = true ->
  let m := reserve w a (extent f next) in
  let q := Some (Backing (fresh w) a) in
  exists t, retire_buffer m p = Some t /\ buffer_live t f next q /\
    block_change w p t q (buffer_ids p).
Proof.
  intros S Live F m q. apply (fits_buffer_spec _ _ _ _ S) in F as [Room Aligned].
  pose proof (existing_buffer _ _ _ _ S Live) as Old.
  assert (V : buffer_live m f cap p).
  { destruct p as [b|]; [|exact Live]. destruct Live as [P [A K]].
    split; [exact P|]. split; [exact A|]. unfold m.
    rewrite reserve_preserves; [exact K|apply Old; now left]. }
  destruct (retire_buffer_sound _ _ _ _ (reserve_safe _ _ _ S Room) V)
    as (t & Free & Path & Counter & Gone & Frame).
  assert (N : ~ In (fresh w) (buffer_ids p)) by (intro I; exact (Nat.lt_irrefl _ (Old _ I))).
  assert (C : fresh t = Datatypes.S (fresh w)) by exact Counter.
  exists t. split; [exact Free|]. split.
  - split.
    + pose proof (proj1 (proj2 Room)) as L. unfold extent in L. lia.
    + split; [exact Aligned|]. unfold q. cbn [buffer_id buffer_address].
      rewrite Frame by exact N. apply reserved_slot.
  - constructor.
    + constructor.
      * exact (steps_compose _ _ _ (new_step _ _ _ _ (unchanged w) Room) Path).
      * exact Gone.
      * unfold created. rewrite C. replace (Datatypes.S (fresh w) - fresh w) with 1 by lia. reflexivity.
    + right. auto.
    + intros j J I. rewrite Frame by exact I. now apply reserve_preserves.
Qed.
