(* Right-aligned fields in std/io.ingot. Width can exceed the largest
   permitted slice. A crossing fragment goes to the downstream writer. *)
From Stdlib Require Import List ZArith Lia Bool.
Import ListNotations.
Open Scope Z_scope.

Definition grow cap need :=
  let doubled := if cap <? 2^61 then cap*2 else 2^62 in
  Z.max 16384 (Z.max need doubled).

Theorem growth cap need :
  256 <= cap < need -> need <= 2^62 ->
  need <= grow cap need <= 2^62 /\ 16384 <= grow cap need /\
  (cap < 2^61 -> cap*2 < 2^63).
Proof. unfold grow. intros. destruct (Z.ltb_spec cap (2^61)); lia. Qed.

Theorem append_bounds used remaining len :
  0 <= used -> 0 <= len < remaining -> used + remaining < 2^63 ->
  0 <= used + len < 2^63 /\ 0 < remaining - len /\
  (used + len) + (remaining - len) = used + remaining.
Proof. lia. Qed.

(* The cost classifier exempts widths through 257. Only fragments
   strictly below the remaining width take the append branch. *)
Theorem inline_bound used remaining len :
  used + remaining <= 257 -> len < remaining -> used + len <= 256.
Proof. lia. Qed.

(* A mapping is identified by its strictly increasing capacity within
   this field. The inline area never receives a mapping token. *)
Definition held cap := if cap =? 256 then [] else [cap].
Inductive event :=
| Acquire (cap : Z)
| Copy (src dst len : Z)
| Release (cap : Z)
| Append (cap offset len : Z)
| Drain (cap len : Z)
| Fail.

Definition release cap (rest : list event) :=
  if cap =? 256 then rest else Release cap :: rest.

(* A drain models one complete write_all call. It may park while
   borrowing these bytes. Error or cancellation can follow a visible
   partial write, so cleanup must never repeat the call. *)
Definition drain cap used (ok : bool) :=
  if 0 <? used then
    Drain cap used :: (if ok then release cap [] else Fail :: release cap [])
  else [].

(* Project onto temporary-storage events. Each fragment supplies the
   result of a VM request, if needed. pad_ok also covers early abort.
   At the threshold, further streaming cannot touch prefix storage. *)
Fixpoint run (pad_ok drain_ok : bool) cap used remaining (xs : list (Z * bool)) :=
  match xs with
  | [] => if pad_ok then drain cap used drain_ok else Fail :: release cap []
  | (len,ok)::rest =>
    if len <? remaining then
      let need := used + len in
      let more := fun c => Append c used len ::
        run pad_ok drain_ok c need (remaining-len) rest in
      if need <=? cap then more cap else
      if (need <=? 2^62) && ok then
        let next := grow cap need in
        Acquire next :: Copy cap next used :: release cap (more next)
      else Fail :: release cap []
    else drain cap used drain_ok
  end.

Theorem crossing pad ok c u r n success xs :
  r <= n -> run pad ok c u r ((n,success)::xs) = drain c u ok.
Proof. intro H. cbn [run]. destruct (Z.ltb_spec n r); [lia|reflexivity]. Qed.

(* Live mappings are held in acquisition order. The initialized byte
   count survives copying and advances only by bounded appends. *)
Inductive safe : list Z -> Z -> list event -> Prop :=
| Done u : safe [] u []
| Failed live u : safe live u (Fail :: map Release live)
| Reserve live u c t :
    256 < c <= 2^62 -> (forall old, In old live -> old < c) ->
    safe (live ++ [c]) u t -> safe live u (Acquire c :: t)
| Move c d u t :
    0 <= u <= c -> c < d -> safe (held c ++ [d]) u t ->
    safe (held c ++ [d]) u (Copy c d u :: t)
| Free live c u t :
    safe live u t -> safe (c :: live) u (Release c :: t)
| Store c u n t :
    0 <= u -> 0 <= n -> u+n <= c -> safe (held c) (u+n) t ->
    safe (held c) u (Append c u n :: t)
