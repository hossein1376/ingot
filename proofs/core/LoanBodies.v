(* An executable fragment over borrowed formals. Reads can select
   either outcome. Writes require an exclusive formal. Only an exit
   can release a loan or move it across the function boundary. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Machine Frames Creation Isolation LinearExit LoanContracts.
Import ListNotations.
Open Scope nat_scope.

Definition stays w t vs := Forall (fun v => fulfills w t v ReturnLoan) vs.

Lemma stays_ready w m vs :
  ready_views w vs -> safe m -> stays w m vs -> ready_views m vs.
Proof.
  intros [_ [N V]] S K. split; [exact S|]. split; [exact N|].
  unfold stays in K. rewrite Forall_forall in V, K |- *.
  intros v I. exact (still_live _ _ _ _ (V _ I) (K _ I) eq_refl).
Qed.

Lemma stays_before w m t vs ds :
  stays w m vs -> Forall2 (fulfills m t) vs ds -> Forall2 (fulfills w t) vs ds.
Proof.
  intros K E. induction E; [constructor|]. inversion K; subst.
  constructor; [eapply fulfill_then; eauto|auto].
Qed.

Lemma stays_outside w t vs :
  safe t -> (forall v, In v vs -> slots t (source_id v) = slots w (source_id v)) ->
  stays w t vs.
Proof.
  intros S H. apply Forall_forall. intros v I. apply fulfill_same; auto.
Qed.

Fixpoint settle_views w vs ds : option world :=
  match vs,ds with
  | [],[] => Some w
  | v::tail,d::rest =>
      match route_view w v d with
      | Some t => settle_views t tail rest
      | None => None
      end
  | _,_ => None
  end.

Theorem settle_views_sound w vs ds :
  ready_views w vs -> length vs = length ds ->
  exists t, settle_views w vs ds = Some t /\ loan_balance w t vs ds.
Proof.
  revert w ds. induction vs as [|v vs IH]; intros w [|d ds] [S [N V]] E; try discriminate.
  - exists w. split; [reflexivity|].
    constructor; [apply unchanged|reflexivity|unfold unchanged_elsewhere; auto|constructor].
  - apply NoDup_cons_iff in N as [A N]. apply Forall_cons_iff in V as [H V].
    destruct (route_view_sound _ _ d H) as (m & R & [P C F B]).
    pose proof (steps_safe _ _ S P) as Safe.
    assert (K : stays w m vs).
    { apply stays_outside; [exact Safe|]. intros u U. apply F. intros [X|[]].
      apply A. rewrite X. now apply in_map. }
    destruct (IH _ ds (stays_ready w m vs (conj S (conj N V)) Safe K) (Nat.succ_inj _ _ E))
      as (t & T & [Q J G L]).
    exists t. split; [cbn [settle_views]; now rewrite R|].
    constructor.
    + exact (steps_compose _ _ _ P Q).
    + congruence.
    + intros j O. cbn [map In] in O. rewrite G by tauto. apply F. cbn [map In]. tauto.
    + constructor.
      * inversion B; subst. eapply fulfill_after; [exact Q|exact (steps_safe _ _ Safe Q)|exact (G _ A)|assumption].
      * exact (stays_before _ _ _ _ _ K L).
Qed.

Inductive loan_body :=
| Decide (i : nat) (zero nonzero : loan_body)
| WriteView (i : nat) (value : Z) (rest : loan_body)
| FinishViews (why : exit_kind) (ds : list fate).

Definition fate_eq (d e : fate) : {d = e} + {d <> e}.
Proof. decide equality. apply Nat.eq_dec. Defined.

Definition permits_loans c why ds :=
  match effects c why with
  | Some expected => if list_eq_dec fate_eq expected ds then true else false
  | None => false
  end.
Lemma permits_loans_spec c why ds :
  permits_loans c why ds = true <-> effects c why = Some ds.
Proof.
  unfold permits_loans. destruct (effects _ _); [destruct (list_eq_dec _ _ _)|];
    intuition congruence.
Qed.

Definition signed_word (z : Z) := (-(2^63) <=? z)%Z && (z <? 2^63)%Z.
Definition writable_arg c i :=
  match nth_error (parameters c) i with Some Exclusive => true | _ => false end.

Fixpoint check_loan_body c p :=
  match p with
  | Decide i l r => (i <? length (parameters c)) && check_loan_body c l && check_loan_body c r
  | WriteView i z q => writable_arg c i && signed_word z && check_loan_body c q
  | FinishViews why ds => (length ds =? length (parameters c)) && permits_loans c why ds
  end.

Definition read_view w v := read_word w (source_id v) (loan_id v) (view_base v).
Definition write_view w v z := perform w (source_id v) (loan_id v) (Store (view_base v) z).

Fixpoint eval_loans p w vs : option loan_report :=
  match p with
  | Decide i l r =>
      match nth_error vs i with
      | Some v =>
          match read_view w v with
          | Some z => if Z.eqb z 0 then eval_loans l w vs else eval_loans r w vs
          | None => None
          end
      | None => None
      end
  | WriteView i z q =>
      match nth_error vs i with
      | Some v =>
          match write_view w v z with Some t => eval_loans q t vs | None => None end
      | None => None
      end
  | FinishViews why ds => option_map (fun t => LoanReport t why ds) (settle_views w vs ds)
  end.

Inductive terminal : loan_body -> exit_kind -> list fate -> Prop :=
| at_finish why ds : terminal (FinishViews why ds) why ds
| past_write i z q why ds : terminal q why ds -> terminal (WriteView i z q) why ds
| past_zero i l r why ds : terminal l why ds -> terminal (Decide i l r) why ds
| past_nonzero i l r why ds : terminal r why ds -> terminal (Decide i l r) why ds.

Theorem every_loan_path c p why ds :
  check_loan_body c p = true -> terminal p why ds ->
  effects c why = Some ds /\ length ds = length (parameters c).
Proof.
  intros C Path. induction Path; cbn [check_loan_body] in C;
    rewrite !andb_true_iff in C; try tauto.
  rewrite Nat.eqb_eq, permits_loans_spec in C. tauto.
Qed.

Lemma same_origin vs v u :
  NoDup (map source_id vs) -> In v vs -> In u vs -> source_id v = source_id u -> v = u.
Proof.
  induction vs as [|x xs IH]; [contradiction|]. intros N V U E.
  apply NoDup_cons_iff in N as [A N]. destruct V as [<-|V], U as [<-|U]; auto.
  - exfalso. apply A. rewrite E. now apply in_map.
  - exfalso. apply A. rewrite <- E. now apply in_map.
Qed.

Lemma write_preserves w t v z :
  view_mode v = Exclusive -> i64 z -> write_view w v z = Some t -> fulfills w t v ReturnLoan.
Proof.
  intros M Z E. split; [|split; congruence].
  intros n p F. destruct (frame_store _ _ _ _ _ _ F M Z) as (u & P & Q & _).
  change (write_view w v z = Some u) in P. rewrite E in P. now injection P as <-.
Qed.

Theorem write_view_sound w vs v z :
  ready_views w vs -> In v vs -> view_mode v = Exclusive -> i64 z ->
  exists t, write_view w v z = Some t /\ steps w t /\ fresh t = fresh w /\
    unchanged_elsewhere w t vs /\ stays w t vs.
Proof.
  intros [S [N A]] I M Z. rewrite Forall_forall in A.
  destruct (A _ I) as (n & p & H).
  destruct (frame_store _ _ _ _ _ _ H M Z) as (t & E & F & P).
  exists t. split; [exact E|]. split; [exact P|]. split; [exact (perform_counter _ _ _ _ _ E)|].
  split.
  - intros j J. apply (op_outside _ _ _ _ _ _ E). intros ->. apply J. now apply in_map.
  - apply Forall_forall. intros u U. destruct (Nat.eq_dec (source_id u) (source_id v)) as [K|K].
    + rewrite (same_origin _ _ _ N U I K). exact (write_preserves _ _ _ _ M Z E).
    + exact (fulfill_same _ _ _ ReturnLoan (steps_safe _ _ S P) (op_outside _ _ _ _ _ _ E K) eq_refl).
Qed.

Lemma before_body w m vs c rep :
  steps w m -> fresh m = fresh w -> unchanged_elsewhere w m vs -> stays w m vs ->
  meets_loans c m vs rep -> meets_loans c w vs rep.
Proof.
  intros P A F K [E [Q B G H]]. split; [exact E|]. constructor.
  - exact (steps_compose _ _ _ P Q).
  - congruence.
  - intros j N. now rewrite (G j N), (F j N).
  - exact (stays_before _ _ _ _ _ K H).
Qed.

Theorem checked_loan_body c p :
  check_loan_body c p = true -> checks_loans c (eval_loans p).
Proof.
  induction p as [i l L r R|i z q IH|why ds]; intros C w vs Ready Args;
    cbn [check_loan_body] in C; rewrite !andb_true_iff in C; cbn [eval_loans].
  - destruct C as [[B A] D]. rewrite <- Args, length_map, Nat.ltb_lt in B.
    apply nth_error_Some in B. destruct (nth_error vs i) as [v|] eqn:V; [|contradiction].
    pose proof (proj2 (proj2 Ready)) as K. rewrite Forall_forall in K.
    destruct (K _ (nth_error_In _ _ V)) as (n & p & F).
    destruct (frame_read _ _ _ _ _ _ F (or_introl eq_refl)) as (z & Z & _).
    change (read_view w v = Some z) in Z. rewrite Z. destruct (Z.eqb z 0); [exact (L A w vs Ready Args)|exact (R D w vs Ready Args)].
  - destruct C as [[B Z] D]. unfold writable_arg in B. rewrite <- Args, nth_error_map in B.
    destruct (nth_error vs i) as [v|] eqn:V; [|discriminate]. cbn [option_map] in B.
    destruct (view_mode v) eqn:M; try discriminate.
    unfold signed_word in Z. rewrite andb_true_iff, Z.leb_le, Z.ltb_lt in Z.
    destruct (write_view_sound _ _ _ _ Ready (nth_error_In _ _ V) M Z)
      as (m & E & P & J & F & K).
    rewrite E. destruct (IH D _ _ (stays_ready _ _ _ Ready (steps_safe _ _ (proj1 Ready) P) K) Args)
      as (rep & Run & H). exists rep. split; [exact Run|exact (before_body _ _ _ _ _ P J F K H)].
  - rewrite Nat.eqb_eq, permits_loans_spec, <- Args, length_map in C. destruct C as [N E].
    destruct (settle_views_sound _ _ _ Ready (eq_sym N)) as (t & T & B).
    rewrite T. eexists. split; [reflexivity|]. exact (conj E B).
Qed.
