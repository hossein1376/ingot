(* Analysis emits an end count at each point, never a chosen runtime tag.
   The evaluator consumes those counts without consulting the checker. *)
From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker Liveness.
Import ListNotations.

Inductive scheduled :=
| ExitAt (ends : nat) (x : local)
| RunAt (ends : nat) (i : instruction) (rest : scheduled)
| TestAt (ends : nat) (x : local) (yes no : scheduled).

Fixpoint erase q :=
  match q with
  | ExitAt _ x => Finish x
  | RunAt _ i rest => Do i (erase rest)
  | TestAt _ x yes no => IfZero x (erase yes) (erase no)
  end.

Fixpoint check_body (G : context) n s b {struct b} : option scheduled :=
  let '(ends,t) := trim (live_origins G b) s in
  let H := retain G b in
  match b with
  | Finish x =>
      match H x, t with
      | Some (View []), [] => Some (ExitAt ends x)
      | _, _ => None
      end
  | Do i rest =>
      match check_op H n t i with
      | None => None
      | Some (G',n',s') => option_map (RunAt ends i) (check_body G' n' s' rest)
      end
  | IfZero x yes no =>
      match H x with
      | Some Scalar =>
          match check_body H n t yes, check_body H n t no with
          | Some y, Some z => Some (TestAt ends x y z)
          | _, _ => None
          end
      | _ => None
      end
  end.

