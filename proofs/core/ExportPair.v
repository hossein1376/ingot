From Stdlib Require Import List ZArith Bool String.
Require Import ExportSyntax ExportExec.
Import ListNotations.
Open Scope nat_scope.

(* Structural equality includes the interface and every retained site and
   operand. Neither metadata nor a digest enters this decision. *)
Ltac derive_dec :=
  repeat first [apply Nat.eq_dec | apply Z.eq_dec | apply Bool.bool_dec
               | apply string_dec | apply list_eq_dec | decide equality].
Definition arg_dec (a b : arg) : {a = b} + {a <> b}.
Proof. derive_dec. Defined.
Definition op_dec (a b : op) : {a = b} + {a <> b}.
Proof. decide equality; try apply arg_dec; try apply Nat.eq_dec. derive_dec. Defined.
Definition graph_dec (a b : graph) : {a = b} + {a <> b}.
Proof.
  decide equality.
  - apply list_eq_dec, list_eq_dec. decide equality; [apply op_dec | apply Nat.eq_dec].
  - apply list_eq_dec. derive_dec.
  - apply Nat.eq_dec.
  - derive_dec.
Defined.
Definition claim_dec (a b : claim) : {a = b} + {a <> b}.
Proof. decide equality; try apply op_dec; derive_dec. Defined.

