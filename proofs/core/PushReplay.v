From Stdlib Require Import List ZArith.
Require Import PhaseSyntax PhaseData PhaseFlow PhaseCheck PushTypes.
Import ListNotations.
Open Scope nat_scope.

Theorem between_claims : analyze push_between = push_between_claims.
Proof. vm_compute. reflexivity. Qed.
Theorem before_claims : analyze push_before = push_before_claims.
Proof. vm_compute. reflexivity. Qed.
Theorem through_claims : analyze push_through = push_through_claims.
Proof. vm_compute. reflexivity. Qed.
Theorem len_claims : analyze push_len = push_len_claims.
Proof. vm_compute. reflexivity. Qed.

Definition callers := [push_between;push_before;push_through;push_len].

Theorem checked_paths :
  map push_supported callers = [true;true;true;true] /\
  map (fun g => length (concat (points (analyze g)))) callers = [65;69;68;41] /\
  length (flat_map (fun g => concat (points (analyze g))) callers) = 243.
Proof. vm_compute. repeat split. Qed.

Theorem decision_table :
  map issues callers =
    [[((4,5),None,(0,E1102))]; [];
     [((4,5),None,(0,E1102)); ((4,10),Some 1,(0,E1102))]; []] /\
  map (fun g => conflicts_of (delayed g)) callers =
    [[]; []; [((4,10),Some 1,(0,E1102))]; []] /\
  map (fun g => accepted (analyze g)) callers = [false;true;false;true] /\
  map (fun g => accepted (delayed g)) callers = [true;true;false;true].
Proof. vm_compute. repeat split. Qed.

Theorem between_window :
  held_at push_between 4 5 0 = Some [3] /\
  live_at push_between 4 8 = Some [(0,false,(166,173));(1,false,(158,201))] /\
  option_map (fun p => (demand p,origin_of (origins p) 3,origin_of (origins p) 9))
    (point_at push_between 4 9) = Some ([8;9],[LoanId 0;ParamId 0;Inner 0],[]) /\
  live_at push_between 4 10 = Some [(1,true,(158,201))] /\
  option_map accesses (point_at push_between 4 10) =
    Some [Access Consume 8 Direct None [] (158,201);
          Access Read 9 Direct None [] (158,201);
          Access Request 0 Deref (Some 1) [] (158,160)].
Proof. vm_compute. repeat split. Qed.

Theorem contrasting_windows :
  live_at push_before 4 7 = Some [] /\
  live_at push_through 4 10 = Some [(0,false,(213,220));(1,true,(158,201))] /\
  reports (analyze push_through) = [Diagnostic E1102 (158,160) (108,110) (166,173)] /\
  reports (delayed push_through) = [Diagnostic E1102 (158,160) (108,110) (213,220)] /\
  live_at push_len 0 6 = Some [(0,false,(97,141));(1,false,(97,141))] /\
  live_at push_len 1 0 = Some [(0,false,(97,141))] /\
  live_at push_len 1 3 = Some [(0,true,(97,141))].
Proof. vm_compute. repeat split. Qed.
