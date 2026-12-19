(* Operations on joined states. Close and Destroy are explicit Core lifetime
   operations. Both resolve the concrete tag through a register. *)
From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Storage Loans Machine Frames CoreValues Checker JoinFacts JoinEffects.
Import ListNotations.
Open Scope nat_scope.

Inductive command :=
| Plain (i : instruction)
| Close (x : local)
| EndScope (owner : local)
| Destroy (x : local).

Definition override (G : summary) x ts : summary :=
  fun y => if Nat.eq_dec y x then ts else G y.

Definition allowed ts test := all_init ts && forallb test ts.
Definition number_only f := match f with Integer => true | _ => false end.
Definition can_move f :=
  match f with
  | Integer => true
  | Points _ p _ s => readable p s
  | Unavailable => false
  end.
Definition can_copy f :=
  match f with
  | Integer => true
  | Points _ p _ _ => sharedb (kind p)
  | Unavailable => false
  end.
Definition on_ref (test : chain -> chain -> bool) f :=
  match f with Points _ p _ s => test p s | _ => false end.
Definition can_store p s := current p s && negb (sharedb (kind p)).
Definition can_borrow m p s := current p s && (sharedb m || negb (sharedb (kind p))).
Definition can_close p s := current p s && match p with [] => false | _ => true end.
Definition is_owner (p s : chain) := match p with [] => true | _ => false end.
Definition can_free (p s : chain) :=
  match p, s with [], [] => true | _, _ => false end.
Definition borrowed m f :=
  match f with
  | Points i _ n s => let q := (n,m)::s in Points i q (S n) q
  | _ => Unavailable
  end.

Definition transfer (G : summary) c : option summary :=
  let bind d ts := if all_moved (G d) then Some (override G d ts) else None in
  match c with
  | Plain (Literal d z) =>
      if (-(2^63) <=? z)%Z && (z <? 2^63)%Z then bind d [Integer] else None
  | Plain (Move d (Local x)) =>
      if allowed (G x) can_move && all_moved (G d)
      then Some (override (override G x [Unavailable]) d (G x)) else None
  | Plain (Copy d (Local x)) =>
      if allowed (G x) can_copy then bind d (G x) else None
  | Plain (Copy d (Through x)) =>
      if allowed (G x) (on_ref readable) then bind d [Integer] else None
  | Plain (Borrow d m (Through x)) =>
      if allowed (G x) (on_ref (can_borrow m)) && all_moved (G d)
      then Some (override (update_all G (Extend m) (G x)) d (map (borrowed m) (G x)))
      else None
  | Plain (Assign (Through y) x) =>
      if allowed (G y) (on_ref can_store) && allowed (G x) number_only
      then Some G else None
  | Close x =>
      if allowed (G x) (on_ref can_close)
      then Some (update_all G Pop (G x)) else None
  | EndScope x =>
      if allowed (G x) (on_ref is_owner)
      then Some (update_all G Reset (G x)) else None
  | Destroy x =>
      if allowed (G x) (on_ref can_free)
      then Some (update_all G Dispose (G x)) else None
  | _ => None
  end.

Definition run_command w (r : registers) c :=
  let act x op :=
    match r x with
    | Some (Handle k a u) => option_map (fun t => (t,r)) (perform w k u (op a))
    | _ => None
    end in
  match c with
  | Plain i => eval_op w r i
  | Close x => act x (fun _ => EndLoan)
  | EndScope x =>
      match r x with
      | Some (Handle k _ _) => option_map (fun t => (t,r)) (drain w k)
      | _ => None
      end
  | Destroy x => act x Free
  end.

Lemma change_local D G w r x ts v :
  models D G w r -> covered D w ts v ->
  models D (override G x ts) w (set_local r x v).
Proof.
  intros [S A] V. split; [exact S|]. intro y. unfold override, set_local.
  destruct (Nat.eq_dec y x); auto.
Qed.

Lemma get_case D G w r x test :
  models D G w r -> allowed (G x) test = true ->
  exists f, In f (G x) /\ realizes D w f (r x) /\ test f = true.
Proof.
  intros [_ A] H. unfold allowed in H. rewrite andb_true_iff, forallb_forall in H.
  destruct (A x) as (f & I & V). exists f. split; [exact I|]. split; [exact V|exact (proj2 H _ I)].
Qed.

Lemma number_case D G w r x :
  models D G w r -> allowed (G x) number_only = true ->
  exists z, r x = Some (Number z) /\ i64 z.
Proof.
  intros M T. destruct (get_case _ _ _ _ _ _ M T) as ([| |i p n s] & _ & R & C);
    try discriminate. exact R.
Qed.
Lemma ref_case D G w r x test :
  models D G w r -> allowed (G x) (on_ref test) = true ->
  exists i p n s, In (Points i p n s) (G x) /\
    r x = Some (Handle (slot D i) (addr D i) (key p)) /\
    tail_of p s /\ frame w (slot D i) (addr D i) n s /\ test p s = true.
Proof.
  intros M T. destruct (get_case _ _ _ _ _ _ M T) as ([| |i p n s] & X & R & C);
    try discriminate. exists i,p,n,s. cbn [realizes] in R. tauto.
Qed.

Lemma bound_value D G w r x :
  models D G w r -> all_init (G x) = true -> exists v, r x = Some v.
Proof.
  intros [_ A] H. destruct (A x) as (f & I & R). pose proof (init_present _ _ H I).
  destruct f; [discriminate|destruct R as (z & V & _); eauto|exact (ex_intro _ _ (proj1 R))].
Qed.

Theorem transfer_sound D G w r c H :
  models D G w r -> transfer G c = Some H ->
  exists t v, run_command w r c = Some (t,v) /\ steps w t /\ models D H t v.
