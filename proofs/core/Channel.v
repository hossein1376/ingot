(* Sequential nonblocking Chan. Each token names one owned item.
   The caller inventory is unordered. The queue is ordered. *)
From Stdlib Require Import List Permutation Arith Lia.
Import ListNotations.

Definition token := nat.
Record state := State { closed : bool; queue : list token; held : list token }.
Definition inventory s := queue s ++ held s.
Definition valid n s :=
  0 < n /\ length (queue s) <= n /\ NoDup (inventory s).

Inductive event :=
| Sent (x : token) | Full (x : token) | Refused (x : token)
| Got (x : token) | Empty | Drained | Close.

(* rest contains the caller's other tokens. A refusal returns the argument
   in the error, already accounted for by the unchanged inventory. *)
Definition try_send n s x rest :=
  if closed s then (Refused x,s)
  else if length (queue s) <? n
       then (Sent x, State false (queue s ++ [x]) rest)
       else (Full x,s).
Definition try_recv s :=
  match queue s with
  | x::q => (Got x,State (closed s) q (x::held s))
  | [] => (if closed s then Drained else Empty,s)
  end.
Definition close s := (Close,State true (queue s) (held s)).

Inductive step n s : event * state -> Prop :=
| Send x rest : Permutation (held s) (x::rest) -> step n s (try_send n s x rest)
| Receive : step n s (try_recv s)
| Shut : step n s (close s).

Theorem rejected n s x rest :
  (closed s = true -> try_send n s x rest = (Refused x,s)) /\
  (closed s = false -> length (queue s) = n -> try_send n s x rest = (Full x,s)).
Proof.
  unfold try_send. split.
  - intros ->. reflexivity.
  - intros -> ->. now rewrite Nat.ltb_irrefl.
Qed.

Theorem after_close n s x rest :
  let t := snd (close s) in
  queue t = queue s /\ close t = (Close,t) /\
  try_send n t x rest = (Refused x,t) /\
  try_recv t = match queue s with
    | [] => (Drained,t)
    | y::q => (Got y,State true q (y::held s))
    end.
Proof. repeat split. Qed.

Theorem empty_receive s :
  queue s = [] -> try_recv s = (if closed s then Drained else Empty,s).
Proof. intro E. unfold try_recv. now rewrite E. Qed.

Definition sent e := match e with Sent x => [x] | _ => [] end.
Definition received e := match e with Got x => [x] | _ => [] end.

Lemma transfer n s p :
  step n s p -> length (queue s) <= n ->
  let '(e,t) := p in
  length (queue t) <= n /\ Permutation (inventory s) (inventory t) /\
  queue s ++ sent e = received e ++ queue t.
Proof.
  intros H B. destruct H as [x rest Own| |].
  - unfold try_send. destruct (closed s).
    + cbn. rewrite app_nil_r. auto.
    + destruct (length (queue s) <? n) eqn:Room.
      * apply Nat.ltb_lt in Room. cbn. split.
        -- rewrite length_app. cbn. lia.
        -- split; [|reflexivity]. unfold inventory. cbn.
           rewrite <- app_assoc. apply Permutation_app_head. exact Own.
      * cbn. rewrite app_nil_r. auto.
  - destruct s as [c [|x q] h]; cbn in *.
    + destruct c; cbn; auto.
    + rewrite app_nil_r. split; [lia|]. split; [apply Permutation_middle|reflexivity].
  - cbn. rewrite app_nil_r. auto.
Qed.

Inductive trace n : state -> list event -> state -> Prop :=
| Stop s : trace n s [] s
| Next s e t es u : step n s (e,t) -> trace n t es u -> trace n s (e::es) u.

Lemma closed_step n s p :
  step n s p -> closed s = true ->
  closed (snd p) = true /\ sent (fst p) = [].
Proof.
  intros H C. destruct H.
  - unfold try_send. rewrite C. auto.
  - unfold try_recv. rewrite C. destruct (queue s); auto.
  - auto.
Qed.

Theorem closed_trace n s es t :
  trace n s es t -> closed s = true ->
  closed t = true /\ flat_map sent es = [].
Proof.
  intros T. induction T as [s|s e t es u H T IH]; intro C; [auto|].
  destruct (closed_step _ _ _ H C) as [Ct E].
  cbn in E |- *. rewrite E. exact (IH Ct).
Qed.

(* The history equation includes retries only when they succeed. A
   received token can be sent again, but cannot be held twice at once. *)
