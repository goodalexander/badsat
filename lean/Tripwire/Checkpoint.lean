/-!
# The lineage cap and checkpoint advance (specification section 7.3)

Models the count of forks in the heaviest chain's lineage since the
checkpoint, and shows the cap cannot stop the real chain provided the
checkpoint is advanced: an attacker must add more than `cap` forks inside one
advance period, and each fork costs real proof of work.
-/
namespace Tripwire

structure Lineage where
  count : Nat        -- forks in the heaviest chain's lineage since the checkpoint
  cap : Nat
deriving Repr, DecidableEq

namespace Lineage

/-- A new fork joins the heaviest chain's lineage, if the cap allows. -/
def addFork (l : Lineage) : Option Lineage :=
  if l.count < l.cap then some { l with count := l.count + 1 } else none

/-- `advanceCheckpoint` resets the count. -/
def advance (l : Lineage) : Lineage := { l with count := 0 }

/-- Process a period: `k` forks, then an advance. Returns `none` if the cap blocked a fork. -/
def period (l : Lineage) : Nat → Option Lineage
  | 0 => some l.advance
  | k + 1 => match l.addFork with
      | none => none
      | some l' => period l' k

/-- **The cap never blocks the real chain if each period has at most `cap`
forks.** Starting from a fresh checkpoint, any number of periods, each with no
more than `cap` forks, all succeed. -/
theorem periods_ok (cap : Nat) : ∀ ks : List Nat, (∀ k ∈ ks, k ≤ cap) →
    ∀ l : Lineage, l.count = 0 → l.cap = cap →
    ∃ l', ks.foldlM (fun acc k => period acc k) l = some l' ∧ l'.count = 0 := by
  intro ks hks
  induction ks with
  | nil => intro l h0 _; exact ⟨l, rfl, h0⟩
  | cons k ks ih =>
      intro l h0 hc
      have hk : k ≤ cap := hks k (by simp)
      -- one period with k ≤ cap forks from count 0 succeeds and ends at count 0
      have one : ∀ j (m : Lineage), m.cap = cap → m.count + j ≤ cap →
          ∃ m', period m j = some m' ∧ m'.count = 0 ∧ m'.cap = cap := by
        intro j
        induction j with
        | zero => intro m hm _; exact ⟨m.advance, rfl, rfl, hm⟩
        | succ j ihj =>
            intro m hm hle
            have hlt : m.count < m.cap := by omega
            have := ihj { m with count := m.count + 1 } hm (by simp; omega)
            obtain ⟨m', hp, h0', hc'⟩ := this
            exact ⟨m', by simp [period, addFork, hlt, hp], h0', hc'⟩
      obtain ⟨l1, hp1, h01, hc1⟩ := one k l hc (by omega)
      obtain ⟨l', hp', h0'⟩ := ih (fun k hk => hks k (by simp [hk])) l1 h01 hc1
      exact ⟨l', by simp [List.foldlM, hp1, hp'], h0'⟩

/-- **And the cap is real.** More than `cap` forks within one period block it. -/
theorem period_blocked (l : Lineage) (h : l.count = 0) : l.period (l.cap + 1) = none := by
  have key : ∀ j (m : Lineage), m.count ≤ m.cap → m.count + j = m.cap + 1 → m.period j = none := by
    intro j
    induction j with
    | zero => intro m hle hm; omega
    | succ j ih =>
        intro m hle hm
        unfold period addFork
        by_cases hlt : m.count < m.cap
        · simp only [hlt, if_true]; exact ih _ (by simp; omega) (by simp; omega)
        · simp [hlt]
  exact key _ l (by omega) (by omega)

end Lineage
end Tripwire
