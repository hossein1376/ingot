(* A successful permission check and the real bounds check together
   justify the old typed action, including its updated exact widths. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Storage Loans Machine CoreValues AggregatePlaces AggregateMemory
  ListSlots ListLayout ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListBuffer ListTakeSlots ListRemoval ListGuard ListReborrow ListSweep ListHolders ListDemand
  ListRegisters ListSchedule ListActions ListPaths ListFacts ListBindings ListForward
  ViewWorklist ViewSpace ViewInference DynGraph.
Import ListNotations.
Open Scope nat_scope.

Definition source_resolves b (r : bindings) a :=
  exists h m q, r a = Some h /\ resolve b h = Some (m,q) /\
    view_size b r a = slot_count q.

Definition appropriate_fault len b r op i j fault :=
  ~ legal_bounds fault /\
  match op with
  | Element _ _ | StoreAt => fault = ScalarBound i len
  | ReadSlot a | WriteSlot a =>
      source_resolves b r a /\ fault = ScalarBound i (view_size b r a)
  | Subrange _ a _ =>
      source_resolves b r a /\ fault = SliceBound i j (view_size b r a)
  | _ => False
  end.

Section Access.
Context {A : Type} (l : vector A) (b : receiver_state) (r : bindings) (st : view_state).
Hypothesis V : tree_ok l b.
Hypothesis H : describes_views b r st.
Hypothesis C : covered_tree b r.

Lemma actual_width a e :
  available st a = Some e -> source_resolves b r a /\ view_size b r a = span e.
Proof.
  intro E. destruct (available_sound _ _ _ _ _ _ V H C E) as (h & q & F & R & W).
  assert (S : view_size b r a = slot_count q) by (unfold view_size; now rewrite F,R).
  split; [exists h,(permission e),q; auto|congruence].
Qed.

Theorem indexed_trap op t i j fault :
  view_transfer 1 (erase_width st) (instantiate op 0 1) = Some t ->
  indexed_fault (used l) b r op i j = Some fault ->
  appropriate_fault (used l) b r op i j fault.
Proof.
  destruct op; cbn [indexed_fault appropriate_fault instantiate]; try (intros _; discriminate);
    intros P F; apply exact_trap in F as [-> N]; split; [exact N|..].
  all: try assumption; try reflexivity.
  all: cbn [view_transfer] in P; try unfold source_ok in P; rewrite erase_available in P;
    destruct (available st a) as [e|] eqn:E; [split; [exact (proj1 (actual_width _ _ E))|reflexivity]|discriminate].
Qed.

Theorem lift_indexed op t i j :
  view_transfer 1 (erase_width st) (instantiate op 0 1) = Some t ->
  indexed_fault (used l) b r op i j = None ->
  exists u, view_transfer (used l) st (instantiate op i j) = Some u /\ erase_width u = t.
Proof.
  destruct op as [d m|d m|d a m|d a|d a|a|a|];
    cbn [instantiate view_transfer indexed_fault source_ok]; intros P B;
    try unfold source_ok in P |- *;
    try (apply checked_bounds in B; cbn [within] in B).
  - destruct m; cbn [view_transfer method_mode index_ok subscript view_length] in P |- *;
      rewrite erase_share in P; rewrite B;
      destruct (share_allowed _ _); try discriminate;
      injection P as <-; eexists; split; [reflexivity|apply erase_install|reflexivity|apply erase_install].
  - destruct m; cbn [view_transfer method_mode index_ok subscript view_length] in P |- *;
      rewrite erase_share in P; destruct (share_allowed _ _); try discriminate;
      injection P as <-; eexists; split; [reflexivity|apply erase_install|reflexivity|apply erase_install].
  - rewrite erase_available in P. destruct (available _ _) as [e|] eqn:E; [|discriminate].
    rewrite (proj2 (actual_width _ _ E)) in B.
    unfold slice_ok in P |- *. cbn [option_map unit_row permission span erase_width shared_tree] in P.
    rewrite B. destruct (sharedb m || negb (sharedb (permission e))); [|discriminate].
    injection P as <-. eexists. split; [reflexivity|apply erase_install].
  - rewrite erase_available in P. destruct (available _ _) as [e|]; [|discriminate].
    cbn [option_map unit_row permission span erase_width shared_tree] in P.
    destruct (sharedb (permission e)); [|discriminate].
    injection P as <-. eexists. split; [reflexivity|apply erase_install].
  - rewrite erase_available in P. destruct (available _ _) as [e|]; [|discriminate].
    injection P as <-. eexists. split; [reflexivity|apply erase_install].
  - rewrite erase_available in P. destruct (available _ _) as [e|] eqn:E; [|discriminate].
    rewrite (proj2 (actual_width _ _ E)) in B. rewrite B. injection P as <-.
    exists st. split; reflexivity.
  - rewrite erase_available in P. destruct (available _ _) as [e|] eqn:E; [|discriminate].
    rewrite (proj2 (actual_width _ _ E)) in B. rewrite B.
    destruct (permission e) eqn:M; cbn [option_map unit_row permission] in P;
      rewrite M in P; try discriminate.
    injection P as <-. exists st. split; reflexivity.
  - rewrite erase_empty in P. rewrite B. destruct (no_rows st); [|discriminate].
    injection P as <-. exists st. split; reflexivity.
Qed.
End Access.

Theorem checked_indexed {A} {describe : A -> aggregate bundle} (edit : payload_update describe)
    l b r st t op i j w f xs :
  ready l b r -> describes_views b r st -> covered_tree b r -> list_rep describe w f l xs ->
  view_transfer 1 (erase_width st) (instantiate op 0 1) = Some t ->
  indexed_fault (used l) b r op i j = None ->
  exists y c s u, run_action edit l b r (instantiate op i j) = Some (y,c,s) /\
    ready y c s /\ describes_views c s u /\ erase_width u = t /\
    preserves_slots (describe:=describe) w f l xs y /\ (forall h, stale b h -> stale c h).
Proof.
  intros V H C Rep T B. pose proof (valid_tree _ _ _ V) as W.
  destruct (lift_indexed _ _ _ _ W H C _ _ _ _ T B) as (u & F & Eq).
  destruct (transfer_simulates _ _ _ _ W H C _ _ F) as (c & s & P & D).
  destruct (action_sound edit l l _ _ _ _ _ _ _ _ ltac:(repeat split) V Rep P)
    as (Old & y & Run & R & K).
  exists y,c,s,u. auto 8.
Qed.

(* A resolved view always maps into today's live prefix. This also
   covers nested slices, zero-sized elements and moved handles. *)
Theorem dynamic_slot {A} (describe : A -> aggregate bundle) w f l xs b h i m q :
  list_rep describe w f l xs -> tree_ok l b -> resolve b h = Some (m,q) ->
  (0 <= i < Z.of_nat (slot_count q))%Z ->
  let j := first_slot q + Z.to_nat i in
  origin_block q = storage_ref l /\ j < used l /\
  (exists x, nth_error xs j = Some x /\ read_ref b h l i = Some x) /\
  match storage_ref l with
  | Some a => (0 < buffer_address a <= slot_address f a j /\
       slot_address f a j + stride f <= buffer_address a + byte_size f (room_for l) <= Bytes.limit /\
       slot_address f a j mod alignment f = 0)%Z
  | None => stride f = 0%Z
  end.
Proof.
  intros [G Rep [_ [Safe _] _]] V R I j.
  destruct (resolve_held _ _ _ _ (book_ok _ _ V) R) as (x & (_ & N & X & K) & _ & E & _).
  destruct (range_ok _ _ V x X ltac:(congruence)) as [O B]. rewrite E in O,B.
  assert (J : j < used l) by (unfold j; lia). split; [exact O|]. split; [exact J|].
  rewrite (length_exact _ _ _ _ Rep) in J. split.
  - destruct (nth_error xs j) as [a|] eqn:L; [|apply nth_error_None in L; lia].
    exists a. split; [reflexivity|]. unfold read_ref,locate.
    rewrite R,(proj2 (index_inside_spec _ _) I). fold j.
    now rewrite (ListLoans.live_entry _ _ _ _ _ _ Rep L).
  - destruct Rep as [_ Fits _ _ Live]. destruct (storage_ref l) as [a|].
    + exact (slot_in_block _ _ _ _ j G Safe Live ltac:(lia)).
    + unfold buffer_live, byte_size in Live. nia.
Qed.
