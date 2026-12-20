(* Run the v2 operations. Reuse the reservation, view, scalar, items and
   len rules. Keep the heap transition in the trace, including refusal.
   Neither admission policy consults checker evidence or static verdicts. *)
From Stdlib Require Import List ZArith Bool.
Require Import Storage Machine ListLayout ListGrowth ListPush ListReceiver ListEnd
  ListBorrow ListGuard ListHolders PhaseSyntax PhaseFlow PhaseExec PushTypes.
Import ListNotations.
Open Scope nat_scope.

Definition word_layout := Layout 8 8.
Definition release_pending b h :=
  match resolve b h with
  | Some (Shared,_) => end_ref b h
  | _ => None end.
Definition submit p f b l offer w a x d
    (go : frame -> receiver_state -> world -> words -> run) :=
  match a,eval f a,eval f x with
  | Move n,Some (Pending h),Some (Word z) =>
    Trace (Activate p h)
      (match release_pending b h with
       | Some c =>
         match owner_push c offer w word_layout l z with
         | Some r =>
             let resume := fun v =>
               go (put (erase f n) d (ResultTag v)) c (push_world r) (push_list r) in
             Trace (Pushed r) (match alloc_fail r with None => resume 0 | Some _ => resume 1 end)
         | None => if idle_receiver c then Stuck else Denied p end
       | None => Denied p end)
  | _,_,_ => Stuck end.

Fixpoint rows policy offer q (rs : list (row * needs)) f book w l
    (go : nat -> frame -> receiver_state -> world -> words -> run) :=
  match rs with
  | [] => Stuck
  | (r,need)::tail =>
    let p := (q,slot r) in
    let next := fun f' b' => rows policy offer q tail f' b' w l go in
    match trim book (binding f) (map fst need) with
    | None => Stuck
    | Some b =>
      match instr r with
      | Start 0 => next (put f 0 Input) b
      | Start n | Stop n => next (erase f n) b
      | Assign d (Size v) =>
          match lookup v f with
          | Some (View h) =>
              match resolve b h with
              | Some (Shared,a) => next (put f d (Word (Z.of_nat (slot_count a)))) b
              | _ => Stuck end
          | _ => Stuck end
      | Assign d (TagOf n) =>
          match lookup n f with
          | Some (ResultTag v) => next (put f d (ByteTag v)) b
          | _ => Stuck end
      | Assign d (Use (Payload n 0)) =>
          match lookup n f with
          | Some (ResultTag 0) => next (put (erase f n) d UnitValue) b
          | _ => Stuck end
      | Assign d v => assign policy p f b l d v next
      | Discard (Payload n 1) =>
          match lookup n f with
          | Some (ResultTag 1) => next (erase f n) b
          | _ => Stuck end
      | Discard _ => Stuck
      | Variant n v holds =>
          match lookup n f with
          | Some (ResultTag i) => if Bool.eqb holds (Nat.eqb i v) then next f b else Stuck
          | _ => Stuck end
      | CheckAt v a => via_view f b v a (fun h i n =>
          Trace (Bounds p h i n) (if bad i n then Trap p i n else next f b))
      | Call m a d t => invoke p f b l m a d (fun f' b' => go t f' b' w)
      | Push a x d t => submit p f b l offer w a x d (go t)
      | Switch a cases d => match eval f a with
          | Some (ByteTag v) => go (choose cases d v) f b w l
          | _ => Stuck end
      | Jump t => go t f b w l
      | Branch a t e => match eval f a with
          | Some (FlagVal v) => Trace (Test p v) (if v then go t f b w l else go e f b w l)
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
Fixpoint walk policy offer g fuel q f b w l :=
  match fuel with
  | 0 => Timeout
  | S n => Trace (Enter q)
      (rows policy offer q (combine (code_at g q) (uses_at g q)) f b w l
        (walk policy offer g n))
  end.
Definition replay policy g offer w l :=
  if push_supported g then walk policy offer g (length (blocks g)) (entry g)
    [] (new_receiver 0) w l
  else Stuck.
