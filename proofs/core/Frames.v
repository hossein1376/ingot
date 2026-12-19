(* One initialized, owned i64 at an arbitrary slot in a larger world.
   A chain describes reborrows from the newest child back to the owner.
   The empty chain denotes the owner. Only the proofs materialize grants. *)
From Stdlib Require Import List ZArith Lia Bool.
Require Import ReadAt Bytes Storage Loans Mutation Machine.
Import ListNotations.
Open Scope Z_scope.

Definition chain := list (principal * mode).
Definition key (s : chain) := match s with [] => 0%nat | (u,_)::_ => u end.
Definition kind (s : chain) := match s with [] => Exclusive | (_,m)::_ => m end.
Definition interval a m := Grant a (a + 8) m.
Definition lineage (s : chain) := map fst s ++ [0%nat].
Definition node a s :=
  Loan (key s) (match s with [] => [] | _::t => lineage t end) (interval a (kind s)).
Fixpoint nodes a (s : chain) :=
  node a s :: match s with [] => [] | _::t => nodes a t end.
Definition canonical a n s := Book n (nodes a s).
Definition cell_at a z n s := Alloc a (encode64 z) (canonical a n s).

Record frame (w : world) (k : alloc_id) (a : Z) (n : nat) (s : chain) : Prop := {
  frame_safe : safe w;
  aligned : a mod 8 = 0;
  content : exists z, i64 z /\ slots w k = Some (cell_at a z n s)
}.

Lemma framed_book w k a n s :
  frame w k a n s -> sound_book a (a + 8) (canonical a n s).
Proof.
  intros [[V _] _ [z [_ K]]]. exact (proj2 (proj2 (proj2 (V _ _ K)))).
Qed.

Lemma lineage_nodes a s : map tag (nodes a s) = lineage s.
Proof.
  induction s as [|[u m] s IH]; [reflexivity|].
  change (u :: map tag (nodes a s) = u :: lineage s). now rewrite IH.
Qed.

Lemma head_in a s : In (node a s) (nodes a s).
Proof. destruct s; now left. Qed.

Lemma ancestor_member a s l u :
  In l (nodes a s) -> In u (ancestors l) -> In u (lineage s).
Proof.
  induction s as [|[i m] s IH]; intros [<-|L] I; cbn [node ancestors] in I.
  - contradiction.
  - contradiction.
  - right. exact I.
  - right. now apply IH.
Qed.

Lemma head_idle a n s :
  sound_book a (a+8) (canonical a n s) -> busy (canonical a n s) (key s) = false.
Proof.
  intro H. apply idle_spec. intros l L I.
  pose proof (older _ _ _ H l _ L I) as O.
  destruct s as [|[u m] s]; destruct L as [<-|L]; try contradiction;
    cbn [node key tag] in O; try lia.
  assert (In u (lineage s)) by exact (ancestor_member a s l u L I).
  pose proof (older _ _ _ H _ _ (head_in a ((u,m)::s)) H0) as Bad.
  cbn [node key tag] in Bad. lia.
Qed.

Definition tail_of (p s : chain) := exists prefix, s = prefix ++ p.
Lemma node_in a p s : tail_of p s -> In (node a p) (nodes a s).
Proof.
  intros [q ->]. induction q as [|x q IH]; [apply head_in|]. now right.
Qed.
Definition usable p s := p = s \/ (kind p = Shared /\ tail_of p s).
Lemma usable_grant a n s p :
  sound_book a (a+8) (canonical a n s) -> usable p s ->
  effective (canonical a n s) (key p) = Some (interval a (kind p)).
Proof.
  intros H U. apply (effective_spec _ _ _ _ _ H). exists (node a p).
  split.
  - destruct U as [->|[_ T]]; [apply head_in|now apply node_in].
  - split; [reflexivity|]. split; [reflexivity|].
    cbn [interval access]. destruct U as [->|[E _]]; [intros; now apply head_idle|congruence].
Qed.

(* The dynamic operations resolve allocation, address and tag from values.
   Lend returns the fresh ID actually issued by the memory machine. *)
Definition acquire w k a u m :=
  match slots w k with
  | None => None
  | Some c => option_map (fun t => (t, next_loan (ledger c)))
                         (perform w k u (Lend (interval a m)))
  end.

