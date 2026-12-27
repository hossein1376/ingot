(* A local stop bit protects one fallible dispatch. Ticket programs are
   interleaved at event boundaries, including between Claim and Store. *)
From Stdlib Require Import List Arith ZArith Lia Permutation Bool.
Require KernelPool ParRange.
Import ListNotations.
Open Scope Z_scope.

Section Protocol.
Context {E : Type}.
Inductive event :=
| Admit (i : Z) | Build (i : Z) | Finish (i : Z) | Skip (i : Z)
| Fail (i : Z) (e : E) | Claim (i : Z) (e : E)
| Store (i : Z) (e : E) | Lose (i : Z) (e : E).
Definition index a :=
  match a with
  | Admit i | Build i | Finish i | Skip i
  | Fail i _ | Claim i _ | Store i _ | Lose i _ => i
  end.

(* Finish consumes the item on either callback exit. Only failure
   attempts the atomic transition. A loser discards its own error. *)
Inductive program (hi : Z) : Z -> list event -> Prop :=
| End : program hi hi []
| Drain i : i < hi -> program hi i [Skip i]
| Continue i tail : i < hi -> program hi (i+1) tail ->
    program hi i (Admit i :: Build i :: Finish i :: tail)
| Winner i e : i < hi ->
    program hi i [Admit i; Build i; Finish i; Fail i e; Claim i e; Store i e]
| Loser i e : i < hi ->
    program hi i [Admit i; Build i; Finish i; Fail i e; Lose i e].

Lemma range hi lo xs : program hi lo xs ->
  forall a, In a xs -> lo <= index a < hi.
Proof.
  intro P. induction P; intros a A; cbn in A; try contradiction;
    repeat destruct A as [<-|A]; cbn; try lia; try contradiction.
  specialize (IHP _ A). lia.
Qed.

Lemma once hi lo xs : program hi lo xs -> NoDup xs.
Proof.
  intro P. induction P; repeat constructor; cbn in *; intuition try congruence;
    match goal with H : In ?a ?tail, T : program _ _ ?tail |- _ =>
      pose proof (range _ _ _ T a H); cbn in *; lia end.
Qed.

Inductive before : event -> event -> Prop :=
| Enter i : before (Admit i) (Build i)
| Returned i : before (Build i) (Finish i)
| Fault i e : before (Finish i) (Fail i e)
| Won i e : before (Fail i e) (Claim i e)
| Write i e : before (Claim i e) (Store i e).

Lemma local_order hi lo xs : program hi lo xs ->
  forall pre suffix a b, before a b -> xs = pre ++ b :: suffix -> In a pre.
Proof.
  intro P. induction P; intros pre suffix u v D Eq; destruct D;
    repeat (destruct pre as [|a pre]; [cbn in Eq; try discriminate;
      injection Eq; intros; subst; cbn; auto 8; fail|cbn in Eq; try discriminate;
      injection Eq as <- Eq]).
  all: cbn; right; right; right; eapply IHP; [constructor|eauto].
Qed.

Lemma handled hi lo xs : program hi lo xs ->
  (forall i, In (Admit i) xs <-> In (Build i) xs) /\
  (forall i, In (Admit i) xs <-> In (Finish i) xs) /\
  (forall i e, In (Store i e) xs <-> In (Claim i e) xs) /\
  (forall i e, In (Claim i e) xs -> In (Fail i e) xs /\ In (Finish i) xs).
Proof.
  intro P. induction P; repeat split; intros; cbn in *; try solve [intuition congruence].
  all: destruct IHP as (A & B & C & D); specialize (A i0); specialize (B i0);
    try specialize (C i0 e); try specialize (D i0 e); intuition congruence.
Qed.

Definition open_event a :=
  match a with Skip _ | Claim _ _ | Lose _ _ => False | _ => True end.
Definition closed_event a :=
  match a with Admit _ | Claim _ _ => False | _ => True end.

