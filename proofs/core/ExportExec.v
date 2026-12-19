From Stdlib Require Import List ZArith Bool.
Require Import ReadAt Storage Slices ExportSyntax.
Import ListNotations.
Open Scope nat_scope.

Inductive value :=
| W (z : Z) | B (b : bool) | V (s : slice) | Err.

Definition matches t v :=
  match t, v with
  | Word, W _ | Flag, B _ | View, V _ | ErrorTy, Err => true
  | _, _ => false
  end.

(* Absence means inactive. A present slot with None is uninitialized. *)
Definition frame := list (nat * option value).
Fixpoint find_slot (f : frame) l :=
  match f with
  | [] => None
  | (k,v)::rest => if Nat.eqb l k then Some v else find_slot rest l
  end.
Definition drop (f : frame) l := filter (fun p => negb (Nat.eqb l (fst p))) f.
Definition read_arg f x :=
  match x with
  | Copy l => match find_slot f l with Some v => v | None => None end
  | Int z => if ((-(2^63) <=? z) && (z <? 2^63))%Z then Some (W z) else None
  | BoolLit b => Some (B b)
  end.

Definition signature_ok g :=
  match params (interface g), result (interface g), locals g with
  | [(0,View);(1,Word)], Word, (Param,View)::(Param,Word)::ts =>
      Nat.ltb (outside_tag (interface g)) 256 &&
      forallb (fun d => match fst d with Temp => true | Param => false end) ts
  | _, _, _ => false
  end.

(* Events are internal proof observations, including the operands BEFORE
   a check or load can reject them. They do not escape from the function. *)
Inductive event :=
| Enter (b : nat)
| Measured (p : site) (s : slice)
| SetBool (p : site) (l : nat) (v : bool)
| Tested (p : site) (v : bool)
| Checking (p : site) (s : slice) (j : Z)
| Loading (p : site) (s : slice) (j : Z).

(* Share all local, typing and sequencing rules with an exhaustive validator.
   Continuations are delayed, in particular on the untaken side of a branch. *)
Record policy (A : Type) := Policy {
  invalid : A; exhausted : A; finish_call : outcome -> A;
  record_event : event -> A -> A;
  choose : bool -> (unit -> A) -> (unit -> A) -> A;
  probe : site -> slice -> Z -> (unit -> A) -> A;
  fetch : slice -> Z -> (Z -> A) -> A
}.
Arguments invalid {_}.
Arguments exhausted {_}.
Arguments finish_call {_}.
Arguments record_event {_}.
Arguments choose {_}.
Arguments probe {_}.
Arguments fetch {_}.

Section Interpreter.
Context {A : Type} (m : policy A) (g : graph) (input : slice) (index : Z).

Definition access_args f l x (k : slice -> Z -> A) :=
  match read_arg f (Copy l) with
  | Some (V s) =>
      match read_arg f x with Some (W j) => k s j | _ => invalid m end
  | _ => invalid m
  end.

Definition compare_args f x y cmp (k : value -> A) :=
  match read_arg f x with
  | Some (W i) =>
      match read_arg f y with Some (W j) => k (B (cmp i j)) | _ => invalid m end
  | _ => invalid m
  end.

Definition eval_rhs p f r (k : value -> A) :=
  match r with
  | Use x => match read_arg f x with Some v => k v | None => invalid m end
  | Less x y => compare_args f x y Z.ltb k
  | AtLeast x y => compare_args f x y (fun i j => Z.leb j i) k
  | Len l =>
      match read_arg f (Copy l) with
      | Some (V s) => record_event m (Measured p s) (k (W (count s)))
      | _ => invalid m
      end
  | MakeOutside => k Err
  | Indexed l x => access_args f l x (fun s j =>
      record_event m (Loading p s j) (fetch m s j (fun z => k (W z))))
  end.

Definition store_value p f l v (k : frame -> A) :=
  match nth_error (locals g) l, find_slot f l with
  | Some (_,t), Some _ =>
      if matches t v then
        let next := k ((l,Some v)::drop f l) in
        match v with B b => record_event m (SetBool p l b) next | _ => next end
      else invalid m
  | _, _ => invalid m
  end.

