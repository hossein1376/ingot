(* Copy only shared views. A move clears its source. Assignment may
   replace an old binding because cleanup follows every chosen edge. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListReborrow ListSweep ListHolders ListDemand.
Import ListNotations.
Open Scope nat_scope.

Definition no_views : bindings := fun _ => None.
Definition move_binding (r : bindings) a d h :=
  set_local (set_local r a None) d (Some h).

Section Registers.
Context {A : Type}.
Implicit Types (l : vector A) (r : bindings).

Lemma empty_ready l id : ready l (new_receiver id) no_views.
Proof.
  constructor; [apply direct_tree,receiver_init| |]; unfold tracked,unique_writers,no_views;
    intros; discriminate.
Qed.

Lemma bind_ready l b r d h x :
  ready l b r -> held b h x ->
  (access (region x) = Exclusive -> forall a, r a <> Some h) ->
  ready l b (set_local r d (Some h)).
Proof.
  intros [V T U] X Free. constructor; [exact V| |].
  - intros a g. unfold set_local. destruct (Nat.eq_dec a d); [|apply T].
    intro E. injection E as <-. eauto.
  - intros a e g y. unfold set_local.
    destruct (Nat.eq_dec a d) as [->|N], (Nat.eq_dec e d) as [->|K]; intros E F Y M.
    + reflexivity.
    + injection E as <-. rewrite (held_unique _ _ _ _ _ V Y X) in M. contradiction (Free M e F).
    + injection F as <-. rewrite (held_unique _ _ _ _ _ V Y X) in M. contradiction (Free M a E).
    + exact (U _ _ _ _ E F Y M).
Qed.

Lemma move_ready l b r a d h :
  ready l b r -> r a = Some h -> ready l b (move_binding r a d h).
Proof.
  intros [V T U] E. destruct (T _ _ E) as [x X]. apply (bind_ready _ _ _ _ _ x); [|exact X|].
  - constructor; [exact V| |].
    + intros i k. unfold set_local. destruct (Nat.eq_dec i a); [discriminate|apply T].
    + intros i j k y. unfold set_local. destruct (Nat.eq_dec i a), (Nat.eq_dec j a);
        try discriminate. apply U.
  - intros M i. unfold set_local. destruct (Nat.eq_dec i a); [discriminate|].
    intro F. now apply n, (U _ _ _ _ F E X M).
Qed.

Lemma extend_ready l b c r d m q :
  ready l b r -> tree_ok l c -> extension b c m q ->
  ready l c (set_local r d (Some (next_ref b))).
Proof.
  intros [V T U] W (_ & Frame & _ & Fresh & R).
  destruct (resolve_held _ _ _ _ (book_ok _ _ W) R) as (x & X & _).
  apply (bind_ready _ _ _ _ _ x); [|exact X|].
  - constructor; [exact W| |].
    + intros a h E. destruct (T _ _ E) as [y Y]. exists y. exact (proj1 (Frame _ _ Y)).
    + intros a e h y E F Y M. destruct (T _ _ E) as [z Z].
      rewrite (held_unique _ _ _ _ _ W Y (proj1 (Frame _ _ Z))) in M.
      exact (U _ _ _ _ E F Z M).
  - intros _ a E. destruct (T _ _ E) as (y & _ & _ & Y & J). specialize (Fresh y Y). lia.
Qed.

(* Binding operations touch no slot. Copy and move require a usable
   source, so a suspended exclusive parent cannot be moved away. *)
Definition register_step l b r op : option (receiver_state * bindings) :=
  match op with
  | OpenView d meth =>
      match borrow_list b l meth with
      | Some (BorrowedRef c h) => Some (c,set_local r d (Some h))
      | _ => None
      end
  | SliceView d a m i j =>
      match r a with
      | Some h => option_map (fun c => (c,set_local r d (Some (next_ref b)))) (reborrow b h m i j)
      | None => None
      end
  | CopyView d a =>
      match r a with
      | Some h => match resolve b h with
                  | Some (Shared,_) => Some (b,set_local r d (Some h))
                  | _ => None
                  end
      | None => None
      end
  | MoveView d a =>
      match r a with
      | Some h => match resolve b h with
                  | Some _ => Some (b,move_binding r a d h)
                  | _ => None
                  end
      | None => None
      end
  | _ => None
  end.

Theorem register_sound l b r op c s :
  ready l b r -> register_step l b r op = Some (c,s) ->
  ready l c s /\ (forall h, stale b h -> stale c h).
Proof.
  intros V. pose proof (valid_tree _ _ _ V) as T.
  destruct op as [d meth|d a m i j|d a|d a| | | |]; cbn [register_step]; try discriminate.
  - destruct (borrow_list _ _ _) as [[t h|]|] eqn:R; try discriminate.
    intro E. injection E as <- <-.
    destruct (tree_borrow _ _ _ _ _ T R) as (-> & U & F).
    split; [eapply extend_ready; eassumption|exact (proj1 (proj2 (proj2 F)))].
  - destruct (r a) as [h|]; [|discriminate].
    destruct (reborrow _ _ _ _ _) as [t|] eqn:R; [|discriminate].
    intro E. injection E as <- <-.
    destruct (reborrow_sound _ _ _ _ _ _ _ T R) as (U & x & q & _ & _ & _ & F & _).
    split; [eapply extend_ready; eassumption|exact (proj1 (proj2 (proj2 F)))].
  - destruct (r a) as [h|]; [|discriminate].
    destruct (resolve _ _) as [[[|] q]|] eqn:R; try discriminate.
    intro E. injection E as <- <-. split; [|auto].
    destruct (resolve_held _ _ _ _ (book_ok _ _ T) R) as (x & X & M & _).
    eapply bind_ready; [exact V|exact X|congruence].
  - destruct (r a) as [h|] eqn:X; [|discriminate].
    destruct (resolve _ _); [|discriminate].
    intro E. injection E as <- <-. split; [now apply move_ready|auto].
Qed.
End Registers.