Lemma full hi lo xs : program hi lo xs -> Forall open_event xs ->
  (forall i, lo <= i < hi -> In (Finish i) xs) /\
  (forall i e, ~ In (Fail i e) xs).
Proof.
  intro P. induction P; intro F.
  - split; cbn; intros; [lia|tauto].
  - inversion F. contradiction.
  - repeat (apply Forall_cons_iff in F as [_ F]).
    destruct (IHP F) as [A D]. split.
    + intros j J. destruct (Z.eq_dec i j); [subst; cbn; auto|].
      cbn. right. right. right. apply A. lia.
    + intros j e. specialize (D j e). cbn. intuition congruence.
  - rewrite !Forall_cons_iff in F. cbn [open_event] in F. tauto.
  - rewrite !Forall_cons_iff in F. cbn [open_event] in F. tauto.
Qed.

Definition label := (nat * event)%type.
Fixpoint project (id : nat) (xs : list label) :=
  match xs with
  | [] => []
  | (j,a)::tail => if Nat.eqb id j then a::project id tail else project id tail
  end.

Lemma member id a xs : In a (project id xs) <-> In (id,a) xs.
Proof.
  induction xs as [|[j b] xs IH]; cbn; [tauto|].
  destruct (Nat.eqb id j) eqn:H; [apply Nat.eqb_eq in H|apply Nat.eqb_neq in H];
    cbn; rewrite IH; intuition congruence.
Qed.

Lemma cat id xs ys : project id (xs ++ ys) = project id xs ++ project id ys.
Proof.
  induction xs as [|[j b] xs IH]; cbn; [reflexivity|].
  now rewrite IH; destruct (Nat.eqb id j).
Qed.

(* The atomic modification order includes admission reads. Store does
   not test the bit. Authorization to write must follow from local code. *)
Fixpoint ordered (stop : bool) (xs : list label) :=
  match xs with
  | [] => true
  | (_,a)::tail =>
      match a with
      | Admit _ => negb stop && ordered stop tail
      | Skip _ | Lose _ _ => stop && ordered stop tail
      | Claim _ _ => negb stop && ordered true tail
      | _ => ordered stop tail
      end
  end.

Lemma stopped xs : ordered true xs = true -> Forall (fun x => closed_event (snd x)) xs.
Proof.
  induction xs as [|[j a] xs IH]; [constructor|].
  destruct a; cbn; intros; try discriminate; constructor; cbn; auto.
Qed.

Theorem first_claim xs : ordered false xs = true ->
  Forall (fun x => open_event (snd x)) xs \/
  exists pre id i e post, xs = pre ++ (id,Claim i e)::post /\
    Forall (fun x => open_event (snd x)) pre /\
    Forall (fun x => closed_event (snd x)) post.
Proof.
  induction xs as [|[j a] xs IH]; [left; constructor|].
  destruct a; cbn [ordered negb andb]; intro O; try discriminate.
  all: try (right; exists [],j,i,e,xs; split; [reflexivity|split; [constructor|now apply stopped]]).
  all: destruct (IH O) as [A|(pre & id & k & d & post & Eq & A & B)];
    [left; constructor; cbn; auto|right; subst xs].
  all: match goal with |- exists _ _ _ _ _, ?a :: _ = _ /\ _ =>
    exists (a::pre),id,k,d,post; split; [reflexivity|split; [constructor; cbn; auto|exact B]] end.
Qed.

Section Batch.
Context (n g : Z) (h : nat).
Definition jobs := Z.to_nat (ParRange.count n g).
Definition ticket id :=
  program (ParRange.finish n g (Z.of_nat id)) (ParRange.start n g (Z.of_nat id)).

(* A worker advances its own program by one event. The return edge
   requires a terminal program, including for a drained ticket. *)
Inductive run : KernelPool.job -> list label -> Prop :=
| Start : run (KernelPool.publish h) []
| Pool s t xs : run s xs -> KernelPool.step jobs s t ->
    (forall id, In id (KernelPool.completed t) ->
      ~ In id (KernelPool.completed s) -> ticket id (project id xs)) ->
    run t xs
