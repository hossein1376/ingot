(* Changing one allocation updates the view of it held by every alias.
   A joined source can select different allocations on different paths. *)
From Stdlib Require Import List ZArith Lia Bool.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness JoinFacts.
Import ListNotations.
Open Scope nat_scope.

Lemma decode_nodes a s :
  map (fun l => (tag l, access (region l))) (nodes a s) = s ++ [(0,Exclusive)].
Proof.
  induction s as [|[u m] s IH]; [reflexivity|].
  cbn [nodes map node tag region interval access key kind app]. now rewrite IH.
Qed.

Lemma unique_profile w k a n s j q :
  frame w k a n s -> frame w k a j q -> n = j /\ s = q.
Proof.
  intros [_ _ [v [_ V]]] [_ _ [z [_ Z]]]. rewrite V in Z.
  apply (f_equal (option_map ledger)) in Z.
  change (Some (canonical a n s) = Some (canonical a j q)) in Z.
  assert (B : canonical a n s = canonical a j q) by congruence.
  split; [exact (f_equal next_loan B)|].
  assert (T : nodes a s = nodes a q) by exact (f_equal loans B).
  apply (f_equal (map (fun l => (tag l, access (region l))))) in T.
  rewrite !decode_nodes in T. now apply app_inv_tail in T.
Qed.

Lemma untouched_frame w t k u op j a n s :
  perform w k u op = Some t -> j <> k ->
  frame w j a n s -> frame t j a n s.
Proof.
  intros E N [S A [v [V X]]]. constructor; [exact (perform_safe _ _ _ _ _ S E)|exact A|].
  exists v. split; [exact V|]. unfold perform in E.
  destruct (slots w k) as [c|]; [|discriminate].
  destruct (edit c u op); [discriminate| |]; injection E as <-;
    now rewrite slot_elsewhere by exact N.
Qed.

Inductive change := Extend (m : mode) | Pop | Reset | Dispose.

Definition adjust (action : change) source old :=
  match source, old with
  | Points i _ _ _, Points j p n s =>
      if Nat.eqb i j then
        match action with
        | Extend m => Points j p (S n) ((n,m)::s)
        | Pop => match p with
                 | [] => Points j [] n (tl s)
                 | _::_ => if current p s then Unavailable else Points j p n (tl s)
                 end
        | Reset => match p with [] => Points j [] n [] | _::_ => Unavailable end
        | Dispose => Unavailable
        end
      else old
  | _, _ => old
  end.

Definition transport D w t action source :=
  forall f v, realizes D w f v -> realizes D t (adjust action source f) v.

Lemma same_root_or_other D w t i p n s action u op :
  perform w (slot D i) u op = Some t ->
  frame w (slot D i) (addr D i) n s ->
  (forall q v, v = Some (Handle (slot D i) (addr D i) (key q)) -> tail_of q s ->
    realizes D t (adjust action (Points i p n s) (Points i q n s)) v) ->
  transport D w t action (Points i p n s).
Proof.
  intros E F H [| |j q b r] v V; [exact V|exact V|].
  destruct V as (X & Tail & B). destruct (Nat.eq_dec i j) as [<-|N].
  - destruct (unique_profile _ _ _ _ _ _ _ F B) as [<- <-]. now apply H.
  - cbn [adjust]. rewrite (proj2 (Nat.eqb_neq _ _) N).
    split; [exact X|]. split; [exact Tail|].
    apply (untouched_frame _ _ _ _ _ _ _ _ _ E); [|exact B].
    intros Eq. apply N. apply (distinct D). symmetry. exact Eq.
Qed.

Lemma push_transport D w t i n s m :
  frame w (slot D i) (addr D i) n s ->
  acquire w (slot D i) (addr D i) (key s) m = Some (t,n) ->
  frame t (slot D i) (addr D i) (S n) ((n,m)::s) ->
  transport D w t (Extend m) (Points i s n s).
Proof.
  intros F E New. unfold acquire in E. destruct (slots w _) as [c|]; [|discriminate].
  destruct (perform _ _ _ _) eqn:Op; [|discriminate]. injection E as -> _.
  eapply same_root_or_other; [exact Op|exact F|].
  intros q v X [l L]. cbn [adjust]. rewrite Nat.eqb_refl.
  split; [exact X|]. split; [|exact New]. exists ((n,m)::l). now rewrite L.
Qed.

Lemma pop_transport D w t i n u m s :
  frame w (slot D i) (addr D i) n ((u,m)::s) ->
  perform w (slot D i) u EndLoan = Some t ->
  frame t (slot D i) (addr D i) n s ->
  transport D w t Pop (Points i ((u,m)::s) n ((u,m)::s)).
Proof.
  intros F E New. eapply same_root_or_other; [exact E|exact F|].
  intros q v X [l L]. cbn [adjust]. rewrite Nat.eqb_refl.
  destruct q as [|b q].
  - split; [exact X|]. split; [exists s; now rewrite app_nil_r|exact New].
  - unfold current. destruct (chain_eq (b::q) ((u,m)::s)) as [|N]; [exact I|].
    split; [exact X|]. split; [|exact New]. destruct l as [|x l].
    + cbn in L. congruence.
    + cbn [app] in L. injection L as _ Q. now exists l.
