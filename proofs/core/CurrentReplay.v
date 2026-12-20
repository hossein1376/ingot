(* Compare the same decoded callers with two independently imported sets
   of observations. Only the right side of replay consumes claims. *)
From Stdlib Require Import List Bool ZArith.
Require Import ReadAt Storage PhaseSyntax PhaseData PhaseFlow PhaseCheck PhaseTypes
  PhaseExec PhaseContracts PhaseLive PhaseResults PhaseControls
  PushTypes PushReplay PushExec PushRuns PushResults.
Require CurrentPhaseData.
Import ListNotations.
Open Scope nat_scope.
Module C := CurrentPhaseData.

Definition pushes := [C.push_between; C.push_before; C.push_through; C.push_len].
Definition bodies := [C.shared_len; C.pop_live; C.pop_after] ++ pushes.
Definition current := [C.shared_len_claims; C.pop_live_claims; C.pop_after_claims;
  C.push_between_claims; C.push_before_claims; C.push_through_claims; C.push_len_claims].
Definition frozen := map snd snapshots ++
  [push_between_claims; push_before_claims; push_through_claims; push_len_claims].

(* A shape restriction on this comparison. Reject multiple reservations,
   even if the first receiver has no further uses. The wire format relies
   on the exporter to distinguish implicit from explicit call syntax. *)
Definition single_receiver g :=
  let events := filter (fun o =>
    match o with
    | Assign _ (Borrow Exclusive _ _) | Call PopCall _ _ _ | Push _ _ _ _ => true
    | _ => false end) (map instr (concat (blocks g))) in
  match events with
  | [] => true
  | [Assign d (Borrow Exclusive true 0); Call PopCall (Move r) _ _]
  | [Assign d (Borrow Exclusive true 0); Push (Move r) _ _ _] =>
      match nth_error (locals g) d with
      | Some (Temp,Mut) => Nat.eqb d r
      | _ => false end
  | _ => false end.

Definition validate_current g :=
  single_receiver g && (supported g || push_supported g).

Theorem same_bodies :
  bodies = map fst snapshots ++ callers /\ forallb validate_current bodies = true.
Proof. vm_compute. split; reflexivity. Qed.

Theorem replay :
  map delayed bodies = current /\
  map (fun g => length (concat (points (delayed g)))) bodies = [68;75;78;65;69;68;41] /\
  length (flat_map (fun g => concat (points (delayed g))) bodies) = 464.
Proof. vm_compute. repeat split. Qed.

(* Locate every unactivated exclusive access in the frozen records.
   Transform just that access, retaining everything else at every point. *)
Definition reservation a :=
  match a with Access Request 0 Deref None _ _ => true | _ => false end.
Definition sites e :=
  flat_map (fun '(b,ps) => flat_map (fun p =>
    map (fun _ => (b,number p)) (filter reservation (accesses p))) ps)
    (combine (ids (points e)) (points e)).
Definition relax p :=
  Point (number p) (moves p) (origins p) (demand p) (live p)
    (map (fun a => if reservation a then Access Share 0 Deref None [] (location a)
                   else a) (accesses p)).
Theorem point_delta :
  map sites frozen = [[];[(8,6)];[(8,12)];[(4,5)];[(4,8)];[(4,5)];[(0,2)]] /\
  map tickets current = map tickets frozen /\
  map points current = map (fun e => map (map relax) (points e)) frozen.
Proof. vm_compute. repeat split. Qed.

(* Even the three cases with identical verdicts and no conflicts must
   reject the stale reservation access. shared_len has no reservation. *)
Theorem stale :
  delayed C.shared_len = shared_len_claims /\
  Forall2 (fun g e => delayed g <> e) (tl bodies) (tl frozen).
Proof.
  split; [vm_compute; reflexivity|].
  repeat constructor; intro H; apply (f_equal sites) in H; vm_compute in H; discriminate.
Qed.

Theorem decisions :
  let pop := Diagnostic E1102 (180,182) (115,117) (201,208) in
  let argument := Diagnostic E1102 (158,160) (108,110) (166,173) in
  let later := Diagnostic E1102 (158,160) (108,110) (213,220) in
  map accepted frozen = [true;false;true;false;true;false;true] /\
  map accepted current = [true;false;true;true;true;false;true] /\
  map reports frozen = [[];[pop];[];[argument];[];[argument];[]] /\
  map reports current = [[];[pop];[];[];[];[later];[]] /\
  map conflicts_of current =
    [[];[((8,8),Some 2,(0,E1102))];[];[];[];[((4,10),Some 1,(0,E1102))];[]].
Proof. vm_compute. repeat split. Qed.

(* Transfer the complete traces, hence shared_correct and after_correct,
   including out-of-range returns and the exact post-pop vector. *)
Theorem accepted_runs l i :
  simulate ActivationOnly C.shared_len l i = execute shared_len l i /\
  simulate ActivationOnly C.pop_after l i = execute pop_after l i.
Proof. split; reflexivity. Qed.

Theorem live_pop w l xs i :
  represented w l xs -> i64 i -> in_range xs i ->
  conflicts_of (delayed C.pop_live) = [((8,8),Some 2,(0,E1102))] /\
  observe (simulate ActivationOnly C.pop_live l i) = Denied (8,8).
Proof.
  intros R S I. split; [vm_compute; reflexivity|].
  exact (proj2 (live_rejected _ _ _ _ R S I)).
Qed.

Theorem push_runs g offer w l xs :
  In g pushes -> represented w l xs ->
  let e := delayed g in
  let t := PushExec.replay ActivationOnly g offer w l in
  if accepted e then result_ok g offer w l xs t
  else match xs with
       | [] => settlement t = (None,Done 0 l)
       | _::_ => exists p a rest, conflicts_of e = (p,a,(0,E1102))::rest /\
                                 settlement t = (None,Denied p)
       end.
Proof. exact (PushResults.correspondence g ActivationOnly offer w l xs). Qed.

Corollary through_denied offer w l x xs :
  represented w l (x::xs) ->
  reports (delayed C.push_through) = [Diagnostic E1102 (158,160) (108,110) (213,220)] /\
  settlement (PushExec.replay ActivationOnly C.push_through offer w l) = (None,Denied (4,10)).
Proof.
  intro R. split; [vm_compute; reflexivity|].
  change C.push_through with push_through.
  rewrite (proj2 (proj2 (rejected_runs offer _ _ _ _ R))). reflexivity.
Qed.

(* A distinct reservation, dropped before the first call. The original
   receiver is still pending. Do not rely on liveness of the new one. *)
Definition competing :=
  let g := C.pop_after in
  let h := Graph (name g) (methods g) (entry g)
                 (locals g ++ [(Temp,Mut)]) (blocks g) in
  splice h 8 13 0 [Start 21; Assign 21 (Borrow Exclusive true 0); Stop 21].

Example unsupported :
  supported competing = true /\ validate_current competing = false /\
  validate_current (splice C.push_between 4 5 1 []) = false /\
  validate_current (replace C.push_between 4 10 (Push (Copy 8) (Copy 9) 10 5)) = false /\
  validate_current (replace C.push_between 4 5 (Assign 8 (Borrow Exclusive false 0))) = false /\
  validate_current (splice C.push_between 4 9 0 [Stop 8]) = false /\
  validate_current (replace C.push_between 4 10 (Push (Move 8) (Copy 3) 10 5)) = false.
Proof. vm_compute. repeat split. Qed.