| Act s xs p id a : run s xs -> In (p,id) (KernelPool.running s) ->
    (exists rest, ticket id (project id xs ++ a::rest)) ->
    ordered false (xs ++ [(id,a)]) = true -> run s (xs ++ [(id,a)]).

Theorem invariant s xs : run s xs ->
  KernelPool.reachable h jobs s /\ ordered false xs = true /\
  (forall id, project id xs <> [] -> (id < jobs)%nat /\
      exists rest, ticket id (project id xs ++ rest)) /\
  (forall id, In id (KernelPool.completed s) -> ticket id (project id xs)).
Proof.
  intro R. induction R as [|s t xs R [K [O [P C]]] S D|s xs p id a R [K [O [P C]]] A T B].
  - split; [constructor|]. cbn. intuition congruence.
  - split; [exact (KernelPool.Advance _ _ _ _ K S)|].
    split; [exact O|]. split; [exact P|].
    intros i I. destruct (in_dec Nat.eq_dec i (KernelPool.completed s)); auto.
  - pose proof (KernelPool.issued_once h jobs s id K) as L.
    assert (I : In id (map snd (KernelPool.running s))).
    { apply in_map_iff. exists (p,id). auto. }
    apply (proj1 (count_occ_In Nat.eq_dec _ _)) in I.
    destruct (Nat.ltb id _) eqn:Lt; [apply Nat.ltb_lt in Lt|lia].
    split; [exact K|]. split; [exact B|]. split; intro j; rewrite cat; cbn [project];
      destruct (Nat.eqb j id) eqn:M; try (rewrite app_nil_r; auto).
    + apply Nat.eqb_eq in M. subst j. intro. split; [lia|].
      destruct T as [rest T]. exists rest. now rewrite <- app_assoc.
    + apply Nat.eqb_eq in M. subst j. intro J.
      apply (proj1 (count_occ_In Nat.eq_dec _ _)) in J. lia.
Qed.

Lemma owns s xs id a : run s xs -> In (id,a) xs ->
  ParRange.owns n g (Z.of_nat id) (index a).
Proof.
  intros R I. apply member in I.
  destruct (invariant _ _ R) as [_ [_ [P _]]].
  destruct (P id ltac:(intro Eq; now rewrite Eq in I)) as (J & rest & B).
  split; [unfold jobs in J; lia|]. eapply range; [exact B|]. rewrite in_app_iff. auto.
Qed.

Theorem unique s xs : run s xs -> NoDup xs.
Proof.
  intro R. destruct (invariant _ _ R) as [_ [_ [P _]]].
  assert (U : forall id, NoDup (project id xs)).
  { intro id. destruct (project id xs) eqn:Eq; [constructor|].
    destruct (P id ltac:(rewrite Eq; discriminate)) as [_ [rest T]].
    rewrite <- Eq. exact (NoDup_app_remove_r _ _ (once _ _ _ T)). }
  clear P R. induction xs as [|[id a] xs IH]; constructor.
  - specialize (U id). cbn in U. rewrite Nat.eqb_refl in U.
    inversion U. now rewrite <- member.
  - apply IH. intro j. specialize (U j). cbn in U.
    destruct (Nat.eqb j id); [now inversion U|exact U].
Qed.

Theorem one_owner s xs id j a b :
  0 < n <= ParRange.limit -> g <= ParRange.limit ->
  run s xs -> In (id,a) xs -> In (j,b) xs -> index a = index b -> id = j.
Proof.
  intros N G R A B Eq. pose proof (owns _ _ _ _ R A) as X.
  rewrite Eq in X. apply Nat2Z.inj. exact (ParRange.disjoint _ _ _ _ _ N G X (owns _ _ _ _ R B)).
Qed.

Theorem causality s xs pre id a b post :
  run s xs -> before a b -> xs = pre ++ (id,b) :: post -> In (id,a) pre.
