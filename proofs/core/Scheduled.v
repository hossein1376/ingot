(* Decorate a source flow with inferred loan endings. Ends on branch
   exits run before merging. Ends at branch entries can differ by arm. *)
From Stdlib Require Import List Bool ZArith Lia.
Require Import ReadAt Storage Loans Mutation Machine Frames CoreValues Checker
  JoinFacts JoinEffects JoinCheck JoinFlow LoopFacts LoopSolver Loops Backward Endings.
Import ListNotations.
Open Scope nat_scope.

Inductive block :=
| EmptyBlock (ends : endings)
| Execute (enter : endings) (c : command) (leave : endings)
| Follow (first second : block)
| Choose (x : local) (yes no : block).

Fixpoint source q :=
  match q with
  | EmptyBlock _ => Skip
  | Execute _ c _ => One c
  | Follow a b => Seq (source a) (source b)
  | Choose x a b => Fork x (source a) (source b)
  end.

Definition in_scope width c :=
  forallb (fun x => x <? width) (operands c) &&
  match destination c with Some d => d <? width | None => true end.

Fixpoint schedule width p out G : option (block * summary) :=
  match p with
  | Skip =>
      let '(es,H) := prepare width out G in Some (EmptyBlock es,H)
  | One c =>
      if in_scope width c then
        let '(enter,H) := prepare width (before_command c out) G in
        match rank_transfer H c with
        | Some B =>
            let '(leave,T) := prepare width out B in Some (Execute enter c leave,T)
        | None => None
        end
      else None
  | Seq l r =>
      match schedule width l (before_flow r out) G with
      | Some (a,H) =>
          match schedule width r out H with
          | Some (b,T) => Some (Follow a b,T)
          | None => None
          end
      | None => None
      end
  | Fork x l r =>
      if (x <? width) && allowed (G x) number_only then
        match schedule width l out G, schedule width r out G with
        | Some (a,A), Some (b,B) => Some (Choose x a b,merge A B)
        | _, _ => None
        end
      else None
  end.

Fixpoint run_block w r q : option (world * registers) :=
  match q with
  | EmptyBlock es => option_map (fun t => (t,r)) (run_ends w r es)
  | Execute enter c leave =>
      match run_ends w r enter with
      | Some u =>
          match run_command u r c with
          | Some (t,v) => option_map (fun m => (m,v)) (run_ends t v leave)
          | None => None
          end
      | None => None
      end
  | Follow l h =>
      match run_block w r l with Some (t,v) => run_block t v h | None => None end
  | Choose x l h =>
      match r x with
      | Some (Number z) =>
          if Z.eqb z 0 then run_block w r l else run_block w r h
      | _ => None
      end
  end.

Theorem schedule_erases width p out G q H :
  schedule width p out G = Some (q,H) -> source q = p.
