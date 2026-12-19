(* Permission gate for operations taking &mut self or consuming self.
   Thunk the operation so that refusal precedes even an allocator call,
   a bounds trap or the first destructor callback. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListLoans ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListTakeSlots ListRemoval ListDrain ListDeinit.
Import ListNotations.
Open Scope nat_scope.

Definition with_owner {X : Type} b (run : unit -> option X) :=
  if idle_receiver b then run tt else None.

Theorem owner_call_iff {A X} (l : vector A) b (run : unit -> option X) y :
  receiver_ok l b ->
  (with_owner b run = Some y <-> (forall r, resolve b r = None) /\ run tt = Some y).
Proof.
  intro V. rewrite <- (idle_iff _ _ V). unfold with_owner.
  destruct (idle_receiver b); intuition discriminate.
Qed.

Theorem receiver_after_owner {A} (l y : vector A) b :
  receiver_ok l b -> idle_receiver b = true -> receiver_ok y b.
Proof.
  intros V I. unfold idle_receiver in I. rewrite unborrowed_spec in I.
  constructor; [exact (receiver_sound _ _ V)|].
  intros x X N. contradiction (N (I x X)).
Qed.

Section Operations.
Context {A : Type}.
Implicit Types (l : vector A).

Definition owner_write {describe : A -> aggregate bundle} b l i (edit : payload_update describe) :=
  with_owner b (fun _ =>
    if index_inside i (used l) then Some (update_slot l (Z.to_nat i) edit) else None).
Definition owner_grow b offer w f l := with_owner b (fun _ => make_room offer w f l).
Definition owner_push b offer w f l x := with_owner b (fun _ => push_or_return offer w f l x).
Definition owner_pop b l := with_owner b (fun _ => pop l).
Definition owner_take b how l i := with_owner b (fun _ => checked_take how l i).
Definition owner_deinit {State} b (cb : callback A State) w s l :=
  with_owner b (fun _ => deinit_with cb w s l).

Theorem structural_conflicts {describe : A -> aggregate bundle} {State}
    b h l m q i (edit : payload_update describe) offer w f x (cb : callback A State) s :
  receiver_ok l b -> resolve b h = Some (m,q) ->
  owner_write b l i edit = None /\
  owner_grow b offer w f l = None /\ owner_push b offer w f l x = None /\
  owner_pop b l = None /\ owner_take b ShiftDown l i = None /\
  owner_take b SwapLast l i = None /\ owner_deinit b cb w s l = None.
Proof.
  intros V R. unfold owner_write, owner_grow, owner_push, owner_pop, owner_take,
    owner_deinit, with_owner. rewrite (proj1 (live_blocks_owner _ _ _ _ _ V R)).
  repeat split.
Qed.

Theorem guarded_push (describe : A -> aggregate bundle) b offer w f l xs x :
  receiver_ok l b -> (forall r, resolve b r = None) -> push_input describe w f l xs x ->
  exists result, owner_push b offer w f l x = Some result /\
    receiver_ok (push_list result) b /\ push_post describe offer w f l xs x result.
Proof.
  intros V Free Input. destruct (push_or_return_sound _ offer _ _ _ _ _ Input) as (r & E & P).
  exists r. split.
  - apply (owner_call_iff l _ _ _ V). auto.
  - split; [apply (receiver_after_owner l); [exact V|now apply (idle_iff _ _ V)]|exact P].
Qed.

Theorem guarded_deinit {State} (describe : A -> aggregate bundle)
    b (cb : callback A State) w s f l xs :
  receiver_ok l b -> (forall r, resolve b r = None) ->
  handles_item describe cb -> list_rep describe w f l xs ->
  exists t final log, owner_deinit b cb w s l = Some (t,final,log) /\
    deinit_post describe cb w s f l xs t final log.
Proof.
  intros V Free C R. destruct (deinit_with_sound _ _ _ s _ _ _ C R) as (t & z & log & E & P).
  exists t,z,log. split; [apply (owner_call_iff l _ _ _ V); auto|exact P].
Qed.
End Operations.
