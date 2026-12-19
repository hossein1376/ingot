(* Executable push_or_return and the representation invariant. The
   resource projection lets a value have arbitrary additional data. *)
From Stdlib Require Import List Bool ZArith Lia Sorting.Permutation.
Require Import ReadAt Bytes Storage Loans Mutation Machine Frames LinearExit
  Receipts Creation Funding Isolation CallInputs CallFrames
  LoanContracts LoanBodies LoanParents AggregatePlaces AggregateMemory AggregateExit
  ListSlots ListLayout ListBuffer ListGrowth.
Import ListNotations.
Open Scope nat_scope.

Record push_result (A : Type) := PushResult {
  push_world : world;
  push_list : vector A;
  retired_buffers : list alloc_id;
  alloc_fail : option (alloc_error * A)
}.
Arguments PushResult {A}.
Arguments push_world {A}.
Arguments push_list {A}.
Arguments retired_buffers {A}.
Arguments alloc_fail {A}.

Section Push.
Context {A : Type}.
Implicit Types (l : vector A) (xs : list A) (x : A) (r : push_result A).

Definition push_or_return offer w f l x :=
  match make_room offer w f l with
  | Some (NoRoom e) => Some (PushResult w l [] (Some (e,x)))
  | Some (ReadyRoom t y spent) =>
      match store_last (used y) (entries y) x with
      | Some es => Some (PushResult t (Vector (storage_ref y) (S (used y)) (room_for y) es)
                                    spent None)
      | None => None
      end
  | None => None
  end.

Definition kept_items xs x r :=
  match alloc_fail r with None => xs ++ [x] | Some _ => xs end.
Definition returned_items r :=
  match alloc_fail r with None => [] | Some (_,y) => [y] end.
Definition all_items xs x r := kept_items xs x r ++ returned_items r.

Definition outcome_spec offer w f l x r :=
  match alloc_fail r with
  | None => next_capacity f (used l) (room_for l) = Some (room_for (push_list r))
  | Some (e,y) => growth_error offer w f l e /\ y = x /\
      push_world r = w /\ push_list r = l /\ retired_buffers r = []
  end.

Lemma append_represents w f l xs x :
  represents w f l xs -> length xs < room_for l ->
  exists es, store_last (used l) (entries l) x = Some es /\
    represents w f (Vector (storage_ref l) (S (used l)) (room_for l) es) (xs ++ [x]).
Proof.
  intros [L N B E V] C. rewrite E,L, (store_last_exact _ _ x C).
  eexists. split; [reflexivity|]. constructor; cbn [used room_for entries storage_ref];
    try assumption; try reflexivity; rewrite length_app; cbn; lia.
Qed.

Theorem push_sequence offer w f l xs x :
  good_layout f -> safe w -> represents w f l xs ->
  exists r, push_or_return offer w f l x = Some r /\ outcome_spec offer w f l x r /\
    represents (push_world r) f (push_list r) (kept_items xs x r) /\
    all_items xs x r = xs ++ [x] /\
    block_change w (storage_ref l) (push_world r) (storage_ref (push_list r)) (retired_buffers r).
Proof.
  intros G S V. destruct (make_room_sound offer _ _ _ _ G S V)
    as ([t y spent|e] & Run & Post); unfold push_or_return; rewrite Run.
  - destruct Post as [R [L [Next Bill]]].
    destruct (append_represents _ _ _ _ x R L) as (es & Store & Good).
    rewrite Store. eexists. split; [reflexivity|]. split; [exact Next|].
    split; [exact Good|]. split; [apply app_nil_r|exact Bill].
  - eexists. split; [reflexivity|]. split.
    + cbn [outcome_spec alloc_fail push_world push_list retired_buffers]. auto.
    + split; [exact V|]. split; [reflexivity|apply same_buffer].
Qed.

(* describe is fixed by the representation of T. Each live element
   contributes exactly the obligations of its complete aggregate. *)
Variable describe : A -> aggregate bundle.

Definition item_claims xs := flat_map (fun x => inventory_of (describe x)) xs.
Definition separate_buffer p cs :=
  forall k, In k (origins_of cs) -> ~ In k (buffer_ids p).
Record items_ready w p xs : Prop := {
  items_whole : Forall (fun x => whole (describe x) = true) xs;
  items_live : valid_claims w (item_claims xs);
  buffer_separate : separate_buffer p (item_claims xs)
}.

Record list_rep w f l xs : Prop := {
  layout_ok : good_layout f;
  array_rep : represents w f l xs;
  stored_items : items_ready w (storage_ref l) xs
}.

(* The argument is checked jointly with the old contents. Independent
   validity alone would allow the same owner on both sides. *)
Definition push_input w f l xs x :=
  good_layout f /\ represents w f l xs /\ items_ready w (storage_ref l) (xs ++ [x]).

Lemma items_split w p xs ys :
  items_ready w p (xs ++ ys) -> items_ready w p xs /\ items_ready w p ys.
