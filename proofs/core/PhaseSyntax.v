(* ingot.borrow.v1. Fixed caller ABI and nominal List[i64,Heap].
   Sole place projection is a dereference, including indexed accesses
   in the analysis (the executable operation keeps the actual index). *)
From Stdlib Require Import List ZArith String.
Require Import Storage.
Import ListNotations.

Definition pos := (nat * nat)%type.
Inductive ty := Mut | Ref | SliceTy | I64 | Flag | Opt.
Inductive kind := Param | Temp | User.
Inductive method := ItemsCall | LenCall | PopCall.
Record signature := Sig {
  callee : method; receiver : ty; result : ty; from_self : bool
}.
Inductive arg := Copy (n : nat) | Move (n : nat) | Num (z : Z) | Bit (b : bool).
Inductive rhs :=
| Use (a : arg) | Less (x y : arg) | Geq (x y : arg)
| Borrow (m : mode) (two : bool) (root : nat) | Indexed (view : nat) (x : arg).
Inductive op :=
| Start (n : nat) | Stop (n : nat) | Assign (n : nat) (r : rhs)
| CheckAt (view : nat) (x : arg) | Discard (x : arg)
| Jump (b : nat) | Branch (x : arg) (t f : nat)
| Call (name : method) (a : arg) (dest next : nat)
| Return (a : arg) (cleanup : option nat).
Record row := Row { slot : nat; instr : op; span : pos; read_span : option pos }.
Record graph := Graph {
  name : string; methods : list signature; entry : nat;
  locals : list (kind * ty); blocks : list (list row)
}.

(* Separate comparison targets. Unsupported diagnostic shapes are refused. *)
Inductive origin := LoanId (k : nat) | ParamId (p : nat) | Inner (p : nat).
Inductive status := Init | Moved | Maybe.
Inductive action := Share | Request | Read | Consume | Write | EndSlot.
Inductive code := E1101 | E1102 | E1103 | E1104 | E1105.
Record ticket := Ticket {
  key : nat; creation : pos; within_row : nat; root : nat; deref : bool;
  requested : mode; reserved : bool; on_local : bool; source : pos
}.
Record access := Access {
  act : action; base : nat; through : bool; activation : option nat;
  conflicts : list (nat * code); location : pos
}.
Definition active := (nat * bool * pos)%type.
Record point := Point {
  number : nat; moves : list (nat * status); origins : list (nat * list origin);
  demand : list nat; live : list active; accesses : list access
}.
Record diagnostic := Diagnostic {
  error : code; primary : pos; borrowed : pos; later_use : pos
}.
Record evidence := Evidence {
  accepted : bool; reports : list diagnostic; tickets : list ticket;
  points : list (list point)
}.
