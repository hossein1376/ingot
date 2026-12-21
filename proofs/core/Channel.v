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
