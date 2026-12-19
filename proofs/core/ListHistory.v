(* A history over one receiver lifetime. Owner calls are overapproximated
   by arbitrary changes of the vector, always keeping the same book.
   Observations and refusals take zero steps. Destruction is terminal. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListLoans ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListTakeSlots ListRemoval ListDrain ListDeinit ListGuard.
Import ListNotations.
Open Scope nat_scope.

Section Histories.
Context {A : Type} (describe : A -> aggregate bundle).
Implicit Types (l y z : vector A) (b c d : receiver_state).

Inductive list_step l b : vector A -> receiver_state -> Prop :=
| step_lend op c r : borrow_list b l op = Some (BorrowedRef c r) -> list_step l b l c
| step_end r c : end_ref b r = Some c -> list_step l b l c
| step_write r i (edit : payload_update describe) y :
    write_ref b r l i edit = Some y -> list_step l b y b
| step_owner y : idle_receiver b = true -> list_step l b y b.

Inductive history l b : vector A -> receiver_state -> Prop :=
| here : history l b l b
| later y c z d : history l b y c -> list_step y c z d -> history l b z d.

Lemma step_book l b y c : list_step l b y c -> table_step b c.
Proof.
  intros H. destruct H as [op c r E|r c E| |]; try constructor.
  - destruct (borrow_inv _ _ _ _ _ E) as [_ [D _]]. eapply table_open. exact D.
  - eapply table_close. exact E.
Qed.

Lemma step_ok l b y c : receiver_ok l b -> list_step l b y c -> receiver_ok y c.
Proof.
  intros V H. destruct H as [op c r E|r c E|r i edit y E|y I].
  - exact (proj1 (borrow_sound _ _ _ _ _ V E)).
  - exact (proj1 (end_sound _ _ _ _ V E)).
  - apply write_ref_spec in E as (p & _ & _ & ->). destruct V; now constructor.
  - exact (receiver_after_owner _ _ _ V I).
Qed.

Theorem history_ok l b y c : receiver_ok l b -> history l b y c -> receiver_ok y c.
Proof. intros V H. induction H; [exact V|eapply step_ok; eassumption]. Qed.

Theorem history_stale l b y c r : history l b y c -> stale b r -> stale c r.
Proof.
  intros H Old. induction H; [exact Old|].
  eapply expiry_step; [eapply step_book; eassumption|assumption].
Qed.

Theorem no_revival l b c y d r i (edit : payload_update describe) :
  receiver_ok l b -> end_ref b r = Some c -> history l c y d ->
  resolve d r = None /\ end_ref d r = None /\
  read_ref d r y i = None /\ write_ref d r y i edit = None.
Proof.
  intros V E H. destruct (end_sound _ _ _ _ V E) as [_ [Old _]].
  destruct (stale_denied _ _ (history_stale _ _ _ _ _ H Old)) as [R D].
  split; [exact R|]. split; [exact D|now apply unresolved_access].
Qed.

Definition pinned l y m q :=
  storage_ref y = storage_ref l /\ used y = used l /\ room_for y = room_for l /\
  (m = Shared -> entries y = entries l) /\
  forall k, k < first_slot q \/ first_slot q + slot_count q <= k ->
            nth_error (entries y) k = nth_error (entries l) k.

Lemma pinned_refl l m q : pinned l l m q.
Proof. unfold pinned. auto. Qed.

Lemma pinned_trans l y z m q : pinned l y m q -> pinned y z m q -> pinned l z m q.
Proof.
  intros (A1 & A2 & A3 & A4 & A5) (B1 & B2 & B3 & B4 & B5).
  unfold pinned. rewrite B1,B2,B3. repeat split; try assumption.
  - intro H. now rewrite B4,A4.
  - intros k H. now rewrite B5,A5.
Qed.

Lemma step_pinned l b y c h m q :
  receiver_ok l b -> resolve b h = Some (m,q) -> list_step l b y c ->
  stale c h \/ (resolve c h = Some (m,q) /\ pinned l y m q).
Proof.
  intros V R H. destruct H as [op c r E|r c E|r i edit y E|y I].
  - destruct (borrow_sound _ _ _ _ _ V E) as (_ & _ & Frame & _).
    right. split; [exact (Frame _ _ _ R)|apply pinned_refl].
  - destruct (end_sound _ _ _ _ V E) as [_ [Old Frame]].
    destruct (ref_eq h r) as [->|N]; [now left|].
    right. split; [now rewrite Frame|apply pinned_refl].
  - apply write_ref_spec in E as (p & S & B & ->).
    pose proof (exclusive_unique _ _ _ _ _ _ _ V S R). subst r. rewrite R in S.
    injection S as -> ->. right. split; [exact R|].
    unfold pinned. repeat split; try discriminate.
    intros k K. cbn [update_slot entries]. rewrite modify_nth.
    rewrite (proj2 (Nat.eqb_neq (first_slot p + Z.to_nat i) k) ltac:(lia)). reflexivity.
  - rewrite (proj1 (live_blocks_owner _ _ _ _ _ V R)) in I. discriminate.
Qed.

Theorem history_pinned l b y c h m q :
  receiver_ok l b -> resolve b h = Some (m,q) -> history l b y c ->
  stale c h \/ (resolve c h = Some (m,q) /\ pinned l y m q).
Proof.
  intros V R H. induction H as [|y c z d Past IH Step].
  - right. split; [exact R|apply pinned_refl].
  - destruct IH as [Old|[Live P]].
    + left. exact (expiry_step _ _ _ (step_book _ _ _ _ Step) Old).
    + destruct (step_pinned _ _ _ _ _ _ _ (history_ok _ _ _ _ V Past) Live Step)
        as [Old|[Now Q]]; [now left|].
      right. split; [exact Now|exact (pinned_trans _ _ _ _ _ P Q)].
Qed.
(* At the entry to any admitted owner operation, every previously
   issued handle is already dead, even if the call will do no work. *)
Theorem owner_requires_expiry {X} l b op c h y d (run : unit -> option X) result :
  receiver_ok l b -> borrow_list b l op = Some (BorrowedRef c h) ->
  history l c y d -> with_owner d run = Some result -> stale d h.
Proof.
  intros V E H Call. destruct (borrow_sound _ _ _ _ _ V E) as (T & R & _).
  destruct (history_pinned _ _ _ _ _ _ _ T R H) as [Old|[Live _]]; [exact Old|].
  apply (owner_call_iff y _ _ _ (history_ok _ _ _ _ T H)) in Call as [Free _].
  rewrite Free in Live. discriminate.
Qed.

(* Until the handle expires, even the overapproximation of owner calls
   cannot run. The same world and the same item claims still suffice. *)
Lemma contents_step l b y c h m q w f xs :
  receiver_ok l b -> resolve b h = Some (m,q) -> list_rep describe w f l xs ->
  list_step l b y c ->
  exists ys, list_rep describe w f y ys /\ item_claims describe ys = item_claims describe xs.
Proof.
  intros V R Rep H. destruct H as [op c r E|r c E|r i edit y E|y I].
  - exists xs. auto.
  - exists xs. auto.
  - destruct (write_ref_sound _ _ _ _ _ _ _ _ _ V Rep E)
      as (j & x & _ & _ & _ & _ & _ & Result). eexists. exact Result.
  - rewrite (proj1 (live_blocks_owner _ _ _ _ _ V R)) in I. discriminate.
Qed.

Theorem borrowed_contents l b op c h y d w f xs :
  receiver_ok l b -> list_rep describe w f l xs ->
  borrow_list b l op = Some (BorrowedRef c h) -> history l c y d ->
  stale d h \/
    (resolve d h = Some (method_mode op, method_window l op) /\
     pinned l y (method_mode op) (method_window l op) /\
     exists ys, list_rep describe w f y ys /\ item_claims describe ys = item_claims describe xs).
Proof.
  intros V Rep E H. destruct (borrow_sound _ _ _ _ _ V E) as (T & R & _).
  induction H as [|y d z e Past IH Step].
  - right. split; [exact R|]. split; [apply pinned_refl|exists xs; auto].
  - destruct IH as [Old|(Live & P & ys & Y & K)].
    + left. exact (expiry_step _ _ _ (step_book _ _ _ _ Step) Old).
    + pose proof (history_ok _ _ _ _ T Past) as U.
      destruct (step_pinned _ _ _ _ _ _ _ U Live Step) as [Old|[Now Q]]; [now left|].
      right. split; [exact Now|]. split; [exact (pinned_trans _ _ _ _ _ P Q)|].
      destruct (contents_step _ _ _ _ _ _ _ _ _ _ U Live Y Step) as (zs & Zs & Eq).
      exists zs. split; [exact Zs|now rewrite Eq].
Qed.
End Histories.
