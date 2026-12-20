(* Concrete execution under the three method contracts. No static loan
   numbers or compiler evidence enter the receiver machine. *)
From Stdlib Require Import List ZArith Bool.
Require Import Storage Loans ListGrowth ListPush ListReceiver ListIssue ListEnd ListBorrow
  ListAccess ListRemoval ListGuard ListHolders PhaseSyntax PhaseFlow PhaseTypes.
Import ListNotations.
Open Scope nat_scope.

Inductive value :=
| Input | Reader (h : list_ref) | Pending (h : list_ref) | View (h : list_ref)
| ResultTag (v : nat) | ByteTag (v : nat) | UnitValue
| Word (z : Z) | FlagVal (b : bool) | Optional (v : option Z).
Definition frame := list (nat * value).
Definition erase (f : frame) l := filter (fun p => negb (Nat.eqb (fst p) l)) f.
Definition put f l v := (l,v)::erase f l.
Definition eval f a :=
  match a with
  | Copy n | Move n => lookup n f
  | Num z => Some (Word z)
  | Payload _ _ => None
  | Bit b => Some (FlagVal b)
  end.
Definition binding (f : frame) n :=
  match lookup n f with
  | Some (Reader h) | Some (Pending h) | Some (View h) => Some h
  | _ => None
  end.

Definition words := vector Z.
Inductive event :=
| Enter (block : nat)
| LengthRead (h : list_ref) (children : list nat) (size : nat)
| Test (where_ : pos) (v : bool)
| Bounds (where_ : pos) (h : list_ref) (j : Z) (size : nat)
| Load (where_ : pos) (h : list_ref) (j : Z) (size : nat)
| Reserve (where_ : pos) (h : list_ref)
| Activate (where_ : pos) (h : list_ref)
| Pushed (r : push_result Z).
Inductive run :=
| Done (word : Z) (after : words)
| Trap (where_ : pos) (index : Z) (size : nat)
| Denied (where_ : pos) | Stuck | Timeout | Trace (e : event) (rest : run).

(* Only a resolving receiver handle can read the count. The ability to
   issue a sibling through the root is separate from direct owner use. *)
Definition read_count (l : words) b h :=
  match resolve b h with Some _ => Some (used l) | None => None end.
Definition bad (i : Z) n := ((i <? 0) || (Z.of_nat n <=? i))%Z.
Definition via_view f b n a (k : list_ref -> Z -> nat -> run) :=
  match lookup n f, eval f a with
  | Some (View h),Some (Word i) =>
      match resolve b h with
      | Some (Shared,q) => k h i (slot_count q)
      | _ => Stuck end
  | _,_ => Stuck end.

(* The reservation has a shared grant and a non-copyable receiver slot.
   Remove precisely this grant before the exclusive call gate. *)
Definition activate b h (l : words) :=
  match resolve b h, end_ref b h with
  | Some (Shared,_),Some c =>
      option_map (fun answer => (c,answer)) (owner_pop c l)
  | _,_ => None end.

Definition invoke p f b l m arg dest
    (go : frame -> receiver_state -> words -> run) :=
  match m,arg,eval f arg with
  | ItemsCall,Copy _,Some (Reader h) =>
      match resolve b h with
      | Some (Shared,_) => go (put f dest (View h)) b l
      | _ => Stuck end
  | LenCall,Copy _,Some (Reader h) =>
      match read_count l b h with
      | Some n => Trace (LengthRead h (map tag (loans (self_book b))) n)
          (go (put f dest (Word (Z.of_nat n))) b l)
      | _ => Stuck end
  | PopCall,Move n,Some (Pending h) =>
      Trace (Activate p h)
        (match activate b h l with
         | Some (c,Taken z y) => go (put (erase f n) dest (Optional (Some z))) c y
         | Some (c,EmptyPop y) => go (put (erase f n) dest (Optional None)) c y
         | _ => Denied p end)
  | _,_,_ => Stuck end.

Definition less := Z.ltb.
Definition geq (i j : Z) := Z.leb j i.
(* BothGates models the frozen baseline. ActivationOnly models the current
   calls with at most one pending exclusive receiver. *)
Inductive admission := BothGates | ActivationOnly.
Definition assign policy p f b l d r (next : frame -> receiver_state -> run) :=
  let save := fun v => next (put f d v) b in
  let compare := fun x y cmp =>
    match eval f x,eval f y with
    | Some (Word i),Some (Word j) => save (FlagVal (cmp i j))
    | _,_ => Stuck end in
  match r with
  | Size _ | TagOf _ => Stuck
  | Use a => match eval f a with Some v => save v | None => Stuck end
  | Less x y => compare x y less
  | Geq x y => compare x y geq
  | Borrow m two n =>
      match lookup n f with
      | Some Input =>
        if two && (match policy with BothGates => negb (idle_receiver b)
                                     | ActivationOnly => false end) then Denied p else
        match issue_ref b Shared (method_window l Items) with
        | Some c =>
            let h := next_ref b in
            match m,two with
            | Shared,false => next (put f d (Reader h)) c
            | Exclusive,true => Trace (Reserve p h) (next (put f d (Pending h)) c)
            | _,_ => Stuck end
        | None => Denied p end
      | _ => Stuck end
  | Indexed v a => via_view f b v a (fun h i n =>
      Trace (Load p h i n)
        (match read_ref b h l i with Some z => save (Word z) | None => Stuck end))
  end.

(* Storage and initialization are checked on every path by supported.
   Here only initialized values occupy slots. Sweep using actual handles
   in the incoming frame and demand on this particular successor. *)
Fixpoint steps policy index block (rs : list (row * needs)) f book l
    (go : nat -> frame -> receiver_state -> words -> run) :=
  match rs with
  | [] => Stuck
  | (r,need)::tail =>
    let p := (block,slot r) in
    let next := fun f' b' => steps policy index block tail f' b' l go in
    match trim book (binding f) (map fst need) with
    | None => Stuck
    | Some b =>
      match instr r with
      | Variant _ _ _ | Switch _ _ _ | Push _ _ _ _ => Stuck
      | Start 0 => next (put f 0 Input) b
      | Start 1 => next (put f 1 (Word index)) b
      | Start n | Stop n => next (erase f n) b
      | Assign d v => assign policy p f b l d v next
      | Discard a => match eval f a with Some (Optional _) => next f b | _ => Stuck end
      | CheckAt v a => via_view f b v a (fun h i n =>
          Trace (Bounds p h i n) (if bad i n then Trap p i n else next f b))
      | Call m a d q => invoke p f b l m a d (go q)
      | Jump q => go q f b l
      | Branch a t e => match eval f a with
          | Some (FlagVal v) => Trace (Test p v) (if v then go t f b l else go e f b l)
          | _ => Stuck end
      | Return a cleanup =>
          match eval f a with
          | Some (Word z) =>
              match (match cleanup with Some n => erase f n | None => f end) with
              | [] => if idle_receiver b then Done z l else Stuck
              | _ => Stuck end
          | _ => Stuck end
      end
    end
  end.
Fixpoint visit policy g i fuel q f b l :=
  match fuel with
  | 0 => Timeout
  | S n => Trace (Enter q)
      (steps policy i q (combine (code_at g q) (uses_at g q)) f b l (visit policy g i n))
  end.
Definition simulate policy g l i :=
  if supported g then visit policy g i (length (blocks g)) (entry g) [] (new_receiver 0) l
  else Stuck.
Definition execute := simulate BothGates.
Fixpoint observe x := match x with Trace _ y => observe y | _ => x end.
