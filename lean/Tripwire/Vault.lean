/-!
# Yield accounting (specification section 9.3)

A hand-written model of the pooled collateral position and the protocol's
share of interest. Amounts are natural numbers of USDC atoms. This is a model
of the specification, not of any code: no code exists yet.

Variables:
* `gross`      what the contract holds for collateral (Aave balance + unwound USDC)
* `basis`      collateral owed: deposits minus withdrawals of principal
* `paidOut`    protocol share already paid to the fee recipient
* `highWater`  the largest cumulative interest seen at any accrual
* `accrued`    protocol share earned and not yet paid

Cumulative interest is `gross + paidOut - basis`: what the position has earned
in total, including what was already paid out to the protocol.
-/
namespace Tripwire

structure Vault where
  gross : Nat
  basis : Nat
  paidOut : Nat
  highWater : Nat
  accrued : Nat
deriving Repr, DecidableEq

namespace Vault

def empty : Vault := ⟨0, 0, 0, 0, 0⟩

/-- Cumulative interest (truncated at zero after a loss). -/
def interest (v : Vault) : Nat := v.gross + v.paidOut - v.basis

/-- What belongs to token holders: everything except the unpaid protocol share. -/
def net (v : Vault) : Nat := v.gross - v.accrued

/-- The protocol takes a quarter of interest above the previous high. -/
def accrue (v : Vault) : Vault :=
  if v.interest > v.highWater then
    { v with accrued := v.accrued + (v.interest - v.highWater) / 4, highWater := v.interest }
  else v

/-- Collateral in. -/
def deposit (v : Vault) (n : Nat) : Vault := { v with gross := v.gross + n, basis := v.basis + n }

/-- Collateral principal out (a merge, or the principal part of a redemption). -/
def withdraw (v : Vault) (n : Nat) : Vault := { v with gross := v.gross - n, basis := v.basis - n }

/-- The lending venue credits interest. -/
def earn (v : Vault) (i : Nat) : Vault := { v with gross := v.gross + i }

/-- The lending venue loses money. -/
def lose (v : Vault) (l : Nat) : Vault := { v with gross := v.gross - l }

/-- Pay the protocol what it has accrued. -/
def skim (v : Vault) : Vault :=
  { v with gross := v.gross - v.accrued, paidOut := v.paidOut + v.accrued, accrued := 0 }

/-- **Fee bound.** Everything the protocol has ever been credited is at most a
quarter of the highest cumulative interest. -/
def FeeBounded (v : Vault) : Prop := 4 * (v.accrued + v.paidOut) ≤ v.highWater

/-- The position is at or above its previous high: no unrecovered loss. -/
def NoLoss (v : Vault) : Prop := v.basis + v.highWater ≤ v.gross + v.paidOut

/-- Holders are covered: what is theirs is at least the collateral owed. -/
def Solvent (v : Vault) : Prop := v.basis ≤ v.net

theorem feeBounded_empty : FeeBounded empty := by simp [FeeBounded, empty]
theorem noLoss_empty : NoLoss empty := by simp [NoLoss, empty]

/-- With the fee bound and no unrecovered loss, holders are covered. -/
theorem solvent_of_noLoss {v : Vault} (hf : FeeBounded v) (hn : NoLoss v) : Solvent v := by
  unfold FeeBounded at hf; unfold NoLoss at hn; unfold Solvent net; omega

theorem feeBounded_accrue {v : Vault} (h : FeeBounded v) : FeeBounded v.accrue := by
  unfold FeeBounded at *; unfold accrue
  split
  · simp only; omega
  · exact h

theorem feeBounded_deposit {v : Vault} (n : Nat) (h : FeeBounded v) : FeeBounded (v.deposit n) := by
  unfold FeeBounded at *; simpa [deposit] using h

theorem feeBounded_withdraw {v : Vault} (n : Nat) (h : FeeBounded v) : FeeBounded (v.withdraw n) := by
  unfold FeeBounded at *; simpa [withdraw] using h

theorem feeBounded_earn {v : Vault} (i : Nat) (h : FeeBounded v) : FeeBounded (v.earn i) := by
  unfold FeeBounded at *; simpa [earn] using h

theorem feeBounded_lose {v : Vault} (l : Nat) (h : FeeBounded v) : FeeBounded (v.lose l) := by
  unfold FeeBounded at *; simpa [lose] using h

theorem feeBounded_skim {v : Vault} (h : FeeBounded v) : FeeBounded v.skim := by
  unfold FeeBounded at *; simp only [skim]; omega

/-- Accrual never creates a loss: after it, the high-water mark equals the
interest when there was a gain, and is unchanged otherwise. -/
theorem noLoss_accrue {v : Vault} (h : NoLoss v) : NoLoss v.accrue := by
  unfold NoLoss at *; unfold accrue interest
  split
  · simp only; omega
  · exact h

theorem noLoss_deposit {v : Vault} (n : Nat) (h : NoLoss v) : NoLoss (v.deposit n) := by
  unfold NoLoss at *; simp only [deposit]; omega

/-- A withdrawal of principal keeps the position whole, provided the principal
is there to withdraw. -/
theorem noLoss_withdraw {v : Vault} (n : Nat) (hb : n ≤ v.basis) (hg : n ≤ v.gross)
    (h : NoLoss v) : NoLoss (v.withdraw n) := by
  unfold NoLoss at *; simp only [withdraw]; omega

theorem noLoss_earn {v : Vault} (i : Nat) (h : NoLoss v) : NoLoss (v.earn i) := by
  unfold NoLoss at *; simp only [earn]; omega

/-- Paying the protocol does not create a loss, provided the cash is there. -/
theorem noLoss_skim {v : Vault} (hg : v.accrued ≤ v.gross) (h : NoLoss v) : NoLoss v.skim := by
  unfold NoLoss at *; simp only [skim]; omega

/-- **Skim cannot touch holders' money.** What belongs to holders is the same
before and after the protocol is paid. -/
theorem net_skim (v : Vault) : v.skim.net = v.net := by
  simp [skim, net]

/-- **Accrual takes at most a quarter of new interest.** -/
theorem accrue_takes_at_most_quarter (v : Vault) :
    4 * (v.accrue.accrued - v.accrued) ≤ v.interest - v.highWater := by
  unfold accrue
  split
  · simp only; omega
  · simp

/-- **Deposits are never charged.** Accruing, depositing, and accruing again
credits the protocol nothing for the deposit. -/
theorem deposit_not_charged (v : Vault) (n : Nat) (hb : v.basis ≤ v.gross + v.paidOut) :
    ((v.accrue.deposit n).accrue).accrued = v.accrue.accrued := by
  unfold accrue interest deposit
  split <;> rename_i h1 <;> simp only <;> split <;> rename_i h2 <;> simp only at * <;> omega

/-- **After a loss the protocol earns nothing until the old high is regained.** -/
theorem no_fee_below_highWater (v : Vault) (h : v.interest ≤ v.highWater) :
    v.accrue = v := by
  unfold accrue; simp [Nat.not_lt.mpr h]

end Vault
end Tripwire
