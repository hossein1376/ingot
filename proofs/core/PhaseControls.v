(* Edits act on decoded data. Insertions get new slots. Source spans on
   synthetic rows are placeholders, never inputs to permission tests. *)
From Stdlib Require Import List ZArith.
Require Import Storage Loans ListGrowth ListLayout ListReceiver ListIssue ListBorrow
  ListReborrow PhaseSyntax PhaseData PhaseFlow PhaseTypes PhaseCheck PhaseExec
  PhaseContracts PhaseShared PhaseLive PhaseAfter.
Import ListNotations.
Open Scope nat_scope.

Definition renumber rs :=
  map (fun '(i,r) => Row i (instr r) (span r) (read_span r)) (combine (ids rs) rs).
Definition splice g b j count ops :=
  let rs := code_at g b in
  let fresh := map (fun o => Row 0 o (0,0) None) ops in
  let edited := renumber (firstn j rs ++ fresh ++ skipn (j+count) rs) in
  Graph (name g) (methods g) (entry g) (locals g)
    (firstn b (blocks g) ++ [edited] ++ skipn (S b) (blocks g)).
Definition replace g b j inst := splice g b j 1 [inst].
Definition two : words := Vector (Some (Backing 0 16)) 2 2 [Some 24%Z;Some 42%Z].
Definition one : words := Vector (Some (Backing 0 16)) 1 2 [Some 24%Z;None].

(* The original holder is dead. Only a copy into %21 is still demanded. *)
Definition alias :=
  let g := Graph (name pop_after) (methods pop_after) (entry pop_after)
    (locals pop_after ++ [(User,SliceTy)]) (blocks pop_after) in
  let h := splice g 8 5 0 [Start 21;Assign 21 (Use (Copy 4))] in
  splice h 9 0 0 [Assign 21 (Use (Copy 21));Stop 21].

Example alias_blocks :
  supported alias = true /\ held_at alias 8 14 0 = Some [21] /\
  issues alias = [((8,14),None,(0,E1102));((8,16),Some 2,(0,E1102))] /\
  observe (execute alias two 0) = Denied (8,14) /\
  observe (simulate ActivationOnly alias two 0) = Denied (8,16).
Proof. vm_compute. repeat split. Qed.

Definition no_load := replace pop_live 9 7 (Assign 19 (Use (Num 7))).
Definition no_use := splice no_load 9 5 1 [].
Example last_use :
  supported no_load = true /\ accepted (analyze no_load) = false /\
  held_at no_load 8 8 0 = Some [4] /\
  supported no_use = true /\ accepted (analyze no_use) = true /\
  held_at no_use 8 8 0 = Some [] /\ observe (execute no_use two 0) = Done 7 one.
Proof. vm_compute. repeat split. Qed.

Definition missing_from :=
  Graph (name pop_live) (map (fun s => Sig (callee s) (receiver s) (result s) false)
    (methods pop_live)) (entry pop_live) (locals pop_live) (blocks pop_live).
Example missing_dependency :
  held_at missing_from 8 8 0 = Some [] /\
  supported missing_from = false /\ execute missing_from two 0 = Stuck.
Proof. vm_compute. repeat split. Qed.

Example invalid_receivers :
  supported (replace pop_after 8 12 (Assign 18 (Borrow Exclusive true 4))) = false /\
  supported (replace pop_after 8 12 (Assign 18 (Borrow Exclusive false 0))) = false /\
  supported (replace pop_after 8 14 (Call PopCall (Copy 18) 19 9)) = false /\
  supported (replace pop_after 8 14 (Call PopCall (Move 0) 19 9)) = false.
Proof. vm_compute. repeat split. Qed.

Example stale_evidence :
  analyze no_use <> pop_live_claims /\ analyze alias <> pop_after_claims /\
  analyze pop_live <> Evidence true [] (tickets pop_live_claims) (points pop_live_claims).
Proof.
  repeat split; intro H; apply (f_equal accepted) in H; vm_compute in H; discriminate.
Qed.

Example suspended_parent :
  let q := method_window two Items in
  let parent := ListRef 0 1 in
  match issue_ref (new_receiver 0) Exclusive q with
  | Some b =>
    match reborrow b parent Shared 0 2 with
    | Some c =>
        read_count two b parent = Some 2 /\
        read_count two c parent = None /\
        read_count two c (next_ref b) = Some 2
    | None => False end
  | None => False end.
Proof. vm_compute. repeat split. Qed.

Example short_arm :
  execute shared_len two (-1) =
    Trace (Enter 0) (Trace (Enter 1) (Trace (Test (1,11) true)
      (Trace (Enter 5) (Trace (Enter 6) (Trace (Test (6,2) true)
        (Trace (Enter 2) (Done (-1) two))))))) /\
  observe (execute (replace shared_len 5 0 (Assign 8 (Use (Bit false)))) two (-1)) =
    Trap (8,7) (-1) 2 /\
  supported (splice shared_len 5 0 1 []) = false /\
  supported (splice shared_len 2 5 1 []) = false.
Proof. vm_compute. repeat split. Qed.

Example edges :
  observe (execute pop_after two 2) = Done (-1) two /\
  observe (execute pop_after empty_list 0) = Done (-1) empty_list /\
  observe (execute pop_after two 0) = Done 24 one /\
  observe (execute pop_after two 1) = Done 42 one /\
  observe (execute shared_len two 1) = Done 42 two /\
  observe (execute pop_after (Vector (storage_ref two) 2 2 [Some 24%Z;Some (-1)%Z]) 1) =
    Done (-1) one.
Proof. vm_compute. repeat split. Qed.

(* Keep the decision, diagnostics and all conflicts, but erase activation
   from the recorded access. Exact point equality still detects the lie. *)
Definition hide_activation p :=
  Point (number p) (moves p) (origins p) (demand p) (live p)
    (map (fun a => Access (act a) (base a) (through a) None (conflicts a)
      (location a)) (accesses p)).
Example stale_activation :
  let e := pop_live_claims in
  analyze pop_live <> Evidence (accepted e) (reports e) (tickets e)
    (map (map hide_activation) (points e)).
Proof.
  intro e. intro H.
  apply (f_equal (fun a => option_map accesses (nth_error (nth 8 (points a) []) 8))) in H.
  vm_compute in H. discriminate.
Qed.
