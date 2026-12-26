(* Property bounds on a parameter or one associated declaration.
   Numbers denote definition identities, not spelling or argument order. *)
From Stdlib Require Import List Bool.
Import ListNotations.

Inductive property := Copy | Discard | Send | Sync | Owned | AtomicValue
                    | Int | SInt | UInt | Float | Num.

(* Consequences available to a generic body or a forwarding caller. *)
Definition same_property (x y : property) : {x=y}+{x<>y}.
Proof. decide equality. Defined.

Definition grants given required :=
  if same_property given required then true else
  match given, required with
  | Copy, Discard => true
  | AtomicValue, (Copy | Discard | Owned) => true
  | (Int | SInt | UInt | Float | Num), (Copy | Discard | Owned | Send | Sync | Num)
  | (Int | SInt | UInt), AtomicValue
  | (SInt | UInt), Int => true
  | _, _ => false
  end.

(* Concrete property interpretation, independent of the grant table.
   Noninteger atomic values include bool, payload-free copy enums and
   pointers to owned data. The last need not be Send or Sync. *)
Inductive facts :=
| Signed | Unsigned | Floating
| Atomic (send sync : bool)
| Other (copy discard owned send sync : bool).

Definition has t p :=
  match t with
  | Signed => match p with Float | UInt => false | _ => true end
  | Unsigned => match p with Float | SInt => false | _ => true end
  | Floating => match p with Int | SInt | UInt | AtomicValue => false | _ => true end
  | Atomic s y =>
      match p with
      | Copy | Discard | Owned | AtomicValue => true
      | Send => s | Sync => y | _ => false end
  | Other c d o s y =>
      match p with
      | Copy => c | Discard => c || d | Owned => o | Send => s | Sync => y
      | _ => false end
  end.

Theorem implication t p q :
  grants p q = true -> has t p = true -> has t q = true.
Proof.
  destruct p, q; intros G; try discriminate G; try trivial;
    destruct t; cbn [has]; intros H; try discriminate H; try reflexivity; try exact H.
  now rewrite H.
Qed.

Record key := Key { owner : nat; assoc : option nat }.
Definition same (x y : key) : {x=y}+{x<>y}.
Proof. repeat decide equality. Defined.

Record scope := Scope {
  declarations : nat -> option (list nat);
  bounds : list (key * property)
}.

Definition declared g k :=
  match declarations g (owner k) with
  | None => false
  | Some ds => match assoc k with
               | None => true
               | Some d => existsb (Nat.eqb d) ds end
  end.

Definition allows g k p :=
  existsb (fun b => if same (fst b) k then grants (snd b) p else false) (bounds g).

Theorem source g k p :
  allows g k p = true <-> exists q, In (k,q) (bounds g) /\ grants q p = true.
Proof.
  unfold allows. rewrite existsb_exists. split.
  - intros [[j q] [I E]]. cbn [fst snd] in E.
    destruct (same j k) as [->|]; [eauto|discriminate].
  - intros [q [I E]]. exists (k,q). split; [exact I|].
    cbn [fst snd]. destruct (same k k); congruence.
Qed.

(* Substituting a parameter preserves the declaration. For a known
   implementation the normalized alias may itself be a caller parameter
   or projection. A failed lookup never grants a property. *)
Inductive target := Known (t : facts) | Open (k : key).
Inductive argument :=
| Forward (parameter : nat)
| Instance (normalized : option nat -> option target).
Definition substitution := nat -> option argument.
Definition subst (s : substitution) k :=
  match s (owner k) with
  | None => None
  | Some (Forward p) => Some (Open (Key p (assoc k)))
  | Some (Instance f) => f (assoc k)
  end.

Inductive calls :=
| Concrete (s : substitution)
| Via (s : substitution) (caller : scope) (tail : calls).

Definition passed s (next : key -> property -> bool) k p :=
  match subst s k with
  | None => false
  | Some (Known t) => has t p
  | Some (Open j) => next j p
  end.
Definition check g s next :=
  forallb (fun b => declared g (fst b) && passed s next (fst b) (snd b)) (bounds g).

Fixpoint accepts g path :=
  match path with
  | Concrete s => check g s (fun _ _ => false)
  | Via s h tail => check g s (allows h) && accepts h tail
  end.

