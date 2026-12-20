From Stdlib Require Import List Bool Arith.
Require Import Storage PhaseSyntax PhaseFlow.
Import ListNotations.
Open Scope nat_scope.

Definition holds o l k :=
  existsb (fun x => match x with LoanId j => Nat.eqb j k | _ => false end) (origin_of o l).
Definition holders o ls k := filter (fun l => holds o l k) ls.
Definition is_use (need : needs) l :=
  match lookup l need with Some _ => true | None => false end.

(* Follow root origins too. Each productive extension reaches a new
   ticket. Direct witnesses have priority over inherited ones. *)
Definition follow ts o (need : needs) :=
  need ++ flat_map (fun '(l,w) =>
    flat_map (fun t => if holds o l (key t) then [(root t,w)] else []) ts) need.
Fixpoint closure fuel ts o need :=
  match fuel with
  | 0 => need
  | S n =>
      let more := follow ts o need in
      if forallb (fun x => is_use need (fst x)) more then need
      else closure n ts o more
  end.

Definition activating o inst t :=
  match inst with
  | Call _ (Move l) _ _ => reserved t && holds o l (key t)
  | _ => false
  end.
Definition live_now ts o need inst : list active :=
  let all := closure (length ts) ts o need in
  flat_map (fun t =>
    match find (fun p => holds o (fst p) (key t)) all with
    | None => []
    | Some (_,w) =>
      let excl := match requested t with Shared => false
        | Exclusive => negb (reserved t) || activating o inst t end in
      [(key t,excl,w)]
    end) ts.

Record use := UseAt {
  how : action; target : nat; projected : bool; own : option nat; at_span : pos
}.
Definition simple p k l := UseAt k l false None p.
Definition read p a :=
  match a with Copy n => [simple p Read n] | Move n => [simple p Consume n] | _ => [] end.
Definition reads p r :=
  match r with
  | Use a => read p a
  | Less x y | Geq x y => read p x ++ read p y
  | Borrow m _ n =>
      [UseAt (match m with Shared => Share | Exclusive => Request end) n true None p]
  | Indexed l x => read p x ++ [UseAt Read l true None p]
  end.
Definition actions ts o r :=
  let p := span r in
  match instr r with
  | Stop n => [simple p EndSlot n]
  | Assign n v => reads p v ++ [simple p Write n]
  | Branch a _ _ | Discard a => read p a
  | Return a k => read p a ++ match k with Some l => [simple p EndSlot l] | _ => [] end
  | Call _ a _ _ => read p a ++
      map (fun t => UseAt Request (root t) (deref t) (Some (key t)) (source t))
          (filter (activating o (instr r)) ts)
  | _ => []
  end.
Definition hit u t (excl : bool) :=
  let except := match own u with Some k => Nat.eqb k (key t) | _ => false end in
  if Nat.eqb (target u) (root t) && negb except then
    match how u with
    | Request => [E1102]
    | Share | Read => if excl then [E1103] else []
    | Write => [E1101] | Consume => [E1104]
    | EndSlot => if on_local t then [E1105] else []
    end
  else [].
Definition examine ts (alive : list active) u :=
  let bad := flat_map (fun '(k,excl,_) =>
    match nth_error ts k with
    | Some t => map (fun err => (k,err)) (hit u t excl)
    | _ => []
    end) alive in
  Access (how u) (target u) (projected u) (own u) bad (at_span u).

Definition inspect g ts entries b (r : row) need :=
  let ls := ids (locals g) in
  let alts := before g ts entries b (slot r) in
  let o := joined_origins ls alts in
  let alive := live_now ts o need (instr r) in
  Point (slot r) (joined_moves ls alts) o (filter (is_use need) ls) alive
    (map (examine ts alive) (actions ts o r)).
Definition observations g ts :=
  let entries := incoming g ts in
  map (fun b => map (fun '(r,n) => inspect g ts entries b r n)
      (combine (code_at g b) (uses_at g b))) (ids (blocks g)).

Definition explain ts p :=
  flat_map (fun a => flat_map (fun '(k,c) =>
    match nth_error ts k, find (fun '(j,_,_) => Nat.eqb j k) (live p) with
    | Some t, Some (_,_,w) => [Diagnostic c (location a) (source t) w]
    | _,_ => []
    end) (conflicts a)) (accesses p).
Definition diag_dec (a b : diagnostic) : {a=b}+{a<>b}.
Proof. repeat first [apply Nat.eq_dec | decide equality]. Defined.
Definition analyze g :=
  let ts := catalog g in
  let ps := observations g ts in
  let ds := nodup diag_dec (flat_map (explain ts) (concat ps)) in
  Evidence (match ds with [] => true | _ => false end) ds ts ps.

Definition point_at g b j := nth_error (nth b (points (analyze g)) []) j.
Definition live_at g b j := option_map live (point_at g b j).
Definition held_at g b j k :=
  option_map (fun p => holders (origins p) (demand p) k) (point_at g b j).
Definition issues g :=
  flat_map (fun '(b,rs) =>
    flat_map (fun p =>
      flat_map (fun a => map (fun err => ((b,number p),activation a,err))
        (conflicts a)) (accesses p)) rs)
    (combine (ids (blocks g)) (points (analyze g))).
