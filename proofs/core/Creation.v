(* Check an allocator's proposal against the actual heap. Only a
   successful reservation and initialization publishes a new handle. *)
From Stdlib Require Import List ListDec Sorting.Permutation Bool ZArith Lia.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames Bodies.
Import ListNotations.
Open Scope nat_scope.

Definition allocator := world -> option Z.

Definition clear_word (w : world) (a : Z) k :=
  match slots w k with
  | None => true
  | Some c => ((a + 8 <=? start (expose c)) || (finish (expose c) <=? a))%Z
  end.
Definition fits_word w (a : Z) :=
  (0 <? a)%Z && (a + 8 <=? limit)%Z && (a mod 8 =? 0)%Z &&
  forallb (clear_word w a) (seq 0 (fresh w)).

Lemma fits_word_spec w a :
  safe w -> (fits_word w a = true <-> space w a 8 /\ (a mod 8 = 0)%Z).
Proof.
  intros [Valid _]. unfold fits_word, space.
  rewrite !andb_true_iff, Z.ltb_lt, Z.leb_le, Z.eqb_eq, forallb_forall.
  split.
  - intros [[[P B] A] Clear]. split; [|exact A].
    split; [exact P|]. split; [lia|]. split; [exact B|].
    intros k c K. assert (I : In k (seq 0 (fresh w))).
    { apply in_seq. pose proof (proj1 (Valid _ _ K)). lia. }
    specialize (Clear k I). unfold clear_word in Clear. rewrite K in Clear.
    rewrite orb_true_iff, !Z.leb_le in Clear. exact Clear.
  - intros [[P [_ [B Clear]]] A]. split; [exact (conj (conj P B) A)|].
    intros k I. unfold clear_word. destruct (slots w k) as [c|] eqn:K; [|reflexivity].
    rewrite orb_true_iff, !Z.leb_le. exact (Clear _ _ K).
Qed.

Definition issue_word (offer : allocator) w z : option (world * Z) :=
  match offer w with
  | Some a =>
      if fits_word w a then
        option_map (fun t => (t,a))
          (perform (reserve w a 8) (fresh w) 0 (Store a z))
      else None
  | None => None
  end.

Lemma perform_counter w k u op t :
  perform w k u op = Some t -> fresh t = fresh w.
Proof.
  unfold perform. destruct (slots w k); [|discriminate].
  destruct (edit _ _ _); [discriminate| |]; intro E; now injection E as <-.
Qed.

Theorem issue_success offer w z t a :
  safe w -> i64 z -> issue_word offer w z = Some (t,a) ->
  fresh t = S (fresh w) /\ steps w t /\ frame t (fresh w) a 1 [] /\
  (forall k, k <> fresh w -> slots t k = slots w k).
Proof.
  intros Safe Z. unfold issue_word. destruct (offer w) as [b|] eqn:O; [|discriminate].
  destruct (fits_word w b) eqn:F; [|discriminate].
  apply (fits_word_spec _ _ Safe) in F as [Room A].
  destruct (initialize_frame _ _ _ Safe Room A Z) as (u & E & R & T).
  rewrite E. intro P. injection P as <- <-.
  split; [exact (perform_counter _ _ _ _ _ E)|].
  split; [exact R|]. split; [exact T|]. intros k N.
  unfold perform in E. destruct (slots _ _); [|discriminate].
  destruct (edit _ _ _); [discriminate| |]; injection E as <-;
    rewrite slot_elsewhere by exact N; unfold reserve; cbn [slots replace_slot];
    destruct (Nat.eq_dec _ _); congruence.
Qed.

Theorem issue_failure offer w z :
  safe w -> i64 z ->
  (issue_word offer w z = None <->
   offer w = None \/ exists a, offer w = Some a /\ fits_word w a = false).
Proof.
  intros Safe Z. unfold issue_word. destruct (offer w) as [a|]; [|intuition].
  destruct (fits_word w a) eqn:F.
  - destruct (proj1 (fits_word_spec _ _ Safe) F) as [Room A].
    destruct (initialize_frame _ _ _ Safe Room A Z) as (u & E & _). rewrite E.
    split; [discriminate|]. intros [H|(b & H & K)]; [discriminate|congruence].
  - split; [intro; right; now exists a|auto].
Qed.

Theorem issue_reads_back offer w z t a :
  issue_word offer w z = Some (t,a) -> read_word t (fresh w) 0 a = Some z.
Proof.
  unfold issue_word. destruct (offer w) as [b|]; [|discriminate].
  destruct (fits_word w b); [|discriminate].
  destruct (perform _ _ _ _) eqn:E; [|discriminate]. intro P. injection P as <- <-.
  exact (store_reads_back _ _ _ _ _ _ E).
Qed.