Proof.
  intros R D Eq. destruct (invariant _ _ R) as [_ [_ [P _]]].
  destruct (P id ltac:(rewrite Eq,cat; cbn; rewrite Nat.eqb_refl;
    intro H; apply app_eq_nil in H; intuition discriminate)) as [_ [rest T]].
  apply member. eapply local_order; [exact T|exact D|].
  rewrite Eq,cat,<- app_assoc. cbn. now rewrite Nat.eqb_refl.
Qed.

Lemma completed s xs id a :
  run s xs -> KernelPool.barrier s -> In (id,a) xs -> ticket id (project id xs).
Proof.
  intros R B I. destruct (invariant _ _ R) as [K [_ [P C]]].
  apply member in I. destruct (P id ltac:(intro Eq; now rewrite Eq in I)) as [J _].
  destruct (KernelPool.joined _ _ _ K B) as (r & d & -> & _ & D).
  apply C. cbn. apply (Permutation_in _ (Permutation_sym D)). rewrite in_seq. lia.
Qed.

Theorem finished s xs :
  run s xs -> KernelPool.barrier s ->
  (forall id i, In (id,Admit i) xs <-> In (id,Build i) xs) /\
  (forall id i, In (id,Admit i) xs <-> In (id,Finish i) xs) /\
  (forall id i e, In (id,Store i e) xs <-> In (id,Claim i e) xs) /\
  (forall id i e, In (id,Claim i e) xs -> In (id,Fail i e) xs /\ In (id,Finish i) xs).
Proof.
  intros R B. repeat split; intros; match goal with
    | I : In (?id,?a) xs |- _ =>
      destruct (handled _ _ _ (completed _ _ _ _ R B I)) as (A & D & F & W);
      rewrite <- member in I |- *; firstorder
    end.
Qed.

Definition publication x :=
  match snd (x : label) with Store _ _ => true | _ => false end.
Definition result xs :=
  match find publication xs with Some (_, Store _ e) => Some e | _ => None end.

Lemma retrieve xs :
  (forall id i e, ~ In (id,Store i e) xs) -> result xs = None.
Proof.
  intro N. unfold result. destruct (find _ _) as [[id a]|] eqn:F; [|reflexivity].
  apply find_some in F as [I F]. destruct a; try discriminate. exact (False_rect _ (N _ _ _ I)).
Qed.

Lemma publish xs id i e :
  In (id,Store i e) xs ->
  (forall j k d, In (j,Store k d) xs -> (j,k,d) = (id,i,e)) ->
  result xs = Some e.
Proof.
  intros I U. unfold result. destruct (find _ _) as [[j a]|] eqn:F.
  - apply find_some in F as [J F]. destruct a; try discriminate.
    specialize (U _ _ _ J). congruence.
  - discriminate (find_none _ _ F _ I).
Qed.

(* A join with no claim cannot have skipped an item or lost a race. *)
Theorem success s xs :
  0 <= n <= ParRange.limit -> g <= ParRange.limit ->
  run s xs -> KernelPool.barrier s -> Forall (fun x => open_event (snd x)) xs ->
  result xs = None /\
  (forall i, 0 <= i < n -> exists id, In (id,Finish i) xs) /\
  (forall id i e, ~ In (id,Fail i e) xs).
Proof.
  intros N G R B O. destruct (invariant _ _ R) as [K [_ [_ C]]].
  assert (Q : forall id, Forall open_event (project id xs)).
  { intro id. apply Forall_forall. intros a A.
    exact (proj1 (Forall_forall _ _) O (id,a) (proj1 (member _ _ _) A)). }
  split.
  - apply retrieve. intros id i e I.
    apply (proj1 (proj1 (proj2 (proj2 (finished _ _ R B))) id i e)) in I.
    exact (proj1 (Forall_forall _ _) O _ I).
  - split.
    + intros i I. assert (M : 0 < n <= ParRange.limit) by lia.
      destruct (proj1 (ParRange.after_join _ _ _ _ M G K B) i I)
        as (id & D & [_ J] & _).
      assert (A : In id (KernelPool.completed s)) by (rewrite count_occ_In with (eq_dec:=Nat.eq_dec); lia).
      exists id. apply member. exact (proj1 (full _ _ _ (C _ A) (Q id)) i J).
    + intros id i e I. pose proof (completed _ _ _ _ R B I) as T.
      exact (proj2 (full _ _ _ T (Q id)) i e (proj2 (member _ _ _) I)).