Theorem frame_lend w k a n s m :
  frame w k a n s -> (m = Exclusive -> kind s = Exclusive) ->
  exists t, acquire w k a (key s) m = Some (t,n) /\
    frame t k a (S n) ((n,m)::s) /\ steps w t.
Proof.
  intros F M. pose proof (framed_book _ _ _ _ _ F) as H.
  pose proof (usable_grant a n s s H (or_introl eq_refl)) as G.
  assert (Sub : subset (interval a m) (interval a (kind s))).
  { unfold subset. cbn [interval access lo hi]. repeat split; auto; lia. }
  destruct (can_delegate _ _ _ _ _ _ H G Sub) as [B D].
  assert (New : B = canonical a (S n) ((n,m)::s)).
  { unfold delegate in D.
    change (key s) with (tag (node a s)) in D.
    rewrite (get_exact _ _ _ _ H (head_in a s)) in D.
    destruct (fits _ _ _); [|discriminate]. injection D as <-.
    destruct s as [|[i q] rest]; reflexivity. }
  destruct F as [W A [z [Z K]]]. subst B.
  set (t := replace_slot w k (Some (cell_at a z (S n) ((n,m)::s)))).
  assert (P : perform w k (key s) (Lend (interval a m)) = Some t).
  { unfold perform. rewrite K. cbn [edit cell_at ledger]. now rewrite D. }
  exists t. split; [unfold acquire; now rewrite K, P|].
  split; [|exact (op_step _ _ _ _ _ _ (unchanged w) P)].
  constructor; [exact (perform_safe _ _ _ _ _ W P)|assumption|].
  exists z. split; [assumption|apply slot_here].
Qed.

(* Retire the newest actual loan. Source instructions cannot choose an ID. *)
Definition release_head w k :=
  match slots w k with
  | Some c => match loans (ledger c) with
              | l::_ => perform w k (tag l) EndLoan
              | [] => None end
  | None => None
  end.

Lemma other_tags u ls :
  ~ In u (map tag ls) ->
  filter (fun x => negb (Nat.eqb (tag x) u)) ls = ls.
Proof.
  induction ls as [|x xs IH]; [reflexivity|]. cbn [map In filter].
  intro H. assert (tag x <> u) by tauto. rewrite (proj2 (Nat.eqb_neq _ _) H0).
  now rewrite IH by tauto.
Qed.

Lemma end_chain a n u m s :
  sound_book a (a + 8) (canonical a n ((u,m)::s)) ->
  revoke (canonical a n ((u,m)::s)) u = Some (canonical a n s).
Proof.
  intro H. pose proof (head_in a ((u,m)::s)) as L.
  assert (Older : forall i, In i (lineage s) -> (i < u)%nat)
    by (intros i I; exact (older _ _ _ H _ _ L I)).
  assert (In 0%nat (lineage s)) by (unfold lineage; apply in_or_app; right; now left).
  assert (N : (u =? 0)%nat = false) by (apply Nat.eqb_neq; specialize (Older _ H0); lia).
  assert (X : ~ In u (map tag (nodes a s))).
  { rewrite lineage_nodes. intro I. specialize (Older _ I). lia. }
  unfold revoke. pose proof (get_exact _ _ _ _ H L) as Get.
  pose proof (head_idle _ _ _ H) as Idle.
  change (tag (node a ((u,m)::s))) with u in Get.
  change (key ((u,m)::s)) with u in Idle. rewrite Get, N, Idle.
  unfold remove_loan. cbn [orb canonical next_loan loans nodes filter node key tag].
  rewrite Nat.eqb_refl, (other_tags u _ X). reflexivity.
Qed.

Theorem frame_end w k a n u m s :
  frame w k a n ((u,m)::s) ->
  exists t, release_head w k = Some t /\ frame t k a n s /\ steps w t.
Proof.
  intro F. pose proof (end_chain _ _ _ _ _ (framed_book _ _ _ _ _ F)) as D.
  destruct F as [W A [z [Z K]]].
  set (t := replace_slot w k (Some (cell_at a z n s))).
  assert (P : perform w k u EndLoan = Some t).
  { unfold perform. rewrite K. cbn [edit cell_at ledger]. now rewrite D. }
  exists t. split; [unfold release_head; rewrite K; exact P|].
  split; [|exact (op_step _ _ _ _ _ _ (unchanged w) P)].
  constructor; [exact (perform_safe _ _ _ _ _ W P)|assumption|].
  exists z. split; [assumption|apply slot_here].
