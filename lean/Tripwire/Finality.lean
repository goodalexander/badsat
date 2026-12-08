/-!
# The rule against last-minute reveals (specification section 8.2)

`finalize` is accepted only when the claim's window has passed and the
heaviest chain has not changed for `D`. This file states what that buys.

Time is a natural number of seconds. `honest` says whether the contract's
heaviest chain is currently the real one.
-/
namespace Tripwire

structure Chain where
  honest : Bool      -- the heaviest stored chain is the real chain
  lastSwitch : Nat   -- when the heaviest chain last changed
deriving Repr, DecidableEq

/-- `finalize` may run at time `now`. -/
def canFinalize (c : Chain) (opened window D now : Nat) : Prop :=
  opened + window ≤ now ∧ c.lastSwitch + D ≤ now

/-- A relay at time `t` that changes which chain is heaviest. -/
def Chain.switch (c : Chain) (t : Nat) : Chain := { honest := !c.honest, lastSwitch := t }

/-- **A switch buys everyone a full `D`.** After the heaviest chain changes at
time `t`, nothing can finalise before `t + D`, whatever the window. -/
theorem no_finalize_within_D (c : Chain) (t opened window D now : Nat) (h : now < t + D) :
    ¬ canFinalize (c.switch t) opened window D now := by
  unfold canFinalize Chain.switch; simp only; omega

/-- The liveness assumption, stated exactly: whenever the contract's heaviest
chain is not the real one, the real chain is relayed again before `D` has
passed since the switch. -/
def Responsive (c : Chain) (D now : Nat) : Prop :=
  c.honest = false → now < c.lastSwitch + D

/-- **No settlement on a false chain.** If the honest side is responsive, then
at any moment `finalize` is allowed to run, the heaviest chain is the real
one. So a true claim cannot be failed, and a false one cannot be finalised,
by a fork revealed late. -/
theorem finalize_sees_real_chain (c : Chain) (opened window D now : Nat)
    (hr : Responsive c D now) (hf : canFinalize c opened window D now) :
    c.honest = true := by
  unfold Responsive at hr; unfold canFinalize at hf
  cases hh : c.honest with
  | true => rfl
  | false => have := hr hh; omega

/-- Without the `D` rule the property fails: an attacker who switches the
chain at the last second could finalise at once. This is the scenario the
rule exists to prevent. -/
theorem without_D_rule_unsafe :
    ∃ (c : Chain) (opened window now : Nat),
      c.honest = false ∧ canFinalize c opened window 0 now := by
  refine ⟨⟨false, 100⟩, 0, 100, 100, rfl, ?_⟩
  unfold canFinalize; simp

end Tripwire
