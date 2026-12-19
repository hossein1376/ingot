(* Saturate whole alternatives, keeping the correlations within one
   path. Each nonterminal step processes one previously unseen point.
   The finite universe is needed only in the termination proof. *)
From Stdlib Require Import List Bool Lia.
Import ListNotations.

Inductive search_state (X : Type) :=
| Searching (processed discovered : list X)
| Finished (points : list X)
| Refused (point : X).
Arguments Searching {X}.
Arguments Finished {X}.
Arguments Refused {X}.

Section Worklist.
Context {X : Type} (eq_dec : forall x y : X, {x = y} + {x <> y}).
Variable expand : X -> option (list X).
Variable start : X.

Inductive discovered_point : X -> Prop :=
| seed_point : discovered_point start
| follow_point x ys y :
    discovered_point x -> expand x = Some ys -> In y ys -> discovered_point y.

Definition processed_in (seen all : list X) :=
  forall x, In x seen -> exists ys, expand x = Some ys /\ incl ys all.

Definition closed_points points := In start points /\ processed_in points points.

Theorem least_points points :
  closed_points points -> forall x, discovered_point x -> In x points.
Proof.
  intros [S C] x R. induction R as [|x ys y R IH E I]; [exact S|].
  destruct (C _ IH) as [zs [F Sub]]. rewrite E in F. injection F as <-. now apply Sub.
Qed.

Definition outside seen (x : X) := if in_dec eq_dec x seen then false else true.

Definition advance (s : search_state X) :=
  match s with
  | Searching seen all =>
      match find (outside seen) all with
      | Some x =>
          match expand x with
          | Some ys => Searching (x::seen) (ys ++ all)
          | None => Refused x
          end
      | None => Finished seen
      end
  | _ => s
  end.

Definition search_ok (s : search_state X) :=
  match s with
  | Searching seen all =>
      NoDup seen /\ incl seen all /\ In start all /\ processed_in seen all /\
      (forall x, In x all -> discovered_point x)
  | Finished points =>
      NoDup points /\ closed_points points /\ (forall x, In x points -> discovered_point x)
  | Refused x => discovered_point x /\ expand x = None
  end.

Definition advances k (f : search_state X -> search_state X) :=
  forall s, search_ok s -> search_ok (f s) /\
    forall done todo, f s = Searching done todo ->
      exists seen all, s = Searching seen all /\ length seen + k <= length done.

Lemma advance_ok : advances 1 advance.
Proof.
  intros [seen all|points|x] G; cbn [advance]; try (split; [exact G|intros; discriminate]).
  destruct G as (N & Sub & I & C & Reach).
  destruct (find (outside seen) all) as [x|] eqn:F.
  - apply find_some in F as [X1 K]. unfold outside in K.
    destruct (in_dec _ _ _) as [J|J]; [discriminate|].
    destruct (expand x) as [ys|] eqn:E.
    + split.
      * cbn [search_ok]. split; [now constructor|].
        split.
        -- intros y [<-|Y]; apply in_or_app; right; auto.
        -- split; [apply in_or_app; now right|]. split.
           ++ intros y [<-|Y].
              ** exists ys. split; [exact E|apply incl_appl, incl_refl].
              ** destruct (C _ Y) as [zs [Z D]]. exists zs. split; [exact Z|now apply incl_appr].
           ++ intros y Y. apply in_app_iff in Y as [Y|Y]; [eapply follow_point; eauto|auto].
      * intros done todo H. injection H as <- <-. exists seen,all. cbn. split; [reflexivity|lia].
    + split; [split; auto|intros; discriminate].
  - assert (Back : incl all seen).
    { intros x Y. pose proof (find_none _ _ F _ Y) as K. unfold outside in K.
      destruct (in_dec _ _ _); congruence. }
    split; [|intros; discriminate]. split; [exact N|]. split.
    + split; [now apply Back|]. intros x Y. destruct (C _ Y) as (ys & E & D).
      exists ys. split; [exact E|exact (incl_tran D Back)].
    + intros x Y. auto.
Qed.

(* Evaluate a factored bound lazily. Once the worklist closes, do
   no more rounds. Avoid constructing a huge unary fuel argument. *)
Fixpoint batch n (step : search_state X -> search_state X) s :=
  match n,s with
  | S k, Searching _ _ => batch k step (step s)
  | _,_ => s
  end.

Lemma batch_advances n k step : advances k step -> advances (n*k) (batch n step).
Proof.
  intro H. induction n as [|n IH].
  - intros s G. cbn [batch]. split; [exact G|]. intros done todo ->.
    exists done,todo. split; [reflexivity|lia].
  - intros [seen all|ps|x] G; cbn [batch]; try (split; [exact G|intros; discriminate]).
    destruct (H _ G) as [K Next]. destruct (IH _ K) as [F End]. split; [exact F|].
    intros done todo E. destruct (End _ _ E) as (middle & todo' & M & B).
    destruct (Next _ _ M) as (first & pending & T & A). injection T as <- <-.
    exists seen,all. split; [reflexivity|]. cbn [Nat.mul]. lia.
Qed.

Fixpoint rounds factors :=
  match factors with
  | [] => advance
  | n::ns => batch n (rounds ns)
  end.
Definition product := fold_right Nat.mul 1.
Lemma rounds_advance factors : advances (product factors) (rounds factors).
Proof.
  induction factors as [|n ns IH]; [exact advance_ok|]. apply batch_advances. exact IH.
Qed.

Definition saturate factors := rounds factors (Searching [] [start]).

Theorem saturate_ok factors universe :
  (forall x, discovered_point x -> In x universe) -> length universe < product factors ->
  match saturate factors with
  | Searching _ _ => False
  | Finished points => NoDup points /\ closed_points points /\
                        (forall x, In x points -> discovered_point x)
  | Refused x => discovered_point x /\ expand x = None
  end.
Proof.
  intros Bound Room.
  assert (Init : search_ok (Searching [] [start])).
  { split; [constructor|]. split; [intros ? []|]. split; [now left|].
    split; [intros ? []|]. intros x [<-|[]]. constructor. }
  destruct (rounds_advance factors _ Init) as [H Progress]. unfold saturate.
  destruct (rounds _ _) as [seen all|points|x] eqn:E; [|exact H|exact H].
  destruct (Progress seen all eq_refl) as (xs & ys & G & L). injection G as <- <-.
  destruct H as (N & S & _ & _ & R).
  assert (Sub : incl seen universe) by (intros z Z; auto).
  pose proof (NoDup_incl_length N Sub). cbn in L. lia.
Qed.
End Worklist.
