(* Path validator for one push. Enumerate both replies independently of
   allocation. Keep the tested tag and require the matching refinement
   before a move. A consumed payload makes its parent unreadable. *)
From Stdlib Require Import List Bool Arith.
Require Import Storage PhaseSyntax PhaseFlow PhaseTypes.
Import ListNotations.

Inductive stage :=
| Vacant | Full | Spent
| Tagged (v : nat) | Discriminant (v : nat) | Selected (v : nat).
Definition stack := list (nat * stage).
Definition set (s : stack) l x :=
  (l,x)::filter (fun p => negb (Nat.eqb (fst p) l)) s.
Definition vacant s l :=
  match lookup l s with Some Vacant => true | _ => false end.
Definition initialized s l :=
  match lookup l s with
  | Some Full | Some (Tagged _) | Some (Selected _) | Some (Discriminant _) => true
  | _ => false end.
Definition write g s d t := vacant s d && typed g d t.
Definition copyable t :=
  match t with Ref | SliceTy | I64 | Flag | UnitTy => true | _ => false end.
Definition value_fits g r t :=
  match r with
  | Size l => typed g l SliceTy && same_ty t I64
  | Use _ => copyable t && fits g r t
  | _ => fits g r t
  end.
Definition choose cases (d : nat) v := default d (lookup v cases).
Definition closable g l st :=
  match st with
  | Tagged _ | Selected _ => false
  | Full => negb (typed g l Mut) || Nat.eqb l 0
  | _ => true end.

Fixpoint validate g rs (s : stack) (go : nat -> stack -> bool) :=
  match rs with
  | [] => false
  | r::tail =>
    let next := fun t => validate g tail t go in
    forallb (initialized s) (operands (instr r)) &&
    match instr r,tail with
    | Start l,_ =>
        match lookup l s,nth_error (locals g) l with
        | None,Some (Param,_) => next ((l,Full)::s)
        | None,Some _ => next ((l,Vacant)::s)
        | _,_ => false end
    | Stop l,_ =>
        match lookup l s with
        | Some st => closable g l st && next (filter (fun p => negb (Nat.eqb (fst p) l)) s)
        | None => false end
    | Assign d (TagOf l),_ =>
        match lookup l s with
        | Some (Tagged v) => write g s d U8 && next (set s d (Discriminant v))
        | _ => false end
    | Assign d (Use (Payload l 0)),_ =>
        match lookup l s with
        | Some (Selected 0) => write g s d UnitTy && next (set (set s l Spent) d Full)
        | _ => false end
    | Discard (Payload l 1),_ =>
        match lookup l s with
        | Some (Selected 1) => next (set s l Spent)
        | _ => false end
    | Variant l v true,_ =>
        match lookup l s with
        | Some (Tagged i) => Nat.eqb v i && next (set s l (Selected i))
        | _ => false end
    | Assign d v,_ =>
        match nth_error (locals g) d with
        | Some (_,t) => vacant s d && value_fits g v t && next (set s d Full)
        | _ => false end
    | CheckAt v a,_ => typed g v SliceTy && has g a I64 && next s
    | Switch (Copy l) cases d,[] =>
        match lookup l s with
        | Some (Discriminant v) => go (choose cases d v) s
        | _ => false end
    | Branch a t f,[] => has g a Flag && go t s && go f s
    | Jump b,[] => go b s
    | Call m (Copy l) d b,[] =>
        match signature_of g m with
        | Some sig => supported_signature sig && same_ty (receiver sig) Ref &&
            typed g l Ref && write g s d (result sig) && go b (set s d Full)
        | None => false end
    | Push (Move l) (Copy x) d b,[] =>
        let arm := fun v => go b (set (set s l Spent) d (Tagged v)) in
        typed g l Mut && negb (Nat.eqb l 0) && typed g x I64 && write g s d Reply &&
        arm 0 && arm 1
    | Return a cleanup,[] => has g a I64 &&
        match s,cleanup with
        | [],None => true
        | [(l,Full)],Some k => Nat.eqb l k &&
            match nth_error (locals g) l with Some (Temp,I64) => true | _ => false end
        | _,_ => false end
    | _,_ => false end
  end.
Fixpoint visit_types g fuel b s :=
  match fuel with
  | O => false
  | S n => validate g (code_at g b) s (visit_types g n)
  end.
Definition push_supported g :=
  match locals g,signature_of g PushCall with
  | (Param,Mut)::rest,Some (Sig PushCall Mut Reply false) =>
      forallb (fun d => match fst d with Param => false | _ => true end) rest &&
      forallb (fun s => match s with Sig PushCall Mut Reply false => true
                                | _ => supported_signature s end) (methods g) &&
      visit_types g (length (blocks g)) (entry g) []
  | _,_ => false end.
