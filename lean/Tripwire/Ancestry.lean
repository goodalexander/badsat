/-!
# Chains, lineage and ancestry (specification section 7.3)

A hand-written model of how the contract records forks and answers "is this
block under the heaviest tip?" without walking every header.

Each stored chain has a number. A chain records the chain it forked from and
the height of the last block it shares with that parent. Chain 0 is the root
(the checkpoint). Blocks are named by (chain, height).

The question asked of the model: does the lineage walk give the same answer
as the plain definition of ancestry (follow parent links block by block)?
-/
namespace Tripwire

/-- A stored chain: its parent chain and the fork height (last shared height).
The root chain has no parent. -/
structure ChainRec where
  parent : Option Nat
  forkHeight : Nat
deriving Repr, DecidableEq

/-- The table of chains. Chain `c` is `tbl c`. -/
abbrev Table := Nat → ChainRec

/-- Well-formed: every parent has a smaller number than its child (a chain is
always recorded after the one it forks from), so there are no cycles. -/
def WF (tbl : Table) : Prop := ∀ c p, (tbl c).parent = some p → p < c

/-- **Plain ancestry**, block by block. The block at height `h` on chain `c`
is the same block as height `h` on the parent of `c` whenever `h` is at or
below the fork height. `Owns tbl c h a` says block (c, h) is the block at
height `h` that chain `a`'s numbering assigns: it reaches `a` by stepping to
parents while staying at or below each fork height. -/
inductive Owns (tbl : Table) : Nat → Nat → Nat → Prop
  | self (c h : Nat) : Owns tbl c h c
  | up (c p h a : Nat) : (tbl c).parent = some p → h ≤ (tbl c).forkHeight →
      Owns tbl p h a → Owns tbl c h a

/-- **The lineage walk** used by the contract, with a step budget `fuel`
(the lineage cap). It starts at the tip's chain `c` and walks to parents
while the height is at or below each fork height, stopping if it meets `a`. -/
def walk (tbl : Table) : Nat → Nat → Nat → Nat → Bool
  | 0, c, _, a => c == a
  | fuel + 1, c, h, a =>
      if c = a then true
      else match (tbl c).parent with
        | none => false
        | some p => if h ≤ (tbl c).forkHeight then walk tbl fuel p h a else false

/-- **Soundness.** If the walk says yes, the block really is shared. -/
theorem walk_sound (tbl : Table) : ∀ fuel c h a, walk tbl fuel c h a = true → Owns tbl c h a := by
  intro fuel
  induction fuel with
  | zero => intro c h a hw; simp [walk] at hw; subst hw; exact Owns.self _ _
  | succ n ih =>
      intro c h a hw
      unfold walk at hw
      by_cases hca : c = a
      · subst hca; exact Owns.self _ _
      · simp only [hca, if_false] at hw
        cases hp : (tbl c).parent with
        | none => simp [hp] at hw
        | some p =>
            simp only [hp] at hw
            by_cases hh : h ≤ (tbl c).forkHeight
            · simp only [hh, if_true] at hw
              exact Owns.up c p h a hp hh (ih p h a hw)
            · simp [hh] at hw


/-- **Completeness under the cap.** If the block is shared and the number of
parent steps needed is within the fuel, the walk finds it. -/
theorem walk_complete (tbl : Table) :
    ∀ c h a, Owns tbl c h a → ∃ steps, ∀ fuel, steps ≤ fuel → walk tbl fuel c h a = true := by
  intro c h a ho
  induction ho with
  | self c h =>
      refine ⟨0, fun fuel _ => ?_⟩
      cases fuel <;> simp [walk]
  | up c p h a hp hh _ ih =>
      obtain ⟨s, hs⟩ := ih
      refine ⟨s + 1, fun fuel hf => ?_⟩
      cases fuel with
      | zero => omega
      | succ n =>
          unfold walk
          by_cases hca : c = a
          · simp [hca]
          · simp only [hca, if_false, hp, hh, if_true]
            exact hs n (by omega)

/-- **No false ancestry from a sibling fork.** A block on a chain that forked
off the tip's lineage above height `h`... is reached only through its own
chain. Concretely: if a chain's fork height is below `h`, the walk from it at
height `h` cannot step to its parent. -/
theorem walk_stops_above_fork (tbl : Table) (fuel c h a : Nat) (hca : c ≠ a)
    (hh : (tbl c).forkHeight < h) : walk tbl (fuel + 1) c h a = false := by
  unfold walk
  simp only [hca, if_false]
  cases (tbl c).parent with
  | none => rfl
  | some p => simp [Nat.not_le.mpr hh]

end Tripwire