| Send c u t :
    0 <= u <= c -> safe (held c) u t ->
    (t = map Release (held c) \/ t = Fail :: map Release (held c)) ->
    safe (held c) u (Drain c u :: t).

Lemma cleanup c u : safe (held c) u (Fail :: release c []).
Proof. unfold held, release. destruct (c =? 256); apply Failed. Qed.

(* A drain with no pending bytes skips even the release. Every
   successful growth appends a nonempty prefix before the next call. *)
Lemma flush c u ok :
  0 <= u <= c -> (u = 0 -> c = 256) -> safe (held c) u (drain c u ok).
Proof.
  intros B Empty. unfold drain. destruct (Z.ltb_spec 0 u).
  2: { rewrite Empty by lia. apply Done. }
  apply Send; [exact B| |].
  - destruct ok; [|apply cleanup]. unfold held, release.
    destruct (c =? 256); repeat constructor.
  - unfold held, release. destruct ok, (c =? 256); cbn; auto.
Qed.

Lemma pending pad ok xs :
  Forall (fun p => 0 <= fst p) xs ->
  forall c u r, 256 <= c <= 2^62 -> 0 <= u <= c ->
  (u = 0 -> c = 256) -> 0 <= r -> u + r < 2^63 ->
  safe (held c) u (run pad ok c u r xs).
Proof.
  intro H. induction H as [|[n success] xs N H IH]; intros c u r C U Empty R W; cbn [run].
  - destruct pad; [now apply flush|apply cleanup].
  - cbn in N. destruct (Z.ltb_spec n r); [|now apply flush].
    pose proof (append_bounds u r n ltac:(lia) ltac:(lia) W).
    destruct (Z.leb_spec (u+n) c).
    + apply Store; try lia. apply IH; lia.
    + destruct (Z.leb_spec (u+n) (2^62)); [destruct success|]; try apply cleanup.
      pose proof (growth c (u+n) ltac:(lia) ltac:(lia)) as [G _].
      set (d := grow c (u+n)) in *. apply Reserve; [lia| |].
      * unfold held. destruct (c =? 256); cbn; intros; intuition lia.
      * apply Move; [lia|lia|].
        assert (E : held d = [d]).
        { unfold held. destruct (Z.eqb_spec d 256); [lia|reflexivity]. }
        assert (A : safe (held d) u (Append d u n :: run pad ok d (u+n) (r-n) xs)).
        { apply Store; try lia. apply IH; lia. }
        rewrite E in A. unfold held, release. destruct (c =? 256); cbn [app]; [|apply Free]; exact A.
Qed.

Theorem storage width pad ok xs :
  0 <= width < 2^63 -> Forall (fun p => 0 <= fst p) xs ->
  safe [] 0 (run pad ok 256 0 width xs).
Proof. intros W X. apply (pending pad ok xs X 256); lia. Qed.

Definition acquired := flat_map (fun e => match e with Acquire c => [c] | _ => [] end).
Definition released := flat_map (fun e => match e with Release c => [c] | _ => [] end).

(* Every successful reservation is returned in order with its exact
   original extent. A failed request transfers no token. *)
Theorem balanced live u t :
  safe live u t -> live ++ acquired t = released t.
Proof.
  unfold acquired, released. intro S. induction S; cbn; auto.
  - induction live; cbn; [reflexivity|now rewrite <- IHlive].
  - rewrite <- IHS, <- app_assoc. reflexivity.
  - now rewrite IHS.
Qed.

Theorem no_retry live u t :
  safe live u t -> forall before after,
  t = before ++ Fail :: after -> Forall (fun e => exists c, e = Release c) after.
Proof.
  intro S. induction S; intros [|a before] after E; cbn in E; try discriminate;
    inversion E; subst; try eapply IHS; eauto.
  - apply Forall_forall. intros e I. apply in_map_iff in I as [c [<- _]]. eauto.
  - exfalso. injection E as T.
    assert (In Fail (map Release live)) as I.
    { rewrite T. apply in_or_app. right. now left. }
    apply in_map_iff in I as [? [E' _]]. discriminate.
Qed.