Proof.
  revert out G q H. induction p as [|c|l L r R|x l L r R];
    intros out G q H E; cbn [schedule] in E.
  - destruct (prepare _ _ _). now injection E as <- _.
  - destruct (in_scope _ _); [|discriminate]. destruct (prepare _ _ _).
    destruct (rank_transfer _ _); [|discriminate]. destruct (prepare _ _ _).
    now injection E as <- _.
  - destruct (schedule _ l _ _) as [[a A]|] eqn:Y; [|discriminate].
    destruct (schedule _ r _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as <- _. cbn [source]. now rewrite (L _ _ _ _ Y), (R _ _ _ _ N).
  - destruct (_ && _); [|discriminate].
    destruct (schedule _ l _ _) as [[a A]|] eqn:Y; [|discriminate].
    destruct (schedule _ r _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as <- _. cbn [source]. now rewrite (L _ _ _ _ Y), (R _ _ _ _ N).
Qed.

Theorem schedule_sound D width p out G q H :
  schedule width p out G = Some (q,H) -> authorized_by run_block D G q H.
Proof.
  revert out G q H. induction p as [|c|l L h R|x l L h R];
    intros out G q H E w r M; cbn [schedule] in E.
  - destruct (prepare _ _ _) as [es A] eqn:P. injection E as <- <-.
    destruct (endings_sound _ _ _ _ _ _ _ _ M P) as (t & X & S & V).
    exists t,r. cbn [run_block]. now rewrite X.
  - destruct (in_scope _ _); [|discriminate].
    destruct (prepare _ _ _) as [enter A] eqn:P.
    destruct (rank_transfer _ _) as [B|] eqn:K; [|discriminate].
    destruct (prepare width out B) as [leave T] eqn:J. injection E as <- <-.
    destruct (endings_sound _ _ _ _ _ _ _ _ M P) as (u & Enter & S & U).
    destruct (rank_transfer_sound _ _ _ _ _ _ U K) as (t & v & Run & Z & V).
    destruct (endings_sound _ _ _ _ _ _ _ _ V J) as (m & Leave & Y & W).
    exists m,v. split; [cbn [run_block]; now rewrite Enter, Run, Leave|].
    exact (conj (steps_compose _ _ _ S (steps_compose _ _ _ Z Y)) W).
  - destruct (schedule _ l _ _) as [[a A]|] eqn:Y; [|discriminate].
    destruct (schedule _ h _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as <- <-. destruct (L _ _ _ _ Y _ _ M) as (t & v & Run & S & V).
    destruct (R _ _ _ _ N _ _ V) as (u & z & More & T & W).
    exists u,z. cbn [run_block]. rewrite Run. exact (conj More (conj (steps_compose _ _ _ S T) W)).
  - destruct (_ && _) eqn:C; [|discriminate]. apply andb_true_iff in C as [_ C].
    destruct (schedule _ l _ _) as [[a A]|] eqn:Y; [|discriminate].
    destruct (schedule _ h _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as <- <-. destruct (rank_number _ _ _ _ _ M C) as (z & Z & _).
    cbn [run_block]. rewrite Z. destruct (Z.eqb z 0).
    + destruct (L _ _ _ _ Y _ _ M) as (t & v & Run & S & V).
      exists t,v. exact (conj Run (conj S (represent_more _ _ _ _ _ (merge_left A B) V))).
    + destruct (R _ _ _ _ N _ _ M) as (t & v & Run & S & V).
      exists t,v. exact (conj Run (conj S (represent_more _ _ _ _ _ (merge_right A B) V))).
Qed.

(* Each predecessor gets its own cleanup before the join. No temporary
   with a nonempty holder path survives unless demanded by the suffix. *)
Lemma prepare_retained width out A es H :
  prepare width out A = (es,H) -> retained out H.
Proof.
  intros E x i p n s I. assert (B : holder H x i p) by (exists n,s; exact I).
  now apply (endings_preserve_holders _ _ _ _ _ _ _ _ E) in B as [_ B].
Qed.

Theorem schedule_retained width p out G q H :
  schedule width p out G = Some (q,H) -> retained out H.
Proof.
  revert out G q H. induction p as [|c|l L r R|x l L r R];
    intros out G q H E; cbn [schedule] in E.
  - destruct (prepare _ _ _) as [es A] eqn:P. injection E as _ <-.
    exact (prepare_retained _ _ _ _ _ P).
  - destruct (in_scope _ _); [|discriminate]. destruct (prepare _ _ _).
    destruct (rank_transfer _ _) as [B|]; [|discriminate].
    destruct (prepare _ _ _) as [es A] eqn:P. injection E as _ <-.
    exact (prepare_retained _ _ _ _ _ P).
  - destruct (schedule _ l _ _) as [[a A]|]; [|discriminate].
    destruct (schedule _ r _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as _ <-. exact (R _ _ _ _ N).
  - destruct (_ && _); [|discriminate].
    destruct (schedule _ l _ _) as [[a A]|] eqn:Y; [|discriminate].
    destruct (schedule _ r _ _) as [[b B]|] eqn:N; [|discriminate].
    injection E as _ <-. intros z i p n s I.
    apply merge_cases in I as [I|I]; [eapply (L _ _ _ _ Y)|eapply (R _ _ _ _ N)]; exact I.
Qed.
