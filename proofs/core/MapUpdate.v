(* Dense entries retain their actual keys A. K is their equality class,
   which a borrowed query may also denote. *)
From Stdlib Require Import List Arith Lia Sorting.Permutation.
Require Import ListSlots ListTakeSlots MapIndex MapInsert.
Import ListNotations.

Lemma scan_agree (f g : nat -> bool) t path :
  (forall j, f j = g j) -> scan f t path = scan g t path.
Proof.
  intro Same. induction path as [|i rest IH]; cbn [scan]; [reflexivity|].
  destruct (t i) as [j|]; [now rewrite Same, IH|reflexivity].
Qed.

Section Update.
Context {A V K : Type} (view : A -> K) (hash : K -> nat)
  (eq : forall a b : K, {a = b} + {a <> b}).
Implicit Types (xs ys pre post : list (A * V)) (b : header) (k : K) (v : V).

Definition key (e : A * V) := view (fst e).
Local Abbreviation ok := (valid key hash eq).
Definition search b xs k := probe key hash eq (width b) xs (cells b) k.

Theorem entry_at b xs i :
  ok b xs -> i < length xs ->
  exists a v, nth_error xs i = Some (a,v) /\
    nth_error (slot_image xs (cap b)) i = Some (Some (a,v)).
Proof.
  intros [[C _] _] L. rewrite slot_at_index, (proj2 (Nat.ltb_lt _ _) L) by exact C.
  destruct (nth_error xs i) as [[a v]|] eqn:J; [eauto|apply nth_error_None in J; lia].
Qed.

(* The borrowed query has its own digest and comparison against stored keys. *)
Definition borrowed b xs digest (same : A -> bool) :=
  scan (fun j => match nth_error xs j with
                 | Some (a,_) => if digest =? hash (view a) then same a else false
                 | None => false end)
       (cells b) (walk (width b) digest).

Theorem borrowed_search b xs k digest same :
  digest = hash k -> (forall a, same a = true <-> k = view a) ->
  borrowed b xs digest same = search b xs k.
Proof.
  intros -> Law. unfold borrowed, search, probe. apply scan_agree.
  intro j. unfold matches. destruct (nth_error xs j) as [[a v]|]; [|reflexivity].
  unfold key. cbn [fst]. destruct (hash k =? hash (view a)); [|reflexivity].
  specialize (Law a). destruct (eq k (view a)); destruct (same a); intuition congruence.
Qed.

(* Only keys affect probing. Lift their pointwise equality to the
   representation invariant without assuming function extensionality. *)
Theorem same_keys b xs ys :
  ok b xs -> map key xs = map key ys ->
  ok b ys /\ forall k, search b xs k = search b ys k.
Proof.
  intros [F I] Keys.
  assert (At : forall j, option_map key (nth_error xs j) = option_map key (nth_error ys j)).
  { intro j. now rewrite <- !nth_error_map, Keys. }
  assert (P : forall k, search b xs k = search b ys k).
  { intro k. unfold search, probe. apply scan_agree. intro j. specialize (At j).
    unfold matches. destruct (nth_error xs j), (nth_error ys j); try discriminate;
      [injection At as H; now rewrite H|reflexivity]. }
  split; [|exact P]. split.
  - apply (f_equal (@length K)) in Keys. rewrite !length_map in Keys. now rewrite <- Keys.
  - constructor.
    + intros i j T. destruct (reached _ _ _ _ _ _ I _ _ T) as [B [e [J R]]].
      split; [exact B|]. specialize (At j). rewrite J in At.
      destruct (nth_error ys j) as [y|] eqn:Y; [|discriminate]. injection At as H.
      exists y. split; [reflexivity|]. unfold search in P. now rewrite <- H, <- P.
    + intros j y Y. specialize (At j). rewrite Y in At.
      destruct (nth_error xs j) as [x|] eqn:X; [|discriminate].
      exact (covered _ _ _ _ _ _ I _ _ X).
Qed.

(* Split the specification at the dense index returned by the probe.
   The prefix and suffix describe order, not temporary allocations. *)
Definition focus b xs k :=
  match search b xs k with
  | Some i =>
      match cells b i with
      | Some j => match skipn j xs with
                  | e::post => Some (firstn j xs,e,post)
                  | [] => None end
      | None => None end
  | None => None end.

Theorem focus_exact b xs k :
  ok b xs ->
  match focus b xs k with
  | Some (pre,e,post) => xs = pre ++ e::post /\ key e = k
  | None => ~ In k (map key xs)
  end.
Proof.
  intro W. unfold focus, search. destruct (in_dec eq k (map key xs)) as [D|D].
  - apply in_map_iff in D as [e [<- Y]]. destruct (In_nth_error _ _ Y) as [j J].
    destruct (lookup_hit _ _ _ _ _ _ _ _ (proj2 W) J) as (i & _ & P & T).
    rewrite P, T. destruct (nth_error_split _ _ J) as (pre & post & -> & <-).
    rewrite firstn_app, skipn_app, firstn_all, skipn_all, Nat.sub_diag. cbn.
    now rewrite app_nil_r.
  - destruct (lookup_miss _ _ _ _ _ _ W D) as [[_ P]|(i & P & _ & T)].
    + now rewrite P.
    + now rewrite P, T.
Qed.