Proof.
  intros [F V D]. apply Forall_app in F as [L R].
  unfold item_claims in V. rewrite flat_map_app in V.
  destruct (claims_split _ _ _ V) as [U W].
  unfold separate_buffer, origins_of, item_claims in D. rewrite flat_map_app, map_app in D.
  split; constructor; try assumption; intros k K; apply D; apply in_app_iff; auto.
Qed.

Lemma claim_older w c : live_claim w c -> origin_of c < fresh w.
Proof.
  destruct c; [apply packet_older|apply current_older].
Qed.

Lemma move_storage w p t q spent xs :
  items_ready w p xs -> block_change w p t q spent ->
  items_ready t q xs /\
  forall c, In c (item_claims xs) -> slots t (origin_of c) = slots w (origin_of c).
Proof.
  intros [F [S [N L]] D] [Bill Names Frame].
  pose proof (steps_safe _ _ S (legal _ _ _ _ _ Bill)) as T.
  rewrite Forall_forall in L.
  assert (K : forall c, In c (item_claims xs) -> slots t (origin_of c) = slots w (origin_of c)).
  { intros c I. apply Frame; [exact (claim_older _ _ (L _ I))|].
    apply D. now apply in_map. }
  split; [|exact K]. constructor; [exact F| |].
  - split; [exact T|]. split; [exact N|]. rewrite Forall_forall. intros c I.
    exact (live_elsewhere _ _ _ T (K _ I) (L _ I)).
  - destruct Names as [[<- _]|[New _]]; [exact D|].
    intros j J. unfold origins_of in J. apply in_map_iff in J as (c & <- & I).
    rewrite New. intros [E|[]]. pose proof (claim_older _ _ (L _ I)). lia.
Qed.

Record push_post offer w f l xs x r : Prop := {
  push_outcome : outcome_spec offer w f l x r;
  final_list : list_rep (push_world r) f (push_list r) (kept_items xs x r);
  ordered_items : all_items xs x r = xs ++ [x];
  exit_inventory : items_ready (push_world r) (storage_ref (push_list r)) (all_items xs x r);
  buffer_effect : block_change w (storage_ref l) (push_world r)
    (storage_ref (push_list r)) (retired_buffers r);
  preserved_slots : forall c, In c (item_claims (xs ++ [x])) ->
    slots (push_world r) (origin_of c) = slots w (origin_of c)
}.

Theorem push_or_return_sound offer w f l xs x :
  push_input w f l xs x -> exists r,
    push_or_return offer w f l x = Some r /\ push_post offer w f l xs x r.
Proof.
  intros [G [V I]]. pose proof (proj1 (items_live _ _ _ I)) as S.
  destruct (push_sequence offer _ _ _ _ x G S V) as (r & Run & O & Y & Order & Bill).
  destruct (move_storage _ _ _ _ _ _ I Bill) as [Final Frame].
  rewrite <- Order in Final.
  exists r. split; [exact Run|]. constructor; try assumption.
  constructor; [exact G|exact Y|exact (proj1 (items_split _ _ _ _ Final))].
Qed.
End Push.

(* Refusal is determined before the first move or store. No valid
   proposal may silently lose the item or turn a store into failure. *)
Theorem refusal_exact {A} offer w f (l : vector A) x e :
  good_layout f ->
  (push_or_return offer w f l x = Some (PushResult w l [] (Some (e,x))) <->
   growth_error offer w f l e).
Proof.
  intros [Stride _]. unfold push_or_return, make_room, growth_error.
  destruct (next_capacity _ _ _) as [next|] eqn:C.
  2: { destruct e; split; try reflexivity; try discriminate. intros (? & H & _). discriminate. }
  assert (Bound : room_for l <= next).
  { unfold next_capacity in C. destruct (_ <? _) in C; [now injection C as <-|].
    destruct (Z.of_nat _ <=? _)%Z in C; [|discriminate]. injection C as <-.
    pose proof (target_bounds (room_for l)). lia. }
  destruct (room_for l =? next) eqn:B.
  - destruct (store_last _ _ _); destruct e; split; try discriminate;
      intros (? & H & N & _); injection H as <-; apply Nat.eqb_eq in B; lia.
  - apply Nat.eqb_neq in B. destruct (stride f =? 0)%Z eqn:Z.
    + destruct (store_last _ _ _); destruct e; split; try discriminate;
        intros (? & _ & _ & N & _); apply Z.eqb_eq in Z; lia.
    + apply Z.eqb_neq in Z. destruct (in_place offer w f l next) eqn:R.
      * destruct (storage_ref l); cbn; try destruct (store_last _ _ _); destruct e; split;
          try discriminate; intros (? & H & _ & _ & K & _); injection H as <-; congruence.
      * destruct (placement offer w f next) as [a|] eqn:P.
        -- unfold relocate. destruct (move_slots _ _ _) as [[old dst]|];
             try destruct (forallb _ _); try destruct (retire_buffer _ _);
             try destruct (store_last _ _ _); destruct e; split;
             try discriminate; intros (? & H & _ & _ & _ & K); injection H as <-; congruence.
        -- destruct e; split; try reflexivity; try discriminate.
           intros _. exists next. repeat split; auto; lia.
Qed.