Fixpoint resolve path k : option facts :=
  let lookup := fun s (next : key -> option facts) =>
    match subst s k with
    | Some (Known t) => Some t
    | Some (Open j) => next j
    | None => None
    end in
  match path with
  | Concrete s => lookup s (fun _ => None)
  | Via s _ tail => lookup s (resolve tail)
  end.

Lemma checked g s next k p :
  check g s next = true -> allows g k p = true ->
  declared g k = true /\ exists q, grants q p = true /\ passed s next k q = true.
Proof.
  unfold check. rewrite forallb_forall,source.
  intros H [q [I G]]. specialize (H _ I). apply andb_true_iff in H as [D P].
  split; [exact D|exists q; now split].
Qed.

Theorem substitution_sound path g k p :
  accepts g path = true -> allows g k p = true ->
  declared g k = true /\ exists t, resolve path k = Some t /\ has t p = true.
Proof.
  revert g k p. induction path as [s|s h tail IH]; intros g k p A G.
  - destruct (checked _ _ _ _ _ A G) as [D [q [Q P]]]. split; [exact D|].
    unfold passed in P. cbn [resolve]. destruct (subst s k) as [[t|j]|]; try discriminate.
    exists t. eauto using implication.
  - cbn [accepts] in A. apply andb_true_iff in A as [C B].
    destruct (checked _ _ _ _ _ C G) as [D [q [Q P]]]. split; [exact D|].
    unfold passed in P. cbn [resolve]. destruct (subst s k) as [[t|j]|]; [| |discriminate].
    + exists t. eauto using implication.
    + destruct (IH _ _ _ B P) as [_ [t [R T]]]. exists t. eauto using implication.
Qed.

Module Controls.
  Definition item x := Key x (Some 7).
  Definition local x := Scope (fun y => if Nat.eqb x y then Some [7;8] else None).
  Definition need := local 1 [(item 1, Send); (item 1, Discard)].
  Definition bind x a : substitution := fun y => if Nat.eqb x y then Some a else None.
  Definition source_type t := Instance (fun d =>
    match d with
    | None => Some (Known (Other false true true true true))
    | Some 7 => Some t
    | _ => None
    end).

  Example forwarding :
    accepts need
      (Via (bind 1 (Forward 2)) (local 2 [(item 2, Copy); (item 2, Send)])
        (Via (bind 2 (Forward 3)) (local 3 [(item 3, UInt)])
          (Concrete (bind 3 (source_type (Known Unsigned)))))) = true /\
    accepts need
      (Via (bind 1 (source_type (Open (Key 2 None)))) (local 2 [(Key 2 None, Int)])
        (Concrete (bind 2 (Instance (fun _ => Some (Known Signed)))))) = true.
  Proof. repeat split. Qed.

  (* Even a final integer cannot repair a missing intermediate bound. *)
  Definition through b := accepts need
    (Via (bind 1 (Forward 2)) (local 2 b)
      (Concrete (bind 2 (source_type (Known Unsigned))))).

  Definition concrete := Concrete (bind 1 (source_type (Known Signed))).
  Example isolation :
    through [(Key 2 None, Send); (item 2, Copy)] = false /\
    allows need (Key 1 None) Send = false /\
    allows need (item 2) Send = false /\
    allows need (Key 1 (Some 8)) Send = false /\
    accepts (local 2 [(item 1, Send)]) concrete = false /\
    accepts (Scope (fun _ => Some [8]) [(item 1, Send)]) concrete = false /\
    accepts (local 1 [(Key 1 (Some 8), Send)]) concrete = false /\
    accepts need (Concrete (bind 1 (source_type (Known (Atomic false false))))) = false /\
    accepts need (Concrete (bind 1 (Forward 2))) = false.
  Proof. repeat split. Qed.

  Example distinctions :
    grants UInt AtomicValue = true /\ grants Float Num = true /\
    grants Float AtomicValue = false /\ grants Num AtomicValue = false /\
    grants AtomicValue Owned = true /\ grants AtomicValue Send = false /\
    grants AtomicValue Sync = false /\ grants Copy Owned = false /\
    grants Send Sync = false /\ grants Discard Copy = false.
  Proof. repeat split. Qed.
End Controls.
