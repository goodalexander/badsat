# Satoshi Tripwire: Lean 4 model of the specification

A hand-written Lean 4 (v4.20.0, no Mathlib) model of the rules in
`satoshi-tripwire-spec-v1.md`, with proofs. It models the specification, not
code: no code exists yet.

    lake build                         # build every module
    lake env lean Tripwire/Verify.lean # print the axioms of the main theorems

44 theorems; no `sorry`, `admit`, `native_decide` or custom `axiom`; every
listed theorem depends only on `propext`, `Classical.choice` and `Quot.sound`.

| Module | Spec section | What it proves |
|---|---|---|
| `Vault` | 9.3 | Protocol credit ≤ 25% of interest; deposits never charged; no fee below the high-water mark; skim leaves holders' money unchanged; holders covered when there is no loss |
| `Series` | 8.4, 8.5 | YES only at or above threshold, NO only below; both final; NO blocked before the deadline and while claims are pending |
| `Finality` | 8.2 | Nothing finalises within `D` of a chain switch; with a responsive honest side, `finalize` only runs on the real chain; counterexample without the rule |
| `Ancestry` | 7.3 | Lineage walk is sound and complete against block-by-block ancestry |
| `Checkpoint` | 7.3 | Cap never blocks the chain if each period has ≤ cap forks; more than cap does block |
| `Threshold` | 5.1, 8.2 | Distinct-output counting: no duplicates, every mark proven, repeats count once |
| `Bounty` | 10 | Pool conserved; refunds paid in full when covered; no relayer overpaid |

Found while writing it: the specification's first accrual rule under-charged
the protocol after every payout (the high-water mark ignored paid-out
interest). The specification was corrected; the proofs are of the corrected rule.