Definition numbered {A} (xs : list A) := combine (seq 0 (List.length xs)) xs.
Definition collect (p : op -> bool) g :=
  flat_map (fun '(b,code) =>
    map (fun '(n,o) => ((b,n),o)) (filter (fun row => p (snd row)) code))
    (numbered (blocks g)).
Definition checks := collect (fun o => match o with Bounds _ _ => true | _ => false end).
Definition loads := collect (fun o => match o with Assign _ (Indexed _ _) => true | _ => false end).

Definition same_site (p q : site) :=
  Nat.eqb (fst p) (fst q) && Nat.eqb (snd p) (snd q).

Definition edit g p (replacement : option op) :=
  let change_block := fun '(b,code) =>
    flat_map (fun '(n,o) =>
      if same_site p (b,n) then
        match replacement with Some r => [(n,r)] | None => [] end
      else [(n,o)]) code in
  Graph (interface g) (entry g) (locals g) (map change_block (numbered (blocks g))).

Definition erase (code : rows) :=
  filter (fun row => match snd row with Bounds _ _ => false | _ => true end) code.
Definition unchecked g :=
  Graph (interface g) (entry g) (locals g) (map erase (blocks g)).

Definition proposed g e :=
  match action e with
  | Removed => unchecked g
  | Retained => g
  end.

(* This deliberately narrow alignment rule requires identical syntax of
   the two accesses. Actual runtime identity still needs a trace proof. *)
Definition aligned g e :=
  match checks g, loads g with
  | [(p,Bounds s x)], [(q,Assign _ (Indexed t y))] =>
      same_site p (check_site e) && same_site q (load_site e) &&
      (if op_dec (Bounds s x) (check_op e) then true else false) &&
      Nat.eqb s t && (if arg_dec x y then true else false)
  | _, _ => false
  end.

Definition validate_pair a b e e' :=
  validate a && validate b && aligned a e &&
  (if claim_dec e e' then true else false) &&
  (if graph_dec b (proposed a e) then true else false).

Theorem exact_change a b e e' :
  validate_pair a b e e' = true ->
  validate a = true /\ validate b = true /\ aligned a e = true /\
  e = e' /\ b = proposed a e.
Proof.
  unfold validate_pair. rewrite !andb_true_iff.
  destruct (claim_dec e e'), (graph_dec b (proposed a e)); intuition discriminate.
Qed.

(* A reusable simulation for this grammar. A fault while evaluating a
   deleted operand would disappear, so explicitly exclude stuck originals.
   The bound premise refers to operands recorded before running T01. *)
Definition safe_probe e :=
  match e with Checking _ s j => outside s j = false | _ => True end.
Definition sim (a b : report) :=
  snd a <> Stuck -> Forall safe_probe (fst a) -> snd b = snd a.

Lemma sim_same r : sim r r.
Proof. unfold sim. auto. Qed.

Lemma sim_event h u e r r' :
  sim r r' ->
  sim (record_event (concrete h u) e r) (record_event (concrete h u) e r').
Proof.
  unfold sim. cbn. intros H Ok Trace. inversion Trace. auto.
Qed.

Section Removal.
Context (h : Storage.heap) (u : Storage.principal) (g : graph) (s : Slices.slice) (i : Z).
Local Abbreviation m := (concrete h u).
Local Abbreviation other := (unchecked g).

Ltac cases :=
  repeat first [apply sim_same | apply sim_event |
    match goal with
    | |- sim (match ?x with _ => _ end) _ => destruct x
    | |- sim (if ?x then _ else _) _ => destruct x
    end].

Lemma rhs_sim p f r k k' :
  (forall v, sim (k v) (k' v)) ->
  sim (eval_rhs m p f r k) (eval_rhs m p f r k').
Proof.
  intro K. destruct r; cbv beta iota delta [eval_rhs compare_args access_args];
    cases; try apply K.
  unfold concrete; cbn [fetch]. cases. apply K.
Qed.

Lemma block_sim b code go go' :
  (forall d f, sim (go d f) (go' d f)) ->
  forall f, sim (steps m g s i b code f go)
                (steps m other s i b (erase code) f go').
Proof.
  intro Go. induction code as [|[n op] rest IH]; intro f; [apply sim_same|].
  destruct op; cbn [erase filter snd steps].
  - unfold begin_slot. cbn [unchecked locals]. cases; apply IH.
  - cases; apply IH.
  - apply rhs_sim. intro v. unfold store_value. cbn [unchecked locals].
    cases; apply IH.
  - unfold access_args. destruct (read_arg f (Copy s0)) as [[| |view|]|];
      try (unfold sim; cbn; tauto).
    destruct (read_arg f x) as [[j| | |]|]; try (unfold sim; cbn; tauto).
    unfold sim. cbn [concrete record_event probe fst snd].
    intros Ok Trace. inversion Trace as [|? ? Bound Tail]; subst.
    cbn [safe_probe] in Bound. rewrite Bound in Ok, Tail |- *. now apply IH.
  - destruct rest; [apply Go|unfold sim; cbn; tauto].
  - destruct rest; [|unfold sim; cbn; tauto].
    cases. cbn [choose concrete]. cases; apply Go.
  - destruct rest; [apply sim_same|unfold sim; cbn; tauto].
  - destruct rest; [apply sim_same|unfold sim; cbn; tauto].
Qed.

Lemma visit_sim fuel :
  forall d f, sim (visit m g s i fuel d f) (visit m other s i fuel d f).
Proof.
  induction fuel as [|fuel IH]; intros d f; [apply sim_same|].
  cbn [visit unchecked blocks]. rewrite nth_error_map.
  destruct (nth_error (blocks g) d); [|apply sim_same].
  apply sim_event. apply block_sim. exact IH.
Qed.

Theorem erase_sim : sim (replay g h u s i) (replay other h u s i).
Proof.
  unfold replay, interpret. cbn [blocks entry unchecked]. rewrite length_map.
  change (signature_ok other) with (signature_ok g).
  destruct (signature_ok g); [apply visit_sim|apply sim_same].
Qed.
End Removal.

Theorem validated_preservation a b e e' h u s i out :
  validate_pair a b e e' = true ->
  execute_graph a h u s i = Completed out ->
  Forall safe_probe (fst (replay a h u s i)) ->
  execute_graph b h u s i = Completed out.
Proof.
  intros Pair Done Safe. destruct (exact_change _ _ _ _ Pair) as (_ & _ & _ & _ & ->).
  unfold proposed. destruct (action e); [|exact Done].
  rewrite <- Done. apply erase_sim; [|exact Safe].
  unfold execute_graph in Done. congruence.
Qed.
