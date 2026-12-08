# badsat

**A bet on Satoshi's coins that settles itself.**

badsat is a set of Ethereum contracts for a USDC market that pays out if Satoshi-era bitcoin moves. There is no oracle and no vote. The contract checks the Bitcoin signature with `ecrecover`, and checks Bitcoin's proof of work itself.

Read the explainer at **[goodalexander.com/badsat](https://goodalexander.com/badsat/)**.

> **Status: research software. Not audited and not deployed.** Nothing should hold money until two independent audits and a legal review are done. See [what is not built yet](#status).

## The idea in four lines

1. Bitcoin and Ethereum use the same elliptic curve, secp256k1.
2. Early block rewards, including Satoshi's, were paid to a raw public key. A spend of one carries an ECDSA signature by that key.
3. Ethereum's `ecrecover` can check that signature. The contracts in this repo verify the real 2009 signature with which Satoshi paid Hal Finney, for about 72,000 gas.
4. Add a Bitcoin header relay to check the spend is in a block on the heaviest chain, and "did Satoshi's coins move?" becomes something a contract can settle on its own.

## Three markets

| Market | YES when |
|---|---|
| **GENESIS** | The key in Bitcoin's first block signs a confirmed spend |
| **SATOSHI-1K** | At least 20 of the block rewards attributed to Satoshi move (1,000 BTC) |
| **CANARY** | Any unspent block reward from Bitcoin's first 32,000 blocks moves |

You deposit 1.001 USDC and receive one YES and one NO token: 1 USDC of collateral, and 0.001 for the bounty that pays whoever proves a YES. Collateral earns interest on Aave v3. Winners get 75% of the interest and the protocol 25%. There is no owner, no upgrade and no pause. A guardian can do exactly one thing: move collateral out of Aave into plain USDC.

**The business model.** Polymarket and Kalshi charge a fee on every trade: rate × contracts × price × (1 − price), at a rate of 0.01 and 0.07 respectively. badsat charges nothing to trade or enter. The protocol earns 25% of the interest on locked collateral: about $95,000 a year on $10 million at a 3.8% Aave rate. The page has the full comparison.

The full rules are in [`spec/badsat-spec.md`](spec/badsat-spec.md).

## What is in this repository

| Path | What |
|---|---|
| [`spec/`](spec) | The specification, v1.2, matching the code |
| [`contracts/`](contracts) | Solidity contracts and Foundry tests |
| [`lean/`](lean) | Lean 4 model of the rules: 44 theorems, no `sorry`, standard axioms only |
| [`docs/`](docs) | The web page served at goodalexander.com/badsat (GitHub Pages) |
| [`tools/vectors/`](tools/vectors) | Rebuild every test vector from a Bitcoin node, byte for byte |
| [`tools/page/`](tools/page) | Builds `docs/index.html`: diagrams and the 2009 transaction |
| [`tools/aesthetic/`](tools/aesthetic) | Screenshot the page and score how well it matches the site |

### Contracts

| Contract | What it does | Size |
|---|---|---|
| `BtcLib` | Legacy Bitcoin transaction parsing, signature hash (all hash types, including the `SIGHASH_SINGLE` bug), strict DER, `ecrecover` check, header and Merkle helpers | library |
| `HeaderStore` | Bitcoin header chain: proof of work, difficulty retarget, median-time-past, forks, and skew-binary jump pointers for ancestry | 8.3 kB |
| `SpendVerifier` | A spend is of a listed output or key, and is in the block | 8.2 kB |
| `Tripwire` | The market: series, YES/NO tokens, Aave yield with the 25% share, commit/open/finalise claims, the 24-hour hold, bounty, relay refunds, guardian | 22.4 kB |

### Measured gas

| Action | Gas |
|---|---|
| Verify one Satoshi-era signature | 72k |
| Open a claim (real block-170 spend) | about 320k |
| Prove 1 / 20 inputs of a 97 kB, 850-input transaction | 5.2M / 6.8M |
| Largest transaction one claim can prove | about 165 kB |
| Relay one header | about 6.7k execution, 8k with calldata |
| Relay 2,016 headers in one transaction | about 13.5M |
| Fork from inside a full run (replays at most 144 headers) | about 0.75M |
| Ancestry check across 400 runs | about 29k |
| Mint / merge / redeem (real Aave, mainnet fork) | 435k / 92k / 107k |

## Build and test

Contracts, with [Foundry](https://book.getfoundry.sh):

```sh
git clone --recursive https://github.com/goodalexander/badsat
cd badsat/contracts
forge test            # 39 tests; the real-Aave test needs a mainnet RPC:
FORK_URL=https://ethereum-rpc.publicnode.com forge test --match-contract AaveFork -vv
forge test --gas-report
```

Lean proofs, with [elan](https://github.com/leanprover/elan) (Lean 4.20.0, no Mathlib):

```sh
cd lean
lake build
```

Test vectors, from a Bitcoin Core node with `txindex=1`:

```sh
BITCOIN_CLI="bitcoin-cli -datadir=..." tools/vectors/pull_mainnet.sh
python3 tools/vectors/make_vectors.py --check   # every file must match
```

## What the tests prove

- **Real Bitcoin data:** the 2009 signature verifies; a one-bit change to the key, the transaction or the signature fails. 4,000 real 2009-2010 headers relay, including Bitcoin's first difficulty change at block 32,256, reproduced exactly. Bad proof of work, wrong difficulty and bad timestamps are refused.
- **YES path, end to end,** with the real spend placed in mined test blocks: the winner gets principal plus 75% of interest, the protocol 25%, the prover and relayers the bounty, exactly.
- **NO path:** principal, interest and the bounty to NO holders.
- **The last-minute fork:** a heavier private fork posted an hour before settlement freezes it for 24 hours. Answered, the claim pays. Unanswered, it fails.
- **Thresholds:** proving the same coin twice counts once.
- **Real Aave, on a mainnet fork:** 1,000,000 USDC in, 30 days of real interest (2,563 USDC): the YES holder gets exactly 75%, the protocol 25%, the bounty is paid in full. It caught a rounding bug the stand-in could not.
- **Aave stress:** if Aave lacks cash, holders are paid in its receipt token. After a loss, the protocol earns nothing until the loss is recovered.

## Lean proofs

`lean/` models the rules and proves, among others: the protocol never gets more than 25% of interest; deposits are never charged; YES only at or above the threshold and NO only below; nothing finalises within 24 hours of a chain switch, and without that rule a dishonest chain can finalise (counterexample); no coin counts twice; the bounty is conserved. Writing the model caught a real bug in the first interest rule. See [`lean/README.md`](lean/README.md).

The proofs are about a model of the rules, not the Solidity. Not yet modelled: signature and header checks, jump-pointer ancestry, interest paid out to holders.

## Status

**Built and tested:** everything above.

**Not built yet:** `uploadTx` for transactions over about 165 kB (Bitcoin's standard limit is 100 kB); `roll` into the next series; `permit`; the published SATOSHI-1K and CANARY lists.

**Before real money:** two independent security audits; tests against every historical P2PK spend; base rates from chain history to set the 20-coin threshold; legal review.

## The web page

`docs/` is served by GitHub Pages at goodalexander.com/badsat. It uses goodalexander.com's own stylesheet (`/styles.css`) plus `docs/badsat.css`.

```sh
python3 tools/page/build.py              # rebuild docs/index.html from the template and diagrams
python3 tools/aesthetic/serve.py         # preview at http://127.0.0.1:8955/badsat/
```

[`tools/aesthetic/`](tools/aesthetic) screenshots the page beside the live site, on desktop and phone, and has a vision model from a different family score the match. Score history is in `tools/aesthetic/runs/`.

## License

MIT. See [LICENSE](LICENSE).