Theorem conservation n s es t :
  trace n s es t -> valid n s ->
  valid n t /\ Permutation (inventory s) (inventory t) /\
  queue s ++ flat_map sent es = flat_map received es ++ queue t.
Proof.
  intros T. induction T as [s|s e t es u H T IH].
  - intro V. cbn. rewrite app_nil_r. auto.
  - intros [Pos [B U]].
    destruct (transfer _ _ _ H B) as (Bt & P & F).
    destruct (IH (conj Pos (conj Bt (Permutation_NoDup P U)))) as (V & Q & G).
    split; [exact V|]. split; [now transitivity (inventory t)|].
    cbn. rewrite app_assoc, F, <- app_assoc, G, app_assoc. reflexivity.
Qed.

(* Terminal operation. Each callback takes ownership of the head before
   the next callback. Release is the final event and returns no channel. *)
Inductive cleanup := Give (x : token) | Release.
Fixpoint drain q :=
  match q with
  | [] => [Release]
  | x::xs => Give x :: drain xs
  end.
Definition deinit_with s := drain (queue s).

Theorem cleanup_exact n s es t :
  trace n s es t -> valid n s ->
  let xs := queue t in
  deinit_with t = map Give xs ++ [Release] /\
  queue s ++ flat_map sent es = flat_map received es ++ xs /\
  Permutation (inventory s) (xs ++ held t) /\ NoDup (xs ++ held t).
Proof.
  intros T V. destruct (conservation _ _ _ _ T V) as ([_ [_ U]] & P & F).
  cbv zeta. split; [|auto].
  clear. unfold deinit_with. induction (queue t); cbn; congruence.
Qed.

(* Blocking calls on a single worker. Ready and parked senders retain
   their items outside both the FIFO and the caller's available holdings.
   An event records a transfer, never an additional copy of the item. *)
Inductive phase := Ready | Parked.
Record pool := Pool { chan : state; pending : list (token * phase) }.
Definition total p := map fst (pending p) ++ inventory (chan p).
Definition safe n p :=
  0 < n /\ length (queue (chan p)) <= n /\ NoDup (total p).

Inductive action :=
| Begin (x : token) | Wake (x : token) | Park (x : token)
| CancelSend (x : token) | CancelRecv | Attempt (e : event).
Definition observed a := match a with Attempt e => [e] | _ => [] end.
Definition give_back s x := State (closed s) (queue s) (x::held s).

(* Cancellation is sampled before the atomic attempt. A full result
   stays in the pending call. A closed result returns to the caller. *)
Definition retry n s x others (canceled : bool) :=
  if canceled then (CancelSend x, Pool (give_back s x) others)
  else match try_send n (give_back s x) x (held s) with
       | (Full _,_) => (Park x, Pool s ((x,Parked)::others))
       | (e,t) => (Attempt e, Pool t others)
       end.

Inductive advance n : pool -> action * pool -> Prop :=
| Local s ps e t : step n s (e,t) ->
    advance n (Pool s ps) (Attempt e, Pool t ps)
| StartSend c q h ps x rest : Permutation h (x::rest) ->
    advance n (Pool (State c q h) ps) (Begin x, Pool (State c q rest) ((x,Ready)::ps))
| Resume s ps x rest : Permutation ps ((x,Parked)::rest) ->
    advance n (Pool s ps) (Wake x, Pool s ((x,Ready)::rest))
| PollSend s ps x rest canceled : Permutation ps ((x,Ready)::rest) ->
    advance n (Pool s ps) (retry n s x rest canceled)
| StopRecv p : advance n p (CancelRecv,p).

Theorem retry_returns n s x rest :
  retry n s x rest true = (CancelSend x, Pool (give_back s x) rest) /\
  (closed s = true ->
    retry n s x rest false = (Attempt (Refused x), Pool (give_back s x) rest)) /\
  (closed s = false -> length (queue s) = n ->
    retry n s x rest false = (Park x, Pool s ((x,Parked)::rest))).
Proof.
  unfold retry, try_send. cbn [give_back closed queue]. split; [reflexivity|]. split.
  - intros ->. reflexivity.
  - intros -> ->. now rewrite Nat.ltb_irrefl.
Qed.

Lemma return_inventory s ps x :
  Permutation (x :: total (Pool s ps)) (total (Pool (give_back s x) ps)).
Proof.
  unfold total, inventory. cbn.
  rewrite !app_assoc. apply Permutation_middle.