Qed.

(* The claimant may pause while already-admitted calls keep executing.
   At join there is exactly one publication, from that claimant. *)
Theorem outcome s xs :
  0 <= n <= ParRange.limit -> g <= ParRange.limit ->
  run s xs -> KernelPool.barrier s ->
  (result xs = None /\
   (forall i, 0 <= i < n -> exists id, In (id,Finish i) xs) /\
   (forall id i e, ~ In (id,Fail i e) xs)) \/
  exists pre id i e post, xs = pre ++ (id,Claim i e)::post /\
    Forall (fun x => closed_event (snd x)) post /\
    In (id,Fail i e) xs /\ In (id,Store i e) xs /\ result xs = Some e /\
    forall j k d, In (j,Claim k d) xs \/ In (j,Store k d) xs -> (j,k,d) = (id,i,e).
Proof.
  intros N G R B. destruct (invariant _ _ R) as [_ [O _]].
  destruct (first_claim _ O) as [A|(pre & id & i & e & post & Eq & A & D)].
  - left. exact (success _ _ N G R B A).
  - right. exists pre,id,i,e,post. destruct (finished _ _ R B) as (_ & _ & W & F).
    assert (I : In (id,Claim i e) xs) by (rewrite Eq, in_app_iff; right; now left).
    assert (S : In (id,Store i e) xs) by (now apply W).
    assert (U : forall j k d, In (j,Claim k d) xs \/ In (j,Store k d) xs -> (j,k,d) = (id,i,e)).
    { intros j k d. rewrite W. intros H0. assert (H : In (j,Claim k d) xs) by tauto.
      rewrite Eq, in_app_iff in H. destruct H as [L|[M|L]].
      - exact (False_rect _ (proj1 (Forall_forall _ _) A _ L)).
      - congruence.
      - exact (False_rect _ (proj1 (Forall_forall _ _) D _ L)). }
    split; [exact Eq|]. split; [exact D|]. split; [exact (proj1 (F _ _ _ I))|].
    split; [exact S|]. split; [apply (publish _ _ _ _ S); intros; apply U; auto|exact U].
Qed.

Theorem release s xs generation :
  run s xs -> KernelPool.barrier s ->
  KernelPool.live s = [] /\ KernelPool.running s = [] /\
  (forall t, ~KernelPool.step jobs s t) /\
  (forall i, (1 <= i <= h)%nat ->
    KernelPool.seen generation s i = KernelPool.bump generation /\
    KernelPool.seen generation s i <> KernelPool.bump (KernelPool.bump generation)) /\
  run (KernelPool.publish h) [] /\ result [] = None.
Proof.
  intros R B. destruct (invariant _ _ R) as [K _].
  destruct (KernelPool.joined _ _ _ K B) as (r & d & Eq & _).
  split; [now rewrite Eq|]. split; [now rewrite Eq|].
  split; [exact (KernelPool.quiescent _ _ _ K B)|].
  split; [|split; constructor]. intros i I.
  destruct (KernelPool.reuse generation _ _ _ K B i I) as [S [_ M]]. auto.
Qed.
End Batch.
End Protocol.

Module Race.
Import KernelPool.
Open Scope nat_scope.

(* Ticket zero fails first, yet one wins. The loser can finish between
   claim and publication. Ticket two drains without constructing item 2. *)
