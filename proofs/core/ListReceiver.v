(* One logical receiver place per list, including empty lists. The
   ordinary loan book controls self. A separate projection restricts
   access to actual elements. Its bounds and mode come from the book
   and table, never from caller-supplied pointer arithmetic. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans ListLayout ListGrowth.
Import ListNotations.
Open Scope nat_scope.

Record window := Window {
  origin_block : option backing;
  first_slot : nat;
  slot_count : nat
}.
Record list_ref := ListRef { list_id : nat; ref_tag : principal }.
Record receiver_state := ReceiverState {
  self_id : nat;
  self_book : book;
  projection_at : principal -> window
}.

Definition self_grant m := Grant 0 1 m.
Definition new_receiver id :=
  ReceiverState id (initial 0 1) (fun _ => Window None 0 0).
Definition in_list {A} (l : vector A) q :=
  origin_block q = storage_ref l /\ first_slot q + slot_count q <= used l.

(* All loans are direct children. No nested reborrows in this fragment. *)
Record receiver_ok {A} (l : vector A) b : Prop := {
  receiver_sound : sound_book 0 1 (self_book b);
  projection_bound : forall x, In x (loans (self_book b)) -> tag x <> 0 ->
    ancestors x = [0] /\ region x = self_grant (access (region x)) /\
    in_list l (projection_at b (tag x))
}.

Lemma receiver_init {A} (l : vector A) id : receiver_ok l (new_receiver id).
Proof.
  constructor; [apply initial_sound; lia|]. intros x [<-|[]] N. now exfalso.
Qed.

Definition resolve b r :=
  if (self_id b =? list_id r) && negb (ref_tag r =? 0) then
    option_map (fun g => (access g,projection_at b (ref_tag r)))
      (effective (self_book b) (ref_tag r))
  else None.

Lemma child_idle {A} (l : vector A) b k :
  receiver_ok l b -> k <> 0 -> busy (self_book b) k = false.
Proof.
  intros [S P] K. apply idle_spec. intros x I.
  destruct (Nat.eq_dec (tag x) 0) as [E|E].
  - rewrite (unique_tag _ _ _ S x _ I (has_owner _ _ _ S) E). simpl. tauto.
  - rewrite (proj1 (P _ I E)). cbn. intuition congruence.
Qed.

Theorem resolve_spec {A} (l : vector A) b r m q :
  receiver_ok l b ->
  (resolve b r = Some (m,q) <->
   self_id b = list_id r /\ ref_tag r <> 0 /\
   exists x, In x (loans (self_book b)) /\ tag x = ref_tag r /\
             access (region x) = m /\ projection_at b (tag x) = q).
Proof.
  intro V. unfold resolve. destruct (_ && _) eqn:C.
  - rewrite andb_true_iff, Nat.eqb_eq, negb_true_iff, Nat.eqb_neq in C.
    split.
    + destruct (effective _ _) as [g|] eqn:G; [|discriminate].
      apply (effective_spec _ _ _ _ _ (receiver_sound _ _ V)) in G as (x & I & E & <- & _).
      intro H. injection H as <- <-. split; [tauto|]. split; [tauto|].
      exists x. now rewrite E.
    + intros [_ [N (x & I & E & M & Q)]].
      assert (G : effective (self_book b) (ref_tag r) = Some (region x)).
      { apply (effective_spec _ _ _ _ _ (receiver_sound _ _ V)).
        exists x. repeat split; auto. intro. exact (child_idle _ _ _ V N). }
      rewrite G, <- E. cbn. now rewrite M, Q.
  - rewrite andb_false_iff, Nat.eqb_neq, negb_false_iff, Nat.eqb_eq in C.
    split; [discriminate|tauto].
Qed.

Lemma resolved_window {A} (l : vector A) b r m q :
  receiver_ok l b -> resolve b r = Some (m,q) ->
  in_list l q /\ effective (self_book b) (ref_tag r) = Some (self_grant m).
Proof.
  intros V H. pose proof H as G. apply (resolve_spec _ _ _ _ _ V) in H
    as (_ & N & x & I & E & <- & <-).
  destruct (projection_bound _ _ V _ I ltac:(congruence)) as [_ [R B]].
  split; [exact B|]. apply (effective_spec _ _ _ _ _ (receiver_sound _ _ V)).
  exists x. repeat split; auto. intro. exact (child_idle _ _ _ V N).
Qed.

(* An exclusive receiver loan excludes even a shared loan of another
   index. Coherence is inherited from the memory model. *)
Theorem exclusive_unique {A} (l : vector A) b r q s m p :
  receiver_ok l b -> resolve b r = Some (Exclusive,q) ->
  resolve b s = Some (m,p) -> r = s.
Proof.
  intros V R S.
  pose proof (proj2 (resolved_window _ _ _ _ _ V R)) as G.
  pose proof (proj2 (resolved_window _ _ _ _ _ V S)) as H.
  assert (E : ref_tag r = ref_tag s).
  { destruct (Nat.eq_dec (ref_tag r) (ref_tag s)) as [Eq|N]; [exact Eq|].
    destruct (effective_coherent _ _ _ 0 [] (receiver_sound _ _ V)
      _ _ _ _ N G H eq_refl); cbn [hi lo self_grant] in *; lia. }
  apply (resolve_spec _ _ _ _ _ V) in R as [I _], S as [J _].
  destruct r,s. cbn in *. congruence.
Qed.

Definition idle_receiver b := unborrowed (self_book b).

Theorem idle_iff {A} (l : vector A) b :
  receiver_ok l b ->
  (idle_receiver b = true <-> forall r, resolve b r = None).
Proof.
  intro V. unfold idle_receiver. rewrite unborrowed_spec. split.
  - intros H r. destruct (resolve b r) as [[m q]|] eqn:E; [|reflexivity].
    apply (resolve_spec _ _ _ _ _ V) in E as (_ & N & x & I & T & _).
    specialize (H x I). congruence.
  - intros H x I. destruct (Nat.eq_dec (tag x) 0) as [Eq|N]; [exact Eq|].
    assert (G : resolve b (ListRef (self_id b) (tag x)) =
                Some (access (region x),projection_at b (tag x))).
    { apply (resolve_spec _ _ _ _ _ V). split; [reflexivity|]. split; [exact N|].
      exists x. auto. }
    rewrite H in G. discriminate.
Qed.

Lemma live_blocks_owner {A} (l : vector A) b r m q :
  receiver_ok l b -> resolve b r = Some (m,q) ->
  idle_receiver b = false /\ effective (self_book b) 0 = None.
Proof.
  intros V R. split.
  - destruct (idle_receiver b) eqn:B; [|reflexivity].
    rewrite (proj1 (idle_iff _ _ V) B r) in R. discriminate.
  - apply (resolve_spec _ _ _ _ _ V) in R as (_ & N & x & I & T & _).
    pose proof (proj1 (projection_bound _ _ V _ I ltac:(congruence))) as P.
    assert (Busy : busy (self_book b) 0 = true).
    { apply existsb_exists. exists x. split; [exact I|]. apply below_spec. rewrite P. now left. }
    pose proof (receiver_sound _ _ V) as S.
    pose proof (get_exact _ _ _ _ S (has_owner _ _ _ S)) as O.
    change (get (self_book b) 0 = Some (owner 0 1)) in O.
    unfold effective. rewrite O. cbn [access owner region]. now rewrite Busy.
Qed.
