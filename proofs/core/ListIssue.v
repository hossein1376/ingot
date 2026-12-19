(* Check the conflict rule against the existing delegate operation.
   Each issue records a fresh tag, even for identical shared views. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans ListLayout ListGrowth ListReceiver.
Import ListNotations.
Open Scope nat_scope.

Definition compatible_request b m :=
  forall r k q, resolve b r = Some (k,q) -> k = Shared /\ m = Shared.

Lemma receiver_owner {A} (l : vector A) b :
  receiver_ok l b -> get (self_book b) 0 = Some (owner 0 1).
Proof.
  intros [S _]. exact (get_exact _ _ _ _ S (has_owner _ _ _ S)).
Qed.

Theorem delegate_iff {A} (l : vector A) b m :
  receiver_ok l b ->
  ((exists C, delegate (self_book b) 0 (self_grant m) = Some C) <-> compatible_request b m).
Proof.
  intros V. unfold delegate. rewrite (receiver_owner _ _ V).
  assert (H : (exists C, (if fits (self_book b) (owner 0 1) (self_grant m)
      then Some (issue (self_book b) (owner 0 1) (self_grant m)) else None) = Some C) <->
      fits (self_book b) (owner 0 1) (self_grant m) = true).
  { destruct (fits _ _ _); split; eauto; try discriminate. intros [? E]. discriminate. }
  rewrite H. unfold fits. rewrite andb_true_iff, subsetb_spec, forallb_forall.
  split.
  - intros [_ All] r k q R.
    apply (resolve_spec _ _ _ _ _ V) in R as (_ & N & x & I & E & <- & _).
    destruct (projection_bound _ _ V x I ltac:(congruence)) as [_ [F _]].
    specialize (All x I). rewrite orb_true_iff, below_spec, compatibleb_spec in All.
    destruct All as [[T|[]]|C]; [cbn [owner tag] in T; congruence|].
    rewrite F in C. destruct C as [D|[D|D]]; [cbn in D; lia|cbn in D; lia|exact D].
  - intros All. split; [unfold subset; cbn; intuition lia|].
    intros x I. rewrite orb_true_iff, below_spec, compatibleb_spec.
    destruct (Nat.eq_dec (tag x) 0) as [N|N]; [left; now left|]. right.
    assert (R : resolve b (ListRef (self_id b) (tag x)) =
             Some (access (region x),projection_at b (tag x))).
    { apply (resolve_spec _ _ _ _ _ V). split; [reflexivity|]. split; [exact N|].
      exists x. auto. }
    right. right. exact (All _ _ _ R).
Qed.

Definition next_ref b := ListRef (self_id b) (next_loan (self_book b)).
Definition add_window b q C :=
  ReceiverState (self_id b) C (fun u =>
    if u =? next_loan (self_book b) then q else projection_at b u).
Definition issue_ref b m q :=
  option_map (add_window b q) (delegate (self_book b) 0 (self_grant m)).

Theorem issue_iff {A} (l : vector A) b m q :
  receiver_ok l b -> ((exists c, issue_ref b m q = Some c) <-> compatible_request b m).
Proof.
  intro V. rewrite <- (delegate_iff _ _ _ V). unfold issue_ref.
  destruct (delegate _ _ _); split; try (intros; eexists; reflexivity); intros [? D]; discriminate.
Qed.

Theorem issue_sound {A} (l : vector A) b m q c :
  receiver_ok l b -> in_list l q -> issue_ref b m q = Some c ->
  receiver_ok l c /\ resolve c (next_ref b) = Some (m,q) /\
  (forall h k p, resolve b h = Some (k,p) -> resolve c h = Some (k,p)) /\
  resolve b (next_ref b) = None.
Proof.
  intros V Q E. unfold issue_ref in E.
  destruct (delegate _ _ _) as [C|] eqn:D; [|discriminate]. injection E as <-.
  pose proof (receiver_sound _ _ V) as S.
  assert (N : 0 < next_loan (self_book b)) by exact (issued _ _ _ S _ (has_owner _ _ _ S)).
  pose proof (delegate_sound _ _ _ _ _ _ S D) as Sound.
  unfold delegate in D. rewrite (receiver_owner _ _ V) in D.
  destruct (fits _ _ _); [|discriminate]. injection D as <-.
  set (B := add_window b q (issue (self_book b) (owner 0 1) (self_grant m))).
  assert (K : forall x, In x (loans (self_book b)) ->
            projection_at B (tag x) = projection_at b (tag x)).
  { intros x I. unfold B. cbn [add_window projection_at].
    rewrite (proj2 (Nat.eqb_neq _ _) (Nat.lt_neq _ _ (issued _ _ _ S _ I))). reflexivity. }
  assert (T : receiver_ok l B).
  { constructor; [exact Sound|]. intros x [<-|I] J.
    - split; [reflexivity|]. split; [reflexivity|]. unfold B.
      cbn [add_window projection_at tag child]. now rewrite Nat.eqb_refl.
    - rewrite K by exact I. exact (projection_bound _ _ V _ I J). }
  split; [exact T|]. split.
  - apply (resolve_spec _ _ _ _ _ T). split; [reflexivity|].
    split; [cbn [next_ref ref_tag]; lia|]. exists (child (self_book b) (owner 0 1) (self_grant m)).
    split; [now left|]. split; [reflexivity|]. split; [reflexivity|].
    unfold B. cbn [add_window projection_at tag child]. now rewrite Nat.eqb_refl.
  - split.
    + intros h k p H. apply (resolve_spec _ _ _ _ _ V) in H as (I & J & x & X & E & F & G).
      apply (resolve_spec _ _ _ _ _ T). split; [exact I|]. split; [exact J|].
      exists x. rewrite K by assumption. split; [now right|auto].
    + destruct (resolve b (next_ref b)) as [[k p]|] eqn:H; [|reflexivity].
      apply (resolve_spec _ _ _ _ _ V) in H as (_ & _ & x & I & Eq & _).
      cbn [next_ref ref_tag] in Eq. pose proof (issued _ _ _ S _ I). lia.
Qed.
