(* A callback takes the actual value by move. Its state is ordinary
   data. Its linear outputs travel only through the field report.
   The visit log records events for the proof and confers no rights. *)
From Stdlib Require Import List Sorting.Permutation.
Require Import Machine LinearExit AggregatePlaces AggregateCheck AggregateMemory
  AggregateExit ListBuffer ListGrowth ListPush.
Import ListNotations.
Open Scope nat_scope.

Definition callback (A State : Type) :=
  State -> world -> A -> option (State * field_report).
Definition visits_of (A : Type) := list (A * field_report).

Section Consume.
Context {A State : Type}.
Implicit Types (cb : callback A State) (s : State) (xs : list A) (log : visits_of A).

Definition destroyed_by log := flat_map (fun e => spent_claims (snd e)) log.
Definition transferred_by log := flat_map (fun e => returned_claims (snd e)) log.

(* The tail of es is the part of the buffer yet to visit. A taken
   slot stays empty. No callback is invoked for the spare suffix. *)
Fixpoint drain_slots cb n w s (es : list (option A))
    : option (world * State * visits_of A * list (option A)) :=
  match n with
  | 0 => Some (w,s,[],es)
  | S k =>
      match es with
      | Some x::tail =>
          match cb s w x with
          | Some (next,r) =>
              match drain_slots cb k (field_world r) next tail with
              | Some (t,final,log,out) => Some (t,final,(x,r)::log,None::out)
              | None => None
              end
          | None => None
          end
      | _ => None
      end
  end.

Definition deinit_with cb w s (l : vector A) :=
  match drain_slots cb (used l) w s (entries l) with
  | Some (m,final,log,es) =>
      if forallb vacancy es then
        option_map (fun t => (t,final,log)) (retire_buffer m (storage_ref l))
      else None
  | None => None
  end.

Variable describe : A -> aggregate bundle.

(* Independently check the callback. A normal completion may dispose
   of fields or pass them on. It cannot silently forget a field. *)
Definition handles_item cb :=
  forall s w x, whole (describe x) = true -> valid_aggregate w (describe x) ->
    exists next r, cb s w x = Some (next,r) /\ field_balance w (describe x) r.

Definition field_callback (plan : State -> A -> State * field_program)
    (choices : State -> A -> nat -> exit_kind) : callback A State :=
  fun s w x =>
    let '(next,p) := plan s x in
    option_map (pair next) (run_fields (choices s x) w (describe x) p).

Theorem checked_callback plan choices :
  (forall s x, whole (describe x) = true ->
     check_fields (skeleton (describe x)) (snd (plan s x)) = true) ->
  handles_item (field_callback plan choices).
Proof.
  intros C s w x H V. specialize (C s x H). unfold field_callback.
  destruct (plan s x) as [next p]. cbn [snd] in C.
  destruct (aggregate_sound _ _ _ C V (choices s x)) as (r & Run & B).
  rewrite Run. exists next,r. auto.
Qed.

(* Each event is linked to its real input world and callback state.
   In particular, the next call starts after the previous cleanup. *)
Inductive callback_trace cb : world -> State -> visits_of A -> world -> State -> Prop :=
| visits_done w s : callback_trace cb w s [] w s
| visits_next w s x next r log t final :
    valid_aggregate w (describe x) -> cb s w x = Some (next,r) ->
    field_balance w (describe x) r ->
    callback_trace cb (field_world r) next log t final ->
    callback_trace cb w s ((x,r)::log) t final.

Lemma callback_claims w x r :
  field_balance w (describe x) r ->
  Permutation (inventory_of (describe x)) (spent_claims r ++ returned_claims r).
Proof.
  intro B. pose proof (contents_permutation _ _ (bundles_exact _ _ _ B)) as P.
  now rewrite contents_append in P.
Qed.

Lemma next_items w x xs r :
  valid_claims w (inventory_of (describe x) ++ item_claims describe xs) ->
  field_balance w (describe x) r ->
  valid_claims (field_world r) (item_claims describe xs).
Proof.
  intros V B.
  pose proof (claims_permutation _ _ _ V (Permutation_app_tail _ (callback_claims _ _ _ B))) as H.
  rewrite <- app_assoc in H. destruct (cleanup_partition _ _ _ H) as (t & E & _ & Ready).
  rewrite (cleanup_replay _ _ _ B) in E. injection E as <-.
  exact (proj2 (claims_split _ _ _ Ready)).
Qed.

Theorem drain_slots_sound cb w s xs pad :
  handles_item cb -> Forall (fun x => whole (describe x) = true) xs ->
  valid_claims w (item_claims describe xs) ->
  exists m final log,
    drain_slots cb (length xs) w s (map (@Some A) xs ++ pad) =
      Some (m,final,log,repeat None (length xs) ++ pad) /\
    map fst log = xs /\ callback_trace cb w s log m final.
Proof.
  intros Checked. revert w s. induction xs as [|x xs IH]; intros w s Whole Live.
  - exists w,s,[]. split; [reflexivity|]. split; [reflexivity|constructor].
  - apply Forall_cons_iff in Whole as [H F].
    change (valid_claims w (inventory_of (describe x) ++ item_claims describe xs)) in Live.
    pose proof (proj1 (claims_split _ _ _ Live)) as V.
    destruct (Checked s w x H V) as (next & r & E & B).
    destruct (IH _ next F (next_items _ _ _ _ Live B)) as (t & last & log & Run & Order & Path).
    exists t,last,((x,r)::log). cbn [drain_slots length map fst app repeat].
    rewrite E, Run, Order. split; [reflexivity|]. split; [reflexivity|].
    exact (visits_next _ _ _ _ _ _ _ _ _ V E B Path).
Qed.

Theorem trace_partition cb w s log m final :
  callback_trace cb w s log m final ->
  Permutation (item_claims describe (map fst log)) (destroyed_by log ++ transferred_by log) /\
  cleanup_fields w (destroyed_by log) = Some m.
Proof.
  intro T. induction T as [|w s x next r log t final V Call B Tail [P Run]].
  - split; reflexivity.
  - change (Permutation (inventory_of (describe x) ++ item_claims describe (map fst log))
      ((spent_claims r ++ destroyed_by log) ++ (returned_claims r ++ transferred_by log)) /\
      cleanup_fields w (spent_claims r ++ destroyed_by log) = Some t).
    split.
    + etransitivity; [exact (Permutation_app (callback_claims _ _ _ B) P)|].
      rewrite <- !app_assoc. apply Permutation_app_head, Permutation_app_swap_app.
    + rewrite (cleanup_append _ _ _ _ (cleanup_replay _ _ _ B)). exact Run.
Qed.
End Consume.