Definition history : list (@label nat) :=
  [(0,Admit 0);(1,Admit 1);(0,Build 0);(0,Finish 0);(0,Fail 0 40);
   (1,Build 1);(1,Finish 1);(1,Fail 1 41);(1,Claim 1 41);(0,Lose 0 40);
   (1,Store 1 41);(2,Skip 2)].

Ltac tick H edge :=
  let Q := fresh in
  pose proof (Pool _ _ _ _ _ _ H edge ltac:(
    intros id I N; cbn in I,N; first [tauto|
    destruct I as [<-|I]; [vm_compute; constructor; easy|contradiction]])) as Q;
  clear H; rename Q into H.

Ltac emit H id a rest :=
  let Q := fresh in
  pose proof (Act _ _ _ _ _ id id a H ltac:(cbn; auto)
    ltac:(exists rest; vm_compute; constructor; easy) eq_refl) as Q;
  clear H; rename Q into H.

Example competition :
  (exists s, run 3 1 1 s history /\ barrier s) /\
  result history = Some 41 /\ ~ In (2,Build 2) history.
Proof.
  split; [|split; [reflexivity|cbn; intuition congruence]].
  pose proof (@ParTryEach.Start nat 3 1 1) as H.
  tick H (Snapshot (jobs 3 1) [] 1 [] [0] [] [] [] [] 0 1).
  tick H (Take (jobs 3 1) [] [1] 0 [] [] [] [] [] 0 1 ltac:(vm_compute;lia)).
  tick H (Take (jobs 3 1) [] [] 1 [] [(0,0)] [] [] [] 1 1 ltac:(vm_compute;lia)).
  emit H 0 (@Admit nat 0) [@Build nat 0;@Finish nat 0;Fail 0 40;Lose 0 40].
  emit H 1 (@Admit nat 1) [@Build nat 1;@Finish nat 1;Fail 1 41;Claim 1 41;Store 1 41].
  emit H 0 (@Build nat 0) [@Finish nat 0;Fail 0 40;Lose 0 40].
  emit H 0 (@Finish nat 0) [Fail 0 40;Lose 0 40].
  emit H 0 (Fail 0 40) [Lose 0 40].
  emit H 1 (@Build nat 1) [@Finish nat 1;Fail 1 41;Claim 1 41;Store 1 41].
  emit H 1 (@Finish nat 1) [Fail 1 41;Claim 1 41;Store 1 41].
  emit H 1 (Fail 1 41) [Claim 1 41;Store 1 41].
  emit H 1 (Claim 1 41) [Store 1 41].
  emit H 0 (Lose 0 40) (nil : list (@event nat)).
  emit H 1 (Store 1 41) (nil : list (@event nat)).
  tick H (Return (jobs 3 1) [] [] [] 1 1 [(0,0)] [] [] [] 2 1).
  tick H (Return (jobs 3 1) [] [1] [] 0 0 [] [] [] [1] 2 1).
  tick H (Take (jobs 3 1) [] [] 0 [1] [] [] [] [0;1] 2 1 ltac:(vm_compute;lia)).
  pose proof (Act _ _ _ _ _ 0 2 (Skip 2) H ltac:(now left)
    ltac:(exists []; vm_compute; constructor; easy) eq_refl) as D.
  tick D (Return (jobs 3 1) [] [1] [] 0 2 [] [] [] [0;1] 3 1).
  tick D (Stop (jobs 3 1) [] [] 0 [1] [] [] [] [2;0;1] 3 1 ltac:(vm_compute;lia)).
  tick D (Stop (jobs 3 1) [] [] 1 [] [] [0] [] [2;0;1] 4 1 ltac:(vm_compute;lia)).
  tick D (Leave (jobs 3 1) [] [] [] [] 1 [0] [] [2;0;1] 5 0).
  tick D (Leave (jobs 3 1) [] [] [] [] 0 [] [1] [2;0;1] 5 0).
  eexists. split; [exact D|]. split; [now left|reflexivity].
Qed.
End Race.
