(* The permission check sees a fixed list header and no payloads.
   The evaluator must actually read or update a live typed slot. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListGuard ListLoans ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule.
Import ListNotations.
Open Scope nat_scope.

Definition same_header {A} (l y : vector A) :=
  storage_ref l = storage_ref y /\ used l = used y /\ room_for l = room_for y.

Definition check_access b (r : bindings) len op :=
  match op with
  | ReadView a i =>
      match r a with
      | Some h => match locate b h i with Some _ => true | None => false end
      | None => false
      end
  | WriteView a i =>
      match r a with
      | Some h => match locate b h i with Some (Exclusive,_) => true | _ => false end
      | None => false
      end
  | WriteOwner i => idle_receiver b && index_inside i len
  | PassView => true
  | _ => false
  end.

Section Actions.
Context {A : Type} {describe : A -> aggregate bundle}.
Implicit Types (l y z : vector A) (edit : payload_update describe) (r : bindings).

Definition use_slots edit y b r op :=
  match op with
  | ReadView a i =>
      match r a with
      | Some h => match read_ref b h y i with Some _ => Some y | None => None end
      | None => None
      end
  | WriteView a i =>
      match r a with Some h => write_ref b h y i edit | None => None end
  | WriteOwner i => owner_write b y i edit
  | PassView => Some y
  | _ => None
  end.

Lemma tree_locate l b h i m j :
  tree_ok l b -> locate b h i = Some (m,j) -> j < used l.
Proof.
  intros [S W] H. apply locate_spec in H as (q & R & I & ->).
  destruct (resolve_held _ _ _ _ S R) as (x & (_ & N & X & K) & _ & <- & _).
  destruct (W _ X ltac:(congruence)). lia.
Qed.

Definition preserves_slots w f y xs z :=
  same_header y z /\ exists ys, list_rep describe w f z ys /\
                                 item_claims describe ys = item_claims describe xs.

Lemma access_sound edit y b r op w f xs :
  ready y b r -> list_rep describe w f y xs -> check_access b r (used y) op = true ->
  exists z, use_slots edit y b r op = Some z /\ preserves_slots w f y xs z.
Proof.
  intros V Rep. pose proof (valid_tree _ _ _ V) as T.
  assert (Same : preserves_slots w f y xs y).
  { split; [repeat split|exists xs; auto]. }
  assert (Write : forall j, j < used y -> preserves_slots w f y xs (update_slot y j edit)).
  { intros j J. split; [repeat split|]. eexists. exact (update_rep _ _ _ _ j edit Rep J). }
  destruct op as [| | | |a i|a i|i|]; cbn [use_slots check_access]; try discriminate.
  - destruct (r a) as [h|]; [|discriminate]. unfold read_ref.
    destruct (locate _ _ _) as [[m j]|] eqn:L; [|discriminate]. intros _.
    pose proof (tree_locate _ _ _ _ _ _ T L) as J.
    pose proof (array_rep _ _ _ _ _ Rep) as W. rewrite (length_exact _ _ _ _ W) in J.
    destruct (nth_error xs j) as [x|] eqn:E.
    + rewrite (ListLoans.live_entry _ _ _ _ _ _ W E). eauto.
    + apply nth_error_None in E. lia.
  - destruct (r a) as [h|]; [|discriminate]. unfold write_ref.
    destruct (locate _ _ _) as [[[|] j]|] eqn:L; try discriminate.
    intros _. eexists. split; [reflexivity|apply Write; exact (tree_locate _ _ _ _ _ _ T L)].
  - rewrite andb_true_iff. intros [I J]. unfold owner_write,with_owner. rewrite I,J.
    eexists. split; [reflexivity|]. apply Write. apply index_inside_spec in J. lia.
  - eauto.
Qed.

Definition check_action l b r op :=
  match target op with
  | Some _ => register_step l b r op
  | None => if check_access b r (used l) op then Some (b,r) else None
  end.

Definition run_action edit y b r op :=
  match target op with
  | Some _ => option_map (fun t => (y,fst t,snd t)) (register_step y b r op)
  | None => option_map (fun z => (z,b,r)) (use_slots edit y b r op)
  end.

Lemma check_header l y b r op :
  same_header l y -> check_action l b r op = check_action y b r op.
Proof.
  destruct l as [a n k es],y as [d m g fs]. unfold same_header. cbn.
  intros (-> & -> & ->). destruct op; reflexivity.
Qed.

Lemma ready_header l y b r : same_header l y -> ready l b r -> ready y b r.
Proof.
  destruct l as [a n k es],y as [d m g fs]. unfold same_header. cbn.
  intros (-> & -> & ->) [[B W] Tr U]. constructor; [now constructor|exact Tr|exact U].
Qed.

Theorem action_sound edit l y b r op c s w f xs :
  same_header l y -> ready y b r -> list_rep describe w f y xs ->
  check_action l b r op = Some (c,s) ->
  (forall h, stale b h -> stale c h) /\
  exists z, run_action edit y b r op = Some (z,c,s) /\ ready z c s /\ preserves_slots w f y xs z.
Proof.
  intros Eq V Rep. rewrite (check_header _ _ _ _ _ Eq).
  unfold check_action,run_action. destruct (target op).
  - intro E. destruct (register_sound _ _ _ _ _ _ V E) as [T Frame].
    split; [exact Frame|]. rewrite E. exists y. split; [reflexivity|].
    split; [exact T|]. split; [repeat split|exists xs; auto].
  - destruct (check_access _ _ _ _) eqn:C; [|discriminate].
    intro E. injection E as <- <-. split; [auto|].
    destruct (access_sound edit _ _ _ _ _ _ _ V Rep C) as (z & Run & P).
    rewrite Run. exists z. split; [reflexivity|].
    split; [exact (ready_header _ _ _ _ (proj1 P) V)|exact P].
Qed.
End Actions.
