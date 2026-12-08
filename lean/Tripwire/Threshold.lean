/-!
# Counting distinct proven outputs (specification sections 5.1, 8.2)

SATOSHI-1K resolves YES only when 20 *distinct* listed outputs have been
proven spent. This models the per-series set of marked outputs and shows the
count cannot be inflated by proving the same output more than once.
Outputs are named by natural numbers (their leaf index).
-/
namespace Tripwire

/-- Mark one output: add it only if it is not already marked. -/
def markOne (marked : List Nat) (x : Nat) : List Nat :=
  if x ∈ marked then marked else x :: marked

/-- Mark every output a finalised claim proved. -/
def markAll (marked : List Nat) (xs : List Nat) : List Nat := xs.foldl markOne marked

theorem nodup_markOne {m : List Nat} (x : Nat) (h : m.Nodup) : (markOne m x).Nodup := by
  unfold markOne; split
  · exact h
  · rename_i hx; exact List.nodup_cons.mpr ⟨hx, h⟩

theorem nodup_markAll : ∀ (xs : List Nat) {m : List Nat}, m.Nodup → (markAll m xs).Nodup := by
  intro xs
  induction xs with
  | nil => intro m h; exact h
  | cons x xs ih => intro m h; exact ih (nodup_markOne x h)

theorem mem_markOne {m : List Nat} {x y : Nat} : y ∈ markOne m x ↔ y = x ∨ y ∈ m := by
  unfold markOne; split
  · rename_i hx; constructor
    · intro h; exact Or.inr h
    · rintro (rfl | h) <;> assumption
  · simp

theorem mem_markAll : ∀ (xs : List Nat) {m : List Nat} {y : Nat},
    y ∈ markAll m xs ↔ y ∈ xs ∨ y ∈ m := by
  intro xs
  induction xs with
  | nil => intro m y; simp [markAll]
  | cons x xs ih =>
      intro m y
      show y ∈ markAll (markOne m x) xs ↔ _
      rw [ih, mem_markOne, List.mem_cons]
      constructor
      · rintro (h | h | h)
        · exact Or.inl (Or.inr h)
        · exact Or.inl (Or.inl h)
        · exact Or.inr h
      · rintro ((h | h) | h)
        · exact Or.inr (Or.inl h)
        · exact Or.inl h
        · exact Or.inr (Or.inr h)

/-- The state after a sequence of finalised claims, each proving a list of outputs. -/
def markClaims (claims : List (List Nat)) : List Nat := claims.foldl markAll []

theorem nodup_markClaims (claims : List (List Nat)) : (markClaims claims).Nodup := by
  unfold markClaims
  suffices ∀ (cs : List (List Nat)) (m : List Nat), m.Nodup → (cs.foldl markAll m).Nodup from
    this claims [] List.nodup_nil
  intro cs
  induction cs with
  | nil => intro m h; exact h
  | cons c cs ih => intro m h; exact ih _ (nodup_markAll c h)

/-- **Every marked output was proven by some finalised claim.** -/
theorem markClaims_sound (claims : List (List Nat)) (y : Nat) :
    y ∈ markClaims claims → ∃ c ∈ claims, y ∈ c := by
  unfold markClaims
  suffices ∀ (cs : List (List Nat)) (m : List Nat), y ∈ cs.foldl markAll m → y ∈ m ∨ ∃ c ∈ cs, y ∈ c by
    intro h
    rcases this claims [] h with h | h
    · simp at h
    · exact h
  intro cs
  induction cs with
  | nil => intro m h; exact Or.inl h
  | cons c cs ih =>
      intro m h
      rcases ih _ h with h | ⟨c', hc', hy⟩
      · rw [mem_markAll] at h
        rcases h with h | h
        · exact Or.inr ⟨c, by simp, h⟩
        · exact Or.inl h
      · exact Or.inr ⟨c', by simp [hc'], hy⟩

/-- **Repeats do not count.** Proving the same single output any number of
times marks exactly one output. So twenty proofs of one coin cannot meet a
threshold of twenty. -/
theorem repeated_proof_counts_once (x n : Nat) :
    (markClaims (List.replicate (n + 1) [x])).length = 1 := by
  unfold markClaims
  have : ∀ k, (List.replicate k [x]).foldl markAll [x] = [x] := by
    intro k
    induction k with
    | zero => rfl
    | succ k ih => simp [List.replicate_succ, List.foldl, markAll, markOne, ih]
  simp [List.replicate_succ, List.foldl, markAll, markOne, this]

/-- **The count is the number of distinct proven outputs**: it never exceeds
the total number of outputs proven, counted with repeats. -/
theorem count_le_proofs (claims : List (List Nat)) :
    (markClaims claims).length ≤ (claims.map List.length).sum := by
  unfold markClaims
  suffices ∀ (cs : List (List Nat)) (m : List Nat),
      (cs.foldl markAll m).length ≤ m.length + (cs.map List.length).sum by
    simpa using this claims []
  have one : ∀ (xs m : List Nat), (markAll m xs).length ≤ m.length + xs.length := by
    intro xs
    induction xs with
    | nil => intro m; simp [markAll]
    | cons x xs ih =>
        intro m
        show (markAll (markOne m x) xs).length ≤ _
        have h1 := ih (markOne m x)
        have h2 : (markOne m x).length ≤ m.length + 1 := by
          unfold markOne; split <;> simp
        simp; omega
  intro cs
  induction cs with
  | nil => intro m; simp
  | cons c cs ih =>
      intro m
      have := ih (markAll m c)
      have := one c m
      simp; omega

end Tripwire
