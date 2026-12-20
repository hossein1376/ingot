(* Local and result-payload dataflow for the acyclic pilot. No evidence argument. *)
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
  | ItemsCall,ItemsCall | LenCall,LenCall | PopCall,PopCall | PushCall,PushCall => true
  | _,_ => false
  end.
Definition signature_of g m := find (fun s => same_method (callee s) m) (methods g).
Definition targets o :=
  match o with
  | Switch _ arms d => map snd arms ++ [d]
  | Jump b | Push _ _ _ b | Call _ _ _ b => [b]
  | Branch _ t f => [t;f]
  | _ => []
  end.
Definition successors rs := flat_map (fun r => targets (instr r)) rs.
Definition argument a := match a with Copy n | Move n | Payload n _ => [n] | _ => [] end.
Definition operands o :=
  match o with
  | Push a x _ _ => argument a ++ argument x
  | Switch a _ _ => argument a
  | Assign _ (Size n) | Assign _ (TagOf n) | Assign _ (Borrow _ _ n) => [n]
  | Assign _ (Indexed n a) | CheckAt n a => n :: argument a
  | Assign _ (Less x y) | Assign _ (Geq x y) => argument x ++ argument y
  | Assign _ (Use a) | Branch a _ _ | Discard a | Return a _ | Call _ a _ _ => argument a
  | _ => []
  end.
Definition destination o :=
  match o with Assign n _ | Push _ _ n _ | Call _ _ n _ => Some n | _ => None end.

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
  | Push _ _ l _ | Assign l _ => (l,[])::o
  | Call m a l _ =>
      let roots := carried o a in
      let result := match signature_of g m with
        | Some s => if from_self s then roots ++ flat_map inner roots else []
        | None => [] end in (l,result)::o
  | _ => o
  end.
(* A result has exactly one selected child per path. Whole writes and
   lifetime boundaries reset that child. *)
Definition facts := (list (nat * (status * option nat)) * os)%type.
Definition forward g ts b (a : facts) r : facts :=
  let '(ms,o) := a in
  let m := match instr r with
    | Start n => match nth_error (locals g) n with
                 | Some (Param,_) => (n,(Init,None))::ms | _ => (n,(Moved,None))::ms end
    | Stop n => (n,(Moved,None))::ms
    | Assign d (Use (Payload l v)) => (d,(Init,None))::(l,(Init,Some v))::ms
    | Discard (Payload l v) => (l,(Init,Some v))::ms
    | Push (Move n) _ d _ | Call _ (Move n) d _ => (d,(Init,None))::(n,(Moved,None))::ms
    | Push _ _ d _ | Call _ _ d _ | Assign d _ => (d,(Init,None))::ms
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
Definition moved (a : facts) p :=
  match p with
  | Whole l => match lookup l (fst a) with Some (Moved,_) => true | _ => false end
  | Part l v => match lookup l (fst a) with
                | Some (_,Some i) => Nat.eqb i v | _ => false end
  end.
Definition joined_moves ls alts :=
  flat_map (fun l =>
    flat_map (fun p =>
      if existsb (fun a => moved a p) alts then
        [(p,if forallb (fun a => moved a p) alts then Moved else Maybe)]
      else []) [Whole l;Part l 0;Part l 1]) ls.
