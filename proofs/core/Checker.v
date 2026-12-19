(* A typed operation and a separate evaluator. No instruction can name
   an allocation ID, an address or a loan ID. *)
From Stdlib Require Import List ZArith Bool Lia.
Require Import ReadAt Storage Loans Machine Frames CoreValues.
Import ListNotations.
Open Scope Z_scope.

Inductive instruction :=
| Literal (d : local) (z : Z)
| Move (d : local) (src : place)
| Copy (d : local) (src : place)
| Borrow (d : local) (m : mode) (src : place)
| Assign (dst : place) (x : local).

Definition defines i :=
  match i with
  | Literal d _ | Move d _ | Copy d _ | Borrow d _ _ => Some d
  | Assign _ _ => None
  end.
Definition uses i :=
  match i with
  | Literal _ _ => []
  | Move _ p | Copy _ p | Borrow _ _ p => [root_of p]
  | Assign p x => [root_of p; x]
  end.

Definition infer (G : context) n s i : option (context * nat * chain) :=
  let bind d t := Some (set_local G d (Some t), n, s) in
  match i with
  | Literal d z => if (-(2^63) <=? z) && (z <? 2^63) then bind d Scalar else None
  | Move d (Local x) =>
      match G x with
      | Some t => if movable t s
                  then Some (set_local (set_local G x None) d (Some t), n, s)
                  else None
      | None => None
      end
  | Copy d (Local x) =>
      match G x with
      | Some t => if copyable t then bind d t else None
      | None => None
      end
  | Copy d (Through x) =>
      match G x with
      | Some (View p) => if readable p s then bind d Scalar else None
      | _ => None
      end
  | Borrow d m (Through x) =>
      match G x with
      | Some (View p) =>
          if current p s && (sharedb m || negb (sharedb (kind p)))
          then let child := (n,m)::s in
               Some (set_local G d (Some (View child)), S n, child)
          else None
      | _ => None
      end
  | Assign (Through y) x =>
      match G y, G x with
      | Some (View p), Some Scalar =>
          if current p s && negb (sharedb (kind p)) then Some (G,n,s) else None
      | _, _ => None
      end
  | _ => None
  end.

(* Definitions require a free local. Assign updates the word in memory. *)
Definition check_op G n s i :=
  match defines i with
  | Some d => match G d with Some _ => None | None => infer G n s i end
  | None => infer G n s i
  end.

Definition eval_op w (r : registers) i : option (world * registers) :=
  let bind d v := Some (w, set_local r d (Some v)) in
  match i with
  | Literal d z => bind d (Number z)
  | Move d (Local x) =>
      match r x with
      | Some v => Some (w, set_local (set_local r x None) d (Some v))
      | None => None
      end
  | Copy d (Local x) =>
      match r x with Some v => bind d v | None => None end
  | Copy d (Through x) =>
      match r x with
      | Some (Handle k a u) =>
          match read_word w k u a with Some z => bind d (Number z) | None => None end
      | _ => None
      end
  | Borrow d m (Through x) =>
      match r x with
      | Some (Handle k a u) =>
          match acquire w k a u m with
          | Some (t,j) => Some (t, set_local r d (Some (Handle k a j)))
          | None => None
          end
      | _ => None
      end
  | Assign (Through y) x =>
      match r y, r x with
      | Some (Handle k a u), Some (Number v) =>
          option_map (fun t => (t,r)) (perform w k u (Store a v))
      | _, _ => None
      end
  | _ => None
  end.

Theorem instruction_sound w k a n s G r i G' n' s' :
  matches w k a n s G r -> check_op G n s i = Some (G',n',s') ->
  exists t r', eval_op w r i = Some (t,r') /\ steps w t /\ matches t k a n' s' G' r'.
Proof.
  intros [F D A] Check.
  assert (E : infer G n s i = Some (G',n',s')).
  { unfold check_op in Check. destruct (defines i) as [d|]; [destruct (G d)|];
      try discriminate; assumption. }
  clear Check. destruct i as [d z|d [x|x]|d [x|x]|d m [x|x]|[y|y] x];
    cbn [infer] in E; try discriminate; cbn [eval_op].
  - destruct (_ && _) eqn:B; [|discriminate]. injection E as <- <- <-.
    rewrite andb_true_iff, Z.leb_le, Z.ltb_lt in B.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    constructor; [exact F|apply bind_disciplined; [exact D|exact I]|].
    apply bind_agrees; [exact A|now constructor].
  - destruct (G x) as [t|] eqn:X; [|discriminate].
    destruct (movable t s); [|discriminate]. injection E as <- <- <-.
    destruct (A _ _ X) as [v [V H]]. rewrite V.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    constructor; [exact F|exact (move_disciplined _ _ _ _ _ D X)|].
    apply bind_agrees; [now apply clear_agrees|exact H].
  - destruct (G x) as [t|] eqn:X; [|discriminate].
    destruct (copyable t) eqn:C; [|discriminate]. injection E as <- <- <-.
    destruct (A _ _ X) as [v [V H]]. rewrite V.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    constructor; [exact F|apply bind_disciplined; [exact D|exact (copy_admissible _ _ _ _ D X C)]|].
    now apply bind_agrees.
  - destruct (G x) as [[|p]|] eqn:X; try discriminate.
    destruct (readable p s) eqn:R; [|discriminate]. injection E as <- <- <-.
    destruct (frame_read _ _ _ _ _ _ F (readable_usable _ _ _ _ D X R)) as (z & Read & Z).
    rewrite (lookup_view _ _ _ _ _ _ A X), Read.
    eexists. eexists. split; [reflexivity|]. split; [constructor|].
    constructor; [exact F|apply bind_disciplined; [exact D|exact I]|].
    apply bind_agrees; [exact A|now constructor].
  - destruct (G x) as [[|p]|] eqn:X; try discriminate.
    destruct (_ && _) eqn:C; [|discriminate]. injection E as <- <- <-.
    apply andb_true_iff in C as [P M]. apply current_eq in P. subst p.
    assert (N : m = Exclusive -> kind s = Exclusive).
    { intro H. rewrite H in M. destruct (kind s); [discriminate|reflexivity]. }
    destruct (frame_lend _ _ _ _ _ _ F N) as (t & L & Ft & Q).
    rewrite (lookup_view _ _ _ _ _ _ A X), L.
    eexists. eexists. split; [reflexivity|]. split; [exact Q|].
    constructor; [exact Ft|now apply extend_disciplined|].
    apply bind_agrees; [exact A|exact (view_value k a ((n,m)::s))].
  - destruct (G y) as [[|p]|] eqn:Y; try discriminate.
    destruct (G x) as [[|q]|] eqn:X; try discriminate.
    destruct (_ && _) eqn:C; [|discriminate]. injection E as <- <- <-.
    apply andb_true_iff in C as [P M]. apply current_eq in P. subst p.
    assert (N : kind s = Exclusive) by (destruct (kind s); [discriminate|reflexivity]).
    destruct (lookup_word _ _ _ _ _ A X) as (v & V & Z).
    destruct (frame_store _ _ _ _ _ _ F N Z) as (t & L & Ft & Q).
    rewrite (lookup_view _ _ _ _ _ _ A Y), V, L.
    exists t, r. split; [reflexivity|]. split; [exact Q|now constructor].
Qed.