Qed.

Lemma free_transport D w t i n :
  frame w (slot D i) (addr D i) n [] ->
  perform w (slot D i) 0 (Free (addr D i)) = Some t ->
  transport D w t Dispose (Points i [] n []).
Proof.
  intros F E. eapply same_root_or_other; [exact E|exact F|].
  intros. cbn [adjust]. rewrite Nat.eqb_refl. exact I.
Qed.

Lemma store_transport D w t i n s z :
  frame w (slot D i) (addr D i) n s ->
  perform w (slot D i) (key s) (Store (addr D i) z) = Some t ->
  frame t (slot D i) (addr D i) n s ->
  forall f v, realizes D w f v -> realizes D t f v.
Proof.
  intros F E New [| |j q b r] v V; [exact V|exact V|].
  destruct V as (X & Tail & B). split; [exact X|]. split; [exact Tail|].
  destruct (Nat.eq_dec i j) as [<-|N].
  - destruct (unique_profile _ _ _ _ _ _ _ F B) as [<- <-]. exact New.
  - apply (untouched_frame _ _ _ _ _ _ _ _ _ E); [|exact B].
    intros Eq. apply N. apply (distinct D). symmetry. exact Eq.
Qed.

(* Keep every possible effect, including leaving an alias untouched if
   this instruction may select a different root. *)
Definition update_all (A : summary) action (sources : alternatives) : summary :=
  fun x => nodup fact_eq
    (flat_map (fun f => map (adjust action f) (A x)) sources).

Lemma update_sound D G w t r action sources f :
  models D G w r -> safe t -> In f sources -> transport D w t action f ->
  models D (update_all G action sources) t r.
Proof.
  intros [_ A] S X T. split; [exact S|]. intro x.
  destruct (A x) as (g & H & V). exists (adjust action f g).
  split; [|exact (T _ _ V)]. unfold update_all. rewrite nodup_In.
  apply in_flat_map. exists f. split; [exact X|now apply in_map].
Qed.

(* Explicit end of a borrow scope for one owner. The number of pops may
   differ across predecessors. It is read from the actual ghost ledger. *)
Definition drain w k :=
  match slots w k with
  | None => None
  | Some c => unwind k (Nat.pred (length (loans (ledger c)))) w
  end.

Lemma pop_others w k t j :
  release_head w k = Some t -> j <> k -> slots t j = slots w j.
Proof.
  unfold release_head, perform. destruct (slots w k) as [c|]; [|discriminate].
  destruct (loans _) as [|l rest]; [discriminate|].
  destruct (edit _ _ _); [discriminate| |]; intros E N; injection E as <-;
    now apply slot_elsewhere.
Qed.

Lemma unwind_others k n w t j :
  unwind k n w = Some t -> j <> k -> slots t j = slots w j.
Proof.
  revert w. induction n as [|n IH]; intros w E N; cbn [unwind] in E.
  - now injection E as ->.
  - destruct (release_head w k) eqn:H; [|discriminate].
    rewrite (IH _ E N). exact (pop_others _ _ _ _ H N).
Qed.

Lemma drain_frame w k a n s :
  frame w k a n s ->
  exists t, drain w k = Some t /\ steps w t /\ frame t k a n [].
Proof.
  intro F. destruct (content _ _ _ _ _ F) as (z & _ & K).
  assert (E : trim [] s = (length s, [])).
  { clear F K. induction s as [|[u m] s IH]; [reflexivity|].
    cbn [trim]. now rewrite IH. }
  unfold drain. rewrite K. cbn [ledger cell_at loans canonical].
  pose proof (f_equal (@length _) (decode_nodes a s)) as L.
  rewrite length_map, length_app in L. cbn [length] in L.
  replace (Nat.pred (length (nodes a s))) with (length s) by lia.
  exact (trim_executes _ _ _ _ _ _ _ _ F E).
Qed.

Lemma drain_transport D w t i n s :
  frame w (slot D i) (addr D i) n s ->
  drain w (slot D i) = Some t -> frame t (slot D i) (addr D i) n [] ->
  transport D w t Reset (Points i [] n s).
Proof.
  intros F E New [| |j q b r] v V; [exact V|exact V|].
  destruct V as (X & Tail & B). cbn [adjust].
  destruct (Nat.eqb i j) eqn:J.
  - apply Nat.eqb_eq in J. subst j.
    destruct (unique_profile _ _ _ _ _ _ _ F B) as [<- <-].
    destruct q; [|exact I]. split; [exact X|]. split; [now exists []|exact New].
  - apply Nat.eqb_neq in J.
    assert (N : slot D j <> slot D i) by (intro Q; apply J; apply (distinct D); auto).
    unfold drain in E. destruct (slots w _) eqn:K; [|discriminate].
    split; [exact X|]. split; [exact Tail|]. destruct B as [_ A [z [Z C]]].
    constructor; [exact (frame_safe _ _ _ _ _ New)|exact A|].
    exists z. now rewrite (unwind_others _ _ _ _ _ E N).
Qed.