Definition remove b xs k :=
  match focus b xs k with
  | None => Some (b,xs,None)
  | Some (pre,e,post) =>
      let ys := pre ++ post in
      option_map (fun it => (Header (cap b) (width b) (snd it),ys,Some e))
                 (rebuild key hash (width b) ys)
  end.

Definition back (out : option (A * V)) := match out with Some e => [e] | None => [] end.

Theorem remove_exact b xs k :
  ok b xs ->
  exists c ys out, remove b xs k = Some (c,ys,out) /\
    cap c = cap b /\ width c = width b /\ ok c ys /\ ~ In k (map key ys) /\
    Permutation xs (ys ++ back out) /\
    match out with
    | None => c = b /\ ys = xs
    | Some e => key e = k /\ exists pre post,
        xs = pre ++ e::post /\ ys = pre ++ post /\
        take_slot (close_gap ShiftDown (length post)) (length pre) (slot_image xs (cap b)) =
          Some (e,slot_image ys (cap b))
    end.
Proof.
  intro W. pose proof (focus_exact _ _ k W) as F. unfold remove.
  destruct (focus b xs k) as [[[pre e] post]|].
  - destruct F as [-> <-]. destruct W as [[C L] I].
    pose proof (unique_keys _ _ _ _ _ _ I) as D. rewrite map_app in D. cbn [map] in D.
    destruct (NoDup_remove _ _ _ D) as [U Gone]. rewrite <- map_app in U, Gone.
    assert (N : length (pre ++ post) < length (pre ++ e::post)) by
      (rewrite !length_app; cbn [length]; lia).
    pose proof (half_le (width b)) as Limit.
    destruct (rehash key hash eq (width b) _ U ltac:(lia)) as [t [Run R]].
    rewrite Run. eexists. eexists. eexists. split; [reflexivity|].
    split; [reflexivity|]. split; [reflexivity|]. split.
    + split; [unfold fits; cbn [cap width]; lia|exact R].
    + split; [exact Gone|]. split; [exact (take_partition ShiftDown pre e post)|].
      split; [reflexivity|]. exists pre,post. repeat split.
      exact (take_slot_exact ShiftDown pre e post _ C).
  - exists b,xs,None. cbn [back]. rewrite app_nil_r. auto 10.
Qed.

(* true returns the displaced value, false returns the unused argument. *)
Definition replace b xs k v :=
  match focus b xs k with
  | None => (false,xs,v)
  | Some (pre,(a,old),post) => (true,pre ++ (a,v)::post,old)
  end.

Theorem replace_exact b xs k v :
  ok b xs ->
  let '(hit,ys,out) := replace b xs k v in
  ok b ys /\ (forall q, search b xs q = search b ys q) /\
  map fst xs = map fst ys /\ Permutation (map snd xs ++ [v]) (map snd ys ++ [out]) /\
  if hit then exists pre a post, view a = k /\ xs = pre ++ (a,out)::post /\
    ys = pre ++ (a,v)::post
  else ~ In k (map key xs) /\ ys = xs /\ out = v.
Proof.
  intro W. pose proof (focus_exact _ _ k W) as F. unfold replace.
  destruct (focus b xs k) as [[[pre [a old]] post]|].
  - destruct F as [-> K0].
    destruct (same_keys _ _ (pre ++ (a,v)::post) W ltac:(now rewrite !map_app)) as [Y P].
    split; [exact Y|]. split; [exact P|]. rewrite !map_app. split; [reflexivity|].
    split; [|exists pre,a,post; auto].
    rewrite <- !app_assoc. apply Permutation_app_head. cbn [map snd app].
    transitivity (old::v::map snd post).
    + apply perm_skip. symmetry. apply Permutation_cons_append.
    + transitivity (v::old::map snd post); [apply perm_swap|].
      apply perm_skip. apply Permutation_cons_append.
  - auto 10.
Qed.
(* Count owners across the map and caller together. The two projections
   may mention several owners per value, including nested collections. *)
Definition conserved (before final : list nat) :=
  Permutation before final /\ (NoDup before -> NoDup final).

Lemma conserve before final : Permutation before final -> conserved before final.
Proof. intro P. split; [exact P|now apply Permutation_NoDup]. Qed.

Theorem remove_owners b xs k c ys out (owners : A * V -> list nat) :
  ok b xs -> remove b xs k = Some (c,ys,out) ->
  conserved (flat_map owners xs) (flat_map owners (ys ++ back out)).
Proof.
  intros W R. destruct (remove_exact _ _ k W) as (d & zs & z & Run & _ & _ & _ & _ & P & _).
  rewrite R in Run. injection Run as <- <- <-. apply conserve. now apply Permutation_flat_map.
Qed.

Theorem replace_owners b xs k v (keys : A -> list nat) (values : V -> list nat) :
  ok b xs ->
  let '(hit,ys,out) := replace b xs k v in
  conserved (flat_map keys (map fst xs) ++ flat_map values (map snd xs ++ [v]))
            (flat_map keys (map fst ys) ++ flat_map values (map snd ys ++ [out])).
Proof.
  intro W. pose proof (replace_exact _ _ k v W) as P.
  destruct (replace b xs k v) as [[hit ys] out]. destruct P as (_ & _ & -> & Q & _).
  apply conserve, Permutation_app_head. now apply Permutation_flat_map.
Qed.
End Update.
