/-!
# Bounty split on a YES (specification section 10)

At finalisation the contract sets aside relay refunds of `rate` per header,
capped at the pool, and pays the rest to claimants. Relayers then collect
their share pro rata.
-/
namespace Tripwire

/-- Refund reserve: what relayers are owed, capped at the pool. -/
def reserve (pool rate headers : Nat) : Nat := min pool (rate * headers)

/-- What the claimants receive. -/
def claimantShare (pool rate headers : Nat) : Nat := pool - reserve pool rate headers

/-- **Conservation.** Reserve and claimant share add up to exactly the pool. -/
theorem bounty_conserved (pool rate headers : Nat) :
    reserve pool rate headers + claimantShare pool rate headers = pool := by
  unfold claimantShare reserve; omega

/-- **Relayers are paid in full when the pool can cover them.** -/
theorem refunds_full (pool rate headers : Nat) (h : rate * headers ≤ pool) :
    reserve pool rate headers = rate * headers := by
  unfold reserve; omega

/-- A relayer's pro-rata payout from the reserve. -/
def relayerPay (pool rate headers myHeaders : Nat) : Nat :=
  reserve pool rate headers * myHeaders / headers

/-- **No relayer is paid more than its refund rate allows.** -/
theorem relayer_capped (pool rate headers my : Nat) (hm : my ≤ headers) :
    relayerPay pool rate headers my ≤ rate * my := by
  unfold relayerPay reserve
  rcases Nat.eq_zero_or_pos headers with h0 | hpos
  · subst h0; simp
  · have h1 : min pool (rate * headers) * my ≤ rate * headers * my :=
      Nat.mul_le_mul_right _ (Nat.min_le_right _ _)
    have h2 : rate * headers * my = rate * my * headers := by
      rw [Nat.mul_assoc, Nat.mul_comm headers my, ← Nat.mul_assoc]
    calc min pool (rate * headers) * my / headers
        ≤ rate * headers * my / headers := Nat.div_le_div_right h1
      _ = rate * my := by rw [h2, Nat.mul_div_cancel _ hpos]

end Tripwire
