(* Ending a reference is a real leaf revocation. The table may still
   contain its old projection, but no later lookup can authorize it. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans ListLayout ListGrowth ListReceiver ListIssue.
Import ListNotations.
Open Scope nat_scope.

Definition end_ref b h :=
  if self_id b =? list_id h then
    option_map (fun C => ReceiverState (self_id b) C (projection_at b))
      (revoke (self_book b) (ref_tag h))
  else None.

Definition stale b h :=
  self_id b = list_id h /\ expired (self_book b) (ref_tag h).

Lemma stale_denied b h :
  stale b h -> resolve b h = None /\ end_ref b h = None.
Proof.
  intros [_ [_ E]]. unfold resolve, end_ref, effective, revoke. rewrite E.
  destruct (self_id b =? list_id h), (ref_tag h =? 0); split; reflexivity.
Qed.

Theorem end_live {A} (l : vector A) b h m q :
  receiver_ok l b -> resolve b h = Some (m,q) -> exists c, end_ref b h = Some c.
Proof.
  intros V H. apply (resolve_spec _ _ _ _ _ V) in H as (I & N & x & X & E & _).
  unfold end_ref, revoke. rewrite I, Nat.eqb_refl, (child_idle _ _ _ V N).
  rewrite <- E, (get_exact _ _ _ _ (receiver_sound _ _ V) X), E,
    (proj2 (Nat.eqb_neq _ _) N). eexists. reflexivity.
Qed.

Theorem end_sound {A} (l : vector A) b h c :
  receiver_ok l b -> end_ref b h = Some c ->
  receiver_ok l c /\ stale c h /\
  (forall r, r <> h -> resolve c r = resolve b r).
Proof.
  intros V. unfold end_ref. destruct (self_id b =? list_id h) eqn:I; [|discriminate].
  apply Nat.eqb_eq in I. destruct (revoke _ _) as [C|] eqn:D; [|discriminate].
  intro E. injection E as <-. pose proof (receiver_sound _ _ V) as S.
  pose proof (revoked_expires _ _ _ _ _ S D) as Old.
  pose proof (revoke_sound _ _ _ _ _ S D) as Sound.
  destruct (revoke_inv _ _ _ D) as [_ [_ ->]].
  set (c := ReceiverState (self_id b) (remove_loan (self_book b) (ref_tag h)) (projection_at b)).
  assert (T : receiver_ok l c).
  { constructor; [exact Sound|]. intros x X N. apply remains in X.
    exact (projection_bound _ _ V _ (proj1 X) N). }
  split; [exact T|]. split; [exact (conj I Old)|].
  intros r R. assert (Equiv : forall m q, resolve c r = Some (m,q) <-> resolve b r = Some (m,q)).
  { intros m q. rewrite (resolve_spec _ _ _ _ _ T), (resolve_spec _ _ _ _ _ V).
    unfold c. cbn [self_id self_book projection_at]. split.
    - intros (K & N & x & X & Rest). apply remains in X. split; [exact K|].
      split; [exact N|]. exists x. tauto.
    - intros (K & N & x & X & J & Rest). split; [exact K|]. split; [exact N|].
      exists x. rewrite remains. split; [|auto]. split; [exact X|].
      intros Eq. destruct h,r. cbn in *. congruence. }
  change (resolve c r = resolve b r).
  destruct (resolve c r) as [[m q]|], (resolve b r) as [[n p]|]; try reflexivity.
  - exact (eq_sym (proj1 (Equiv m q) eq_refl)).
  - specialize (Equiv m q). intuition discriminate.
  - specialize (Equiv n p). intuition discriminate.
Qed.

Definition ref_eq (x y : list_ref) : {x = y} + {x <> y}.
Proof. decide equality; apply Nat.eq_dec. Defined.

Theorem last_end_restores {A} (l : vector A) b h c :
  receiver_ok l b -> end_ref b h = Some c ->
  (idle_receiver c = true <-> forall r, r <> h -> resolve b r = None).
Proof.
  intros V E. destruct (end_sound _ _ _ _ V E) as [T [Old Frame]].
  rewrite (idle_iff _ _ T). split.
  - intros H r N. now rewrite <- (Frame r N).
  - intros H r. destruct (ref_eq r h) as [->|N].
    + exact (proj1 (stale_denied _ _ Old)).
    + rewrite Frame by assumption. auto.
Qed.

Inductive table_step : receiver_state -> receiver_state -> Prop :=
| table_unchanged b : table_step b b
| table_open b c m q : issue_ref b m q = Some c -> table_step b c
| table_close b c h : end_ref b h = Some c -> table_step b c.

Lemma expiry_step b c h : table_step b c -> stale b h -> stale c h.
Proof.
  intros Step [I Old]. destruct Step as [b|b c m q E|b c r E].
  - exact (conj I Old).
  - unfold issue_ref in E. destruct (delegate _ _ _) eqn:D; [|discriminate].
    injection E as <-. split; [exact I|exact (delegate_keeps_expired _ _ _ _ _ Old D)].
  - unfold end_ref in E. destruct (_ =? _); [|discriminate].
    destruct (revoke _ _) eqn:D; [|discriminate].
    injection E as <-. split; [exact I|exact (revoke_keeps_expired _ _ _ _ Old D)].
Qed.