Definition begin_slot f l (k : frame -> A) :=
  match find_slot f l, nth_error (locals g) l with
  | None, Some (Temp,_) => k ((l,None)::f)
  | None, Some (Param,View) => k ((l,Some (V input))::f)
  | None, Some (Param,Word) => k ((l,Some (W index))::f)
  | _, _ => invalid m
  end.

Definition leave f x l (success : bool) :=
  match read_arg f x with
  | None => invalid m
  | Some v =>
      match nth_error (locals g) l, find_slot f l, drop f l with
      | Some (Temp,_), Some _, [] =>
          match success, v with
          | true, W z => finish_call m (Returned z)
          | false, Err => finish_call m Outside
          | _, _ => invalid m
          end
      | _, _, _ => invalid m
      end
  end.

Fixpoint steps b (code : rows) f (go : nat -> frame -> A) : A :=
  match code with
  | [] => invalid m
  | (slot,instr)::rest =>
      let p := (b,slot) in
      let next := fun f' => steps b rest f' go in
      match instr, rest with
      | Jump dst, [] => go dst f
      | Cond x t e, [] =>
          match read_arg f x with
          | Some (B v) => record_event m (Tested p v)
              (choose m v (fun _ => go t f) (fun _ => go e f))
          | _ => invalid m
          end
      | Success x l, [] => leave f x l true
      | Failure x l, [] => leave f x l false
      | Start l, _ => begin_slot f l next
      | End l, _ =>
          match find_slot f l with Some _ => next (drop f l) | None => invalid m end
      | Assign l r, _ => eval_rhs p f r (fun v => store_value p f l v next)
      | Bounds l x, _ => access_args f l x (fun s j =>
          record_event m (Checking p s j) (probe m p s j (fun _ => next f)))
      | _, _ => invalid m
      end
  end.

Fixpoint visit fuel b f :=
  match fuel with
  | 0 => exhausted m
  | S n =>
      match nth_error (blocks g) b with
      | Some code => record_event m (Enter b) (steps b code f (visit n))
      | None => invalid m
      end
  end.

Definition interpret :=
  if signature_ok g then visit (length (blocks g)) (entry g) [] else invalid m.
End Interpreter.

(* Trace with exactly one final observation. Only an explicit T01 can trap.
   An illegal element selection faults even if adjacent bytes are readable. *)
Inductive observation :=
| Completed (out : outcome) | Trapped (p : site) (j n : Z) | Stuck | Timeout.
Definition report := (list event * observation)%type.
Definition outside s j := ((j <? 0) || (count s <=? j))%Z.
Definition concrete h u : policy report :=
  Policy report ([],Stuck) ([],Timeout) (fun out => ([],Completed out))
    (fun e r => (e::fst r,snd r))
    (fun v t f => if v then t tt else f tt)
    (fun p s j k => if outside s j then ([],Trapped p j (count s)) else k tt)
    (fun s j k => if outside s j then ([],Stuck) else
       match element_load h u s j with Some z => k z | None => ([],Stuck) end).

Definition replay g h u s i := interpret (concrete h u) g s i.
Definition execute_graph g h u s i := snd (replay g h u s i).

(* Explore both arms with the actual slot state on each incoming edge.
   Dummy words are used only for typing. Ignore bounds and memory here.
   Return all visited block numbers and reject cycles or unreachable code. *)
Definition structural : policy (option (list nat)) :=
  Policy _ None None (fun _ => Some [])
    (fun e r => match e with Enter b => option_map (cons b) r | _ => r end)
    (fun _ t f => match t tt, f tt with
                  | Some l, Some r => Some (l ++ r) | _, _ => None end)
    (fun _ _ _ k => k tt) (fun _ _ k => k 0%Z).

Fixpoint ordered (minimum : nat) (code : rows) :=
  match code with
  | [] => true
  | (slot,_)::tail => Nat.leb minimum slot && ordered (S slot) tail
  end.
Definition validate g :=
  forallb (ordered 0) (blocks g) &&
  match interpret structural g (Slice (from_integer 8%Z) 0%Z) 0%Z with
  | Some seen => forallb (fun b => existsb (Nat.eqb b) seen) (seq 0 (length (blocks g)))
  | None => false
  end.
