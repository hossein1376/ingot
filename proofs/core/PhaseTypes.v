(* Independent signature, use, storage and CFG checks. Enumerate both
   paths, even for a constant condition. Refuse unsupported call shapes. *)
From Stdlib Require Import List ZArith Bool.
Require Import Storage PhaseSyntax PhaseFlow.
Import ListNotations.
Open Scope nat_scope.

Definition same_ty (x y : ty) :=
  match x,y with
  | Mut,Mut | Ref,Ref | SliceTy,SliceTy | I64,I64 | Flag,Flag | Opt,Opt
  | UnitTy,UnitTy | Reply,Reply | U8,U8 => true
  | _,_ => false
  end.
Definition typed g l t :=
  match nth_error (locals g) l with Some (_,u) => same_ty t u | _ => false end.
Definition has g a t :=
  match a with
  | Copy l => typed g l t && negb (same_ty t Mut)
  | Move _ | Payload _ _ => false
  | Num z => same_ty t I64 && ((-(2^63) <=? z) && (z <? 2^63))%Z
  | Bit _ => same_ty t Flag
  end.
Definition fits g r t :=
  match r with
  | Size _ | TagOf _ => false
  | Use a => has g a t
  | Less x y | Geq x y => same_ty t Flag && has g x I64 && has g y I64
  | Borrow Shared false 0 => same_ty t Ref
  | Borrow Exclusive true 0 => same_ty t Mut
  | Borrow _ _ _ => false
  | Indexed v a => same_ty t I64 && typed g v SliceTy && has g a I64
  end.
Definition supported_signature s :=
  match s with
  | Sig ItemsCall Ref SliceTy true | Sig LenCall Ref I64 false
  | Sig PopCall Mut Opt false => true
  | _ => false
  end.

(* Association list of active slots. false means vacant or moved out. *)
Definition slots := list (nat * bool).
Definition clear (s : slots) l := filter (fun p => negb (Nat.eqb (fst p) l)) s.
Definition set_slot s l v := (l,v)::clear s l.
Definition ready s l := default false (lookup l s).
Definition open_slot (s : slots) l :=
  match lookup l s with Some _ => true | None => false end.

Fixpoint scan g rs (s : slots) (go : nat -> slots -> bool) :=
  match rs with
  | [] => false
  | r::tail =>
    let next := fun t => scan g tail t go in
    forallb (ready s) (operands (instr r)) &&
    match instr r,tail with
    | Start l,_ =>
        negb (open_slot s l) &&
        match nth_error (locals g) l with
        | Some (Param,_) => next ((l,true)::s)
        | Some _ => next ((l,false)::s)
        | None => false end
    | Stop l,_ => open_slot s l && next (clear s l)
    | Assign l v,_ =>
        match nth_error (locals g) l with
        | Some (Param,_) | None => false
        | Some (_,t) => open_slot s l && fits g v t && next (set_slot s l true)
        end
    | CheckAt v a,_ => typed g v SliceTy && has g a I64 && next s
    | Discard a,_ => has g a Opt && next s
    | Branch a t f,[] => has g a Flag && go t s && go f s
    | Jump b,[] => go b s
    | Call m a d b,[] =>
        match signature_of g m with
        | None => false
        | Some sig => open_slot s d && typed g d (result sig) &&
            match receiver sig,a with
            | Ref,Copy l => typed g l Ref && go b (set_slot s d true)
            | Mut,Move l => typed g l Mut && negb (Nat.eqb l 0) &&
                go b (set_slot (set_slot s l false) d true)
            | _,_ => false end
        end
    | Return a end_slot,[] => has g a I64 &&
        match s,end_slot with
        | [],None => true
        | [(l,_)],Some k => Nat.eqb l k &&
            match nth_error (locals g) l with Some (Temp,_) => true | _ => false end
        | _,_ => false end
    | _,_ => false end
  end.
Fixpoint check_from g fuel b s :=
  match fuel with
  | O => false
  | S n => scan g (code_at g b) s (check_from g n)
  end.
Definition supported g :=
  match locals g with
  | (Param,Mut)::(Param,I64)::rest =>
      forallb (fun d => match fst d with Param => false | _ => true end) rest &&
      forallb supported_signature (methods g) &&
      check_from g (length (blocks g)) (entry g) [] &&
      let seen := map fst (incoming g (catalog g)) in
      forallb (fun b => existsb (Nat.eqb b) seen) (ids (blocks g))
  | _ => false end.