Qed.

Lemma advance_sound n p a :
  advance n p a -> length (queue (chan p)) <= n ->
  let '(k,r) := a in
  length (queue (chan r)) <= n /\ Permutation (total p) (total r) /\
  queue (chan p) ++ flat_map sent (observed k) =
    flat_map received (observed k) ++ queue (chan r).
Proof.
  intros H B. destruct H as [s ps e t U|c q h ps x rest Own|s ps x rest Pick|
    s ps x rest canceled Pick|p].
  - destruct (transfer _ _ _ U B) as (L & P & F).
    cbn. rewrite !app_nil_r. split; [exact L|]. split; [|exact F].
    apply Permutation_app_head. exact P.
  - cbn. rewrite app_nil_r. split; [exact B|]. split; [|reflexivity].
    transitivity (total (Pool (State c q (x::rest)) ps)).
    + apply Permutation_app_head, Permutation_app_head. exact Own.
    + apply Permutation_sym, (return_inventory (State c q rest) ps x).
  - cbn. rewrite app_nil_r. split; [exact B|]. split; [|reflexivity].
    exact (Permutation_app_tail (inventory s) (Permutation_map fst Pick)).
  - assert (P : Permutation (total (Pool s ps)) (x :: total (Pool s rest))).
    { exact (Permutation_app_tail (inventory s) (Permutation_map fst Pick)). }
    assert (R := Permutation_trans P (return_inventory s rest x)).
    unfold retry, try_send. cbn [give_back closed queue].
    destruct canceled; [auto using app_nil_r|].
    destruct (closed s); [auto using app_nil_r|].
    destruct (length (queue s) <? n) eqn:Room.
    + cbn. split; [rewrite length_app; cbn; now apply Nat.ltb_lt in Room; lia|].
      split; [|reflexivity]. transitivity (total (Pool (give_back s x) rest)); [exact R|].
      unfold total, inventory. cbn. rewrite <- app_assoc. reflexivity.
    + cbn. rewrite app_nil_r. auto.
  - cbn. rewrite app_nil_r. auto.
Qed.

Inductive interleave n : pool -> list action -> pool -> Prop :=
| Idle p : interleave n p [] p
| Run p a r acts t : advance n p (a,r) -> interleave n r acts t ->
    interleave n p (a::acts) t.

Theorem blocking_conservation n p acts t :
  interleave n p acts t -> safe n p ->
  safe n t /\ Permutation (total p) (total t) /\
  let es := flat_map observed acts in
  queue (chan p) ++ flat_map sent es = flat_map received es ++ queue (chan t).
Proof.
  intros T. induction T as [p|p a r acts t H T IH].
  - intro V. cbn. rewrite app_nil_r. auto.
  - intros [Pos [B U]].
    destruct (advance_sound _ _ _ H B) as (Br & P & F).
    destruct (IH (conj Pos (conj Br (Permutation_NoDup P U)))) as (V & Q & G).
    split; [exact V|]. split; [now transitivity (total r)|].
    cbn. rewrite !flat_map_app, app_assoc, F, <- app_assoc, G, app_assoc. reflexivity.
Qed.

(* On return the token occurs once across all three inventories, in the
   caller's hands. This also applies to a retry immediately after wake. *)
Corollary returned_once n s ps x rest (canceled : bool) :
  safe n (Pool s ps) -> Permutation ps ((x,Ready)::rest) ->
  canceled = true \/ closed s = true ->
  let r := snd (retry n s x rest canceled) in
  held (chan r) = x::held s /\ queue (chan r) = queue s /\
  count_occ Nat.eq_dec (total r) x = 1.
Proof.
  intros [_ [B U]] Pick StopNow.
  pose proof (advance_sound _ _ _ (PollSend n s ps x rest canceled Pick) B) as A.
  assert (E : retry n s x rest canceled =
    (if canceled then CancelSend x else Attempt (Refused x), Pool (give_back s x) rest)).
  { destruct canceled; [reflexivity|]. apply (proj1 (proj2 (retry_returns n s x rest))).
    intuition discriminate. }
  rewrite E in A |- *. destruct A as [_ [P _]]. split; [reflexivity|].
  split; [reflexivity|]. apply (proj1 (NoDup_count_occ' Nat.eq_dec _) (Permutation_NoDup P U)).
  unfold total, inventory. cbn. apply in_or_app. right. apply in_or_app. now right; left.
Qed.