Qed.

Lemma frame_bounds w k a n s z :
  frame w k a n s -> slots w k = Some (cell_at a z n s) ->
  within64 (expose (cell_at a z n s)) a = true.
Proof.
  intros [ [V _] A _] K. destruct (V _ _ K) as [_ [P [R _]]].
  change (0 < a) in P. change (a + 8 <= limit) in R.
  unfold within64. rewrite !andb_true_iff, !Z.leb_le, Z.eqb_eq, Z.ltb_lt.
  change (start (expose (cell_at a z n s))) with a.
  change (finish (expose (cell_at a z n s))) with (a + 8). lia.
Qed.

Theorem frame_read w k a n s p :
  frame w k a n s -> usable p s ->
  exists z, read_word w k (key p) a = Some z /\ i64 z.
Proof.
  intros F U. pose proof (usable_grant _ _ _ _ (framed_book _ _ _ _ _ F) U) as G.
  destruct (content _ _ _ _ _ F) as [z [Z K]]. exists z. split; [|assumption].
  unfold read_word, load64. cbn [lookup_ptr provenance address snapshot live].
  rewrite K. cbn [option_map]. rewrite (frame_bounds _ _ _ _ _ _ F K).
  unfold permits. cbn [expose rights cell_at ledger]. rewrite G.
  cbn [interval lo hi]. rewrite !Z.leb_refl.
  change (start (expose (cell_at a z n s))) with a. rewrite Z.sub_diag.
  pose proof (signed_roundtrip z [] Z) as R. rewrite app_nil_r in R. exact R.
Qed.

Theorem frame_store w k a n s v :
  frame w k a n s -> kind s = Exclusive -> i64 v ->
  exists t, perform w k (key s) (Store a v) = Some t /\ frame t k a n s /\ steps w t.
Proof.
  intros F M V. pose proof (usable_grant _ _ _ s (framed_book _ _ _ _ _ F)
    (or_introl eq_refl)) as G. rewrite M in G.
  destruct (content _ _ _ _ _ F) as [z [Z K]].
  assert (P : permits (expose (cell_at a z n s)) (key s) Exclusive a 8 = true).
  { unfold permits. cbn [expose rights cell_at ledger]. rewrite G.
    cbn [interval access lo hi]. now rewrite !Z.leb_refl. }
  assert (W : writable (cell_at a z n s) (key s) a v = true).
  { unfold writable. rewrite (frame_bounds _ _ _ _ _ _ F K), P.
    rewrite !andb_true_iff, Z.leb_le, Z.ltb_lt. unfold i64 in V. tauto. }
  set (t := replace_slot w k (Some (cell_at a v n s))).
  assert (D : perform w k (key s) (Store a v) = Some t).
  { unfold perform. rewrite K. cbn [edit]. rewrite W.
    unfold write, position. cbn [cell_at base]. now rewrite Z.sub_diag. }
  exists t. split; [exact D|]. split; [|exact (op_step _ _ _ _ _ _ (unchanged w) D)].
  constructor; [exact (perform_safe _ _ _ _ _ (frame_safe _ _ _ _ _ F) D) |
               exact (aligned _ _ _ _ _ F)|].
  exists v. split; [exact V | apply slot_here].
Qed.

Theorem frame_free w k a n :
  frame w k a n [] ->
  exists t, perform w k 0%nat (Free a) = Some t /\ slots t k = None /\ steps w t.
Proof.
  intros [_ _ [z [_ K]]]. exists (replace_slot w k None).
  assert (D : perform w k 0%nat (Free a) = Some (replace_slot w k None)).
  { unfold perform. rewrite K. cbn [edit cell_at base]. now rewrite Z.eqb_refl. }
  split; [exact D|]. split; [apply slot_here|exact (op_step _ _ _ _ _ _ (unchanged w) D)].
Qed.

Lemma steps_compose w m t : steps w m -> steps m t -> steps w t.
Proof. intros R Q. induction Q; eauto using new_step, op_step, extend_step. Qed.