Proof.
  intros M E.
  destruct c as [[d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x]|x|x|x];
    cbn [transfer] in E; try discriminate; cbn [run_command eval_op].
  - destruct (_ && _) eqn:B; [|discriminate]. destruct (all_moved _); [|discriminate].
    injection E as <-. rewrite andb_true_iff, Z.leb_le, Z.ltb_lt in B.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    apply change_local; [exact M|]. exists Integer. split; [now left|]. now exists z.
  - destruct (_ && _) eqn:B; [|discriminate]. injection E as <-.
    apply andb_true_iff in B as [A _]. unfold allowed in A. apply andb_true_iff in A as [I _].
    destruct (bound_value _ _ _ _ _ M I) as [v V]. rewrite V.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    apply change_local; [apply change_local; [exact M|]|].
    + exists Unavailable. split; [now left|exact Logic.I].
    + rewrite <- V. exact (proj2 M x).
  - destruct (allowed _ _) eqn:B; [|discriminate]. destruct (all_moved _); [|discriminate].
    injection E as <-. unfold allowed in B. apply andb_true_iff in B as [I _].
    destruct (bound_value _ _ _ _ _ M I) as [v V]. rewrite V.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    apply change_local; [exact M|]. rewrite <- V. exact (proj2 M x).
  - destruct (allowed _ _) eqn:B; [|discriminate]. destruct (all_moved _); [|discriminate].
    injection E as <-. destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & R).
    assert (U : usable p s).
    { unfold readable in R. apply orb_true_iff in R as [R|R].
      - left. now apply current_eq.
      - right. split; [destruct (kind p); [reflexivity|discriminate]|exact T]. }
    destruct (frame_read _ _ _ _ _ _ F U) as (z & A & Z). rewrite V, A.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    apply change_local; [exact M|]. exists Integer. split; [now left|]. now exists z.
  - destruct (_ && _) eqn:B; [|discriminate]. injection E as <-.
    apply andb_true_iff in B as [B _].
    destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & C).
    unfold can_borrow in C. apply andb_true_iff in C as [P N]. apply current_eq in P. subst p.
    assert (Mode : m = Exclusive -> kind s = Exclusive).
    { intros ->. destruct (kind s); [discriminate|reflexivity]. }
    destruct (frame_lend _ _ _ _ _ _ F Mode) as (t & L & A & Q).
    rewrite V, L. eexists. eexists. split; [reflexivity|]. split; [exact Q|].
    apply change_local.
    + exact (update_sound _ _ _ _ _ _ _ _ M (frame_safe _ _ _ _ _ A) X
             (push_transport _ _ _ _ _ _ _ F L A)).
    + exists (borrowed m (Points i s n s)). split; [now apply in_map|].
      split; [reflexivity|]. split; [now exists []|exact A].
  - destruct (_ && _) eqn:B; [|discriminate]. injection E as <-.
    apply andb_true_iff in B as [B Z]. destruct (number_case _ _ _ _ _ M Z) as (z & E & I).
    destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & C).
    unfold can_store in C. apply andb_true_iff in C as [P N]. apply current_eq in P. subst p.
    assert (Mode : kind s = Exclusive) by (destruct (kind s); [discriminate|reflexivity]).
    destruct (frame_store _ _ _ _ _ _ F Mode I) as (t & L & A & Q).
    rewrite V, E, L. exists t,r. split; [reflexivity|]. split; [exact Q|].
    split; [exact (frame_safe _ _ _ _ _ A)|]. intro j.
    destruct (proj2 M j) as (f & J & R). exists f. split; [exact J|].
    exact (store_transport D w t i n s z F L A _ _ R).
  - destruct (allowed _ _) eqn:B; [|discriminate]. injection E as <-.
    destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & C).
    unfold can_close in C. apply andb_true_iff in C as [P N]. apply current_eq in P. subst p.
    destruct s as [|[u m] s]; [discriminate|].
    destruct (frame_end _ _ _ _ _ _ _ F) as (t & L & A & Q).
    destruct (content _ _ _ _ _ F) as (z & _ & K). unfold release_head in L. rewrite K in L.
    change (perform w (slot D i) u EndLoan = Some t) in L.
    rewrite V. cbn [key]. rewrite L. exists t,r. split; [reflexivity|]. split; [exact Q|].
    exact (update_sound _ _ _ _ _ _ _ _ M (frame_safe _ _ _ _ _ A) X
           (pop_transport _ _ _ _ _ _ _ _ F L A)).
  - destruct (allowed _ _) eqn:B; [|discriminate]. injection E as <-.
    destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & C).
    destruct p; try discriminate.
    destruct (drain_frame _ _ _ _ _ F) as (t & L & Q & A).
    rewrite V, L. exists t,r. split; [reflexivity|]. split; [exact Q|].
    exact (update_sound _ _ _ _ _ _ _ _ M (frame_safe _ _ _ _ _ A) X
           (drain_transport _ _ _ _ _ _ F L A)).
  - destruct (allowed _ _) eqn:B; [|discriminate]. injection E as <-.
    destruct (ref_case _ _ _ _ _ _ M B) as (i & p & n & s & X & V & T & F & C).
    destruct p,s; try discriminate.
    destruct (frame_free _ _ _ _ F) as (t & L & Gone & Q).
    rewrite V. cbn [key]. rewrite L. exists t,r. split; [reflexivity|]. split; [exact Q|].
    exact (update_sound _ _ _ _ _ _ _ _ M (steps_safe _ _ (proj1 M) Q) X
           (free_transport _ _ _ _ _ F L)).
Qed.