Fixpoint evaluate k w (r : registers) q {struct q} : option world :=
  match q with
  | ExitAt ends x =>
      match unwind k ends w, r x with
      | Some m, Some (Handle j a u) => perform m j u (Free a)
      | _, _ => None
      end
  | RunAt ends i rest =>
      match unwind k ends w with
      | Some m =>
          match eval_op m r i with
          | Some (t,r') => evaluate k t r' rest
          | None => None
          end
      | None => None
      end
  | TestAt ends x yes no =>
      match unwind k ends w, r x with
      | Some m, Some (Number z) =>
          if Z.eqb z 0 then evaluate k m r yes else evaluate k m r no
      | _, _ => None
      end
  end.

Theorem preserves_body b G n s q :
  check_body G n s b = Some q -> erase q = b.
Proof.
  revert G n s q. induction b as [x|i b IH|x l L r R]; intros G n s q; cbn [check_body];
    destruct (trim _ _) as [ends t].
  - destruct (retain _ _ _) as [[|[|j p]]|], t; try discriminate.
    intro E. now injection E as <-.
  - destruct (check_op _ _ _ _) as [[[G' n'] s']|]; [|discriminate].
    destruct (check_body _ _ _ _) eqn:D; [|discriminate].
    intro E. injection E as <-. cbn [erase]. now rewrite (IH _ _ _ _ D).
  - destruct (retain _ _ _) as [[|p]|]; try discriminate.
    destruct (check_body _ _ _ l) eqn:A; [|discriminate].
    destruct (check_body _ _ _ r) eqn:B; [|discriminate].
    intro E. injection E as <-. cbn [erase]. now rewrite (L _ _ _ _ A), (R _ _ _ _ B).
Qed.

(* Every input realizing the context executes without a denied access,
   an invalid local use or a failed release, and consumes the owner. *)
Theorem body_sound b w k a n s G r q :
  matches w k a n s G r -> check_body G n s b = Some q ->
  exists t, evaluate k w r q = Some t /\ steps w t /\ slots t k = None.
Proof.
  revert w n s G r q. induction b as [x|i b IH|x l L right R];
    intros w n s G r q M; cbn [check_body];
    destruct (trim _ _) as [ends t] eqn:E;
    destruct (prepare_sound _ _ _ _ _ _ _ _ _ _ M E) as (v & U & P & V).
  - destruct (retain _ _ _) as [[|[|j p]]|] eqn:X; try discriminate.
    destruct t; [|discriminate]. intro C. injection C as <-.
    destruct V as [F _ A]. destruct (frame_free _ _ _ _ F) as (m & D & Gone & Q).
    exists m. split.
    + cbn [evaluate]. rewrite U, (lookup_view _ _ _ _ _ _ A X). exact D.
    + exact (conj (steps_compose _ _ _ P Q) Gone).
  - destruct (check_op _ _ _ _) as [[[G' n'] s']|] eqn:I; [|discriminate].
    destruct (check_body _ _ _ _) as [rest|] eqn:B; [|discriminate].
    intro C. injection C as <-.
    destruct (instruction_sound _ _ _ _ _ _ _ _ _ _ _ V I) as (h & f & Op & Q & H).
    destruct (IH _ _ _ _ _ _ H B) as (m & D & T & Gone).
    exists m. split; [cbn [evaluate]; now rewrite U, Op|].
    exact (conj (steps_compose _ _ _ P (steps_compose _ _ _ Q T)) Gone).
  - destruct (retain _ _ _) as [[|p]|] eqn:X; try discriminate.
    destruct (check_body _ _ _ l) eqn:A; [|discriminate].
    destruct (check_body _ _ _ right) eqn:B; [|discriminate].
    intro C. injection C as <-.
    destruct (lookup_word _ _ _ _ _ (values_okay _ _ _ _ _ _ _ V) X) as (z & Z & _).
    cbn [evaluate]. rewrite U, Z. destruct (Z.eqb z 0).
    + destruct (L _ _ _ _ _ _ V A) as (m & D & T & Gone).
      exists m. exact (conj D (conj (steps_compose _ _ _ P T) Gone)).
    + destruct (R _ _ _ _ _ _ V B) as (m & D & T & Gone).
      exists m. exact (conj D (conj (steps_compose _ _ _ P T) Gone)).
Qed.

Definition entry_context : context := set_local (fun _ => None) 0%nat (Some (View [])).
Definition entry_values k a : registers :=
  set_local (fun _ => None) 0%nat (Some (Handle k a 0%nat)).
Definition check b := check_body entry_context 1%nat [] b.

Lemma entry_matches w k a :
  frame w k a 1%nat [] -> matches w k a 1%nat [] entry_context (entry_values k a).
Proof.
  intro F. constructor; [exact F| |].
  - constructor; unfold entry_context, set_local.
    + intros x p. destruct (Nat.eq_dec x 0); [|discriminate].
      intro E. injection E as <-. now exists [].
    + intros x y p. destruct (Nat.eq_dec x 0), (Nat.eq_dec y 0);
        intros; try discriminate; congruence.
  - intros x t. unfold entry_context, entry_values, set_local.
    destruct (Nat.eq_dec x 0); [|discriminate]. intro E. injection E as <-.
    eexists. split; [reflexivity|exact (view_value k a [])].
Qed.

Theorem checker_sound b q :
  check b = Some q ->
  erase q = b /\
  forall w k a, frame w k a 1%nat [] ->
  exists t, evaluate k w (entry_values k a) q = Some t /\
            steps w t /\ safe t /\ slots t k = None.
Proof.
  intro C. split; [exact (preserves_body _ _ _ _ _ C)|].
  intros w k a F. destruct (body_sound _ _ _ _ _ _ _ _ _ (entry_matches _ _ _ F) C)
    as (t & Exec & R & Gone).
  exists t. exact (conj Exec (conj R (conj (steps_safe _ _ (frame_safe _ _ _ _ _ F) R) Gone))).
Qed.

(* Construct the entry contract using the previous machine, for any legal
   placement in any safe world and any signed i64. *)
Theorem initialize_frame w a z :
  safe w -> space w a 8%nat -> (a mod 8 = 0)%Z -> i64 z ->
  exists t, perform (reserve w a 8%nat) (fresh w) 0%nat (Store a z) = Some t /\
            steps w t /\ frame t (fresh w) a 1%nat [].
Proof.
  intros S Room A Z. pose proof (reserve_safe _ _ _ S Room) as Safe.
  destruct Room as [P [N [B D]]].
  assert (K : slots (reserve w a 8) (fresh w) = Some (blank a 8)) by apply slot_here.
  assert (W : writable (blank a 8) 0%nat a z = true).
  { assert (Bound : within64 (expose (blank a 8)) a = true).
    { unfold within64. rewrite !andb_true_iff, !Z.leb_le, Z.eqb_eq, Z.ltb_lt.
      change (start (expose (blank a 8))) with a.
      change (finish (expose (blank a 8))) with (a + 8)%Z. lia. }
    assert (Perm : permits (expose (blank a 8)) 0%nat Exclusive a 8 = true).
    { change ((a <=? a)%Z && (a + 8 <=? a + 8)%Z && true && true = true).
      now rewrite !Z.leb_refl. }
    unfold writable. rewrite Bound, Perm, !andb_true_iff, Z.leb_le, Z.ltb_lt.
    unfold i64 in Z. tauto. }
  set (t := replace_slot (reserve w a 8) (fresh w) (Some (cell_at a z 1%nat []))).
  assert (E : perform (reserve w a 8) (fresh w) 0%nat (Store a z) = Some t).
  { unfold perform. rewrite K. cbn [edit]. rewrite W.
    unfold write, position. cbn [blank base]. now rewrite Z.sub_diag. }
  exists t. split; [exact E|]. split.
  - eapply op_step with (m:=reserve w a 8); [apply new_step; [constructor|unfold space; tauto]|exact E].
  - constructor; [exact (perform_safe _ _ _ _ _ Safe E)|assumption|].
    exists z. split; [assumption|apply slot_here].
Qed.
