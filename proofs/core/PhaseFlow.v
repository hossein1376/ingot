(* Whole-local dataflow for the acyclic pilot. No evidence argument. *)
From Stdlib Require Import List ZArith Bool.
Require Import Storage PhaseSyntax.
Import ListNotations.
Open Scope nat_scope.

Definition ids {A} (xs : list A) := seq 0 (length xs).
Fixpoint lookup {A} n (xs : list (nat * A)) :=
  match xs with
  | [] => None
  | (k,x)::tail => if Nat.eqb n k then Some x else lookup n tail
  end.
Definition default {A} (d : A) (x : option A) :=
  match x with Some a => a | None => d end.
Definition code_at g b := nth b (blocks g) [].
Definition same_method (x y : method) :=
  match x,y with
  | ItemsCall,ItemsCall | LenCall,LenCall | PopCall,PopCall => true
  | _,_ => false
  end.
Definition signature_of g m := find (fun s => same_method (callee s) m) (methods g).
Definition targets o :=
  match o with
  | Jump b | Call _ _ _ b => [b]
  | Branch _ t f => [t;f]
  | _ => []
  end.
Definition successors rs := flat_map (fun r => targets (instr r)) rs.
Definition argument a := match a with Copy n | Move n => [n] | _ => [] end.
Definition operands o :=
  match o with
  | Assign _ (Borrow _ _ n) => [n]
  | Assign _ (Indexed n a) | CheckAt n a => n :: argument a
  | Assign _ (Less x y) | Assign _ (Geq x y) => argument x ++ argument y
  | Assign _ (Use a) | Branch a _ _ | Discard a | Return a _ | Call _ a _ _ => argument a
  | _ => []
  end.
Definition destination o :=
  match o with Assign n _ | Call _ _ n _ => Some n | _ => None end.

(* Backward union. Keep the span of the nearest use on each path.
   Checks use both operands. Storage markers are neither uses nor writes. *)
Definition needs := list (nat * pos).
Definition prior r (out : needs) :=
  map (fun n => (n,span r)) (operands (instr r)) ++
  match destination (instr r) with
  | Some l => filter (fun p => negb (Nat.eqb l (fst p))) out
  | None => out
  end.
Fixpoint entering g fuel b : needs :=
  match fuel with
  | 0 => []
  | S n =>
      let rs := code_at g b in
      fold_right prior (flat_map (entering g n) (successors rs)) rs
  end.
Definition uses_at g b :=
  let rs := code_at g b in
  let out := flat_map (entering g (length (blocks g))) (successors rs) in
  map (fun j => fold_right prior out (skipn j rs)) (ids rs).

(* Loan numbering by body order, independent of the traversal order. *)
Definition issued_at b r :=
  match instr r with
  | Assign _ (Borrow m two n) =>
      [fun k => Ticket k (b,slot r) 0 n true m two false (span r)]
  | _ => []
  end.
Definition catalog g :=
  let makers := flat_map (fun b => flat_map (issued_at b) (code_at g b)) (ids (blocks g)) in
  map (fun '(k,f) => f k) (combine (ids makers) makers).
Definition here p q := Nat.eqb (fst p) (fst q) && Nat.eqb (snd p) (snd q).
Definition issued ts p := find (fun t => here (creation t) p) ts.

(* Sparse forward state. Moves default to Init independently of lifetime.
   No assignment through a borrow or generic view payload in this ABI. *)
Definition os := list (nat * list origin).
Definition origin_of (o : os) n := default [] (lookup n o).
Definition carried o a := flat_map (origin_of o) (argument a).
Definition inner x := match x with ParamId p => [Inner p] | _ => [] end.
Definition flow g ts p o inst :=
  match inst with
  | Assign l (Borrow _ _ n) =>
      match issued ts p with
      | Some t => (l, LoanId (key t) :: origin_of o n)::o
      | None => o
      end
  | Assign l (Use a) => (l,carried o a)::o
  | Assign l _ => (l,[])::o
  | Call m a l _ =>
      let roots := carried o a in
      let result := match signature_of g m with
        | Some s => if from_self s then roots ++ flat_map inner roots else []
        | None => [] end in (l,result)::o
  | _ => o
  end.
Definition facts := (list (nat * status) * os)%type.
Definition forward g ts b (a : facts) r : facts :=
  let '(ms,o) := a in
  let m := match instr r with
    | Start n => match nth_error (locals g) n with
                 | Some (Param,_) => (n,Init)::ms | _ => (n,Moved)::ms end
    | Stop n => (n,Moved)::ms
    | Call _ (Move n) d _ => (d,Init)::(n,Moved)::ms
    | Call _ _ d _ | Assign d _ => (d,Init)::ms
    | _ => ms end in
  (m,flow g ts (b,slot r) o (instr r)).

(* Collect incoming alternatives, then join per local. These transfers
   distribute over union for the supported direct-receiver paths. *)
Fixpoint paths g ts fuel b (a : facts) : list (nat * facts) :=
  match fuel with
  | 0 => []
  | S n =>
      let rs := code_at g b in
      let out := fold_left (forward g ts b) rs a in
      (b,a)::flat_map (fun q => paths g ts n q out) (successors rs)
  end.
Definition incoming g ts :=
  paths g ts (length (blocks g)) (entry g) ([],[(0,[ParamId 0])]).
Definition before g ts entries b j :=
  map (fun p => fold_left (forward g ts b) (firstn j (code_at g b)) (snd p))
      (filter (fun p => Nat.eqb (fst p) b) entries).
Definition origin_dec (x y : origin) : {x=y}+{x<>y}.
Proof. decide equality; apply Nat.eq_dec. Defined.
Definition joined_origins ls (alts : list facts) : os :=
  flat_map (fun l =>
    let all := nodup origin_dec (flat_map (fun a => origin_of (snd a) l) alts) in
    match all with [] => [] | _ => [(l,all)] end) ls.
Definition moved (a : facts) n :=
  match lookup n (fst a) with Some Moved => true | _ => false end.
Definition joined_moves ls alts :=
  flat_map (fun l =>
    if existsb (fun a => moved a l) alts then
      [(l,if forallb (fun a => moved a l) alts then Moved else Maybe)]
    else []) ls.
