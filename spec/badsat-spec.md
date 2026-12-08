# badsat: the Satoshi Tripwire. Specification v1.2

**A dollar-settled, proof-settled market on whether Satoshi-era bitcoin moves.**

**Status, 8 December 2026: implemented and tested in this repository (`contracts/`), with gas measured. Not audited, not deployed. Not yet built: `uploadTx` for transactions over about 165 kB, `roll`, and `permit`. Section 14 lists what must still be measured and reviewed before deployment. No legal review has been done.**

v1.2 changes from v1.1: header ancestry uses jump pointers, so the fork limit and the checkpoint advance are gone (section 7.3); interest accounting counts everything paid to holders (section 9.3); gas figures are measured, not estimated.

## 1. Summary

| | |
|---|---|
| **What it is** | A contract on Ethereum that holds USDC and pays one side of a yes/no bet: did Satoshi-era bitcoin move, in confirmed blocks, during the series? Each market fixes exactly what "move" means. |
| **How it settles** | Anyone submits the Bitcoin transaction. The contract checks the spend signature with `ecrecover` and checks Bitcoin's proof of work itself. No oracle, label, committee or vote. |
| **Markets at launch** | **GENESIS**: the key in Bitcoin's first block signs a spend. **SATOSHI-1K**: at least 20 of the block rewards attributed to Satoshi move (1,000 BTC). **CANARY**: any unspent block reward from Bitcoin's first 32,000 blocks moves. |
| **Tokens** | YES and NO, ERC-20, 6 decimals, one pair per series. Fully backed: each pair has 1 USDC locked behind it. |
| **Payout** | The winning token redeems for 1 USDC plus its share of interest earned. |
| **Yield** | Collateral is lent on Aave v3 by a fixed rule. 75% of interest to winners, 25% to the protocol. |
| **Fees** | 0.10% at mint, all to the proof bounty. No other fee. |
| **Series** | About one year, bounded in Bitcoin block heights. |
| **Control** | No owner, no upgrade, no pause. One guardian with one power: move collateral out of Aave into plain USDC. |
| **Who holds the money** | Circle (can freeze USDC) and Aave (lends it). |
| **Who can block a true YES** | A colluding majority of Bitcoin hash power. |

## 2. Why this exists

**The event is being bet on already, and settled badly.** In the first week of December 2026 Polymarket's "Will Satoshi move any Bitcoin in 2026?" passed $20 million in volume. On 5 December its YES price went from about 4% to about 48% in half an hour because an analytics firm briefly labelled a 2009-era address as Satoshi's. No coin attributed to Satoshi had moved. That market resolves on the firm's labels and a token-holder vote. Kalshi's contract on the same question moved between 2.3% and 9.4% that week. (Figures from news coverage; see Sources.)

**The quantum estimate fell.** A Google Quantum AI paper (Babbush, Gidney, Drake, Boneh and others, arXiv 2603.28846, March 2026) states that the 256-bit elliptic-curve problem Bitcoin rests on can be attacked with fewer than 1,200 logical qubits and 90 million Toffoli gates, in minutes, on fewer than half a million physical qubits. No such machine exists; most published dates for a real threat are 2030 to 2035.

**The coins at issue are the exposed ones.** Early block rewards were paid to a raw public key. Those keys have been on chain since 2009 and are the first thing a quantum attacker would take. The same list therefore prices two events at once: Satoshi returning, and the curve breaking.

**Bitcoin is debating a freeze.** Draft BIP 361 would make unmigrated legacy coins unspendable after a five-year sunset. It has no activation parameters.

This contract replaces the label and the vote with a signature the contract verifies, against a target fixed before any money goes in.

## 3. The core idea

Early block rewards are pay-to-public-key (P2PK) outputs on secp256k1, the curve Ethereum also uses. A spend of such an output carries an ECDSA signature by that key over Bitcoin's legacy signature hash. `ecrecover` (3,000 gas) can verify it.

So "did the coins move?" becomes two checks a contract can run alone:

1. **Key use.** A valid signature, by the key of a listed output, over a transaction that spends that output.
2. **Inclusion.** That transaction is in a block on the heaviest Bitcoin header chain the contract knows.

Check 1 makes a false YES impossible without the key, whatever hash power the attacker has. Check 2 makes "signed but never broadcast" not count.

## 4. Definitions and parameters

| Parameter | Value | Meaning |
|---|---|---|
| `k` | 6 | Headers required above the spend's block when a claim opens |
| `W` | 7 days | Challenge window for a claim |
| `W_rival` | 30 days | Challenge window when a rival chain is flagged (section 8.6) |
| `D` | 24 hours | Time the heaviest chain must be unchanged before any claim finalises |
| Rival length | 144 blocks | Length at which a competing chain counts as a rival |
| Series length | 52,560 blocks | About one year |
| Commit slack | 14 days | Time after the contract sees the series' end on Bitcoin in which a claim may still be committed |
| Backstop | 2 years from creation | Commits close then even if the end has not been relayed |
| Mint cut-off | 4,320 blocks before `endHeight` | Last moment to mint |
| Open window | 2 blocks to 24 hours after commit | When `openClaim` is accepted |
| Commit bond | 250 USDC | Returned on open, forfeited to the bounty on lapse |
| Bounty fee | 0.10% of each mint | To the series' bounty pool |
| Protocol yield share | 25% of interest | To `feeRecipient` |
| Relay refund | 0.02 USDC per header | Paid from the bounty on a YES |
| Run length | 1 to 2,016 headers | One stored header run |
| Series cap | 10 million USDC | Maximum collateral per series |
| Threshold | 1 for GENESIS and CANARY, 20 for SATOSHI-1K | Distinct proven spends needed to resolve YES; set per series |

All values are constants fixed at deployment. `k`, `W`, `D`, the fee, the share and the cap are the author's proposals and are the main decisions left to the deployer.

**Immutable addresses:** `USDC`, the Aave pool provider, `feeRecipient`, `guardian`. Nothing else is privileged.

## 5. Lists and series

### 5.1 Markets and targets

Satoshi's coins are not in a few large wallets. Each block he mined paid 50 BTC to a fresh key, so the estimated 1.1 million BTC sits in about 22,000 outputs of 50 BTC each. Which outputs are his is an inference, not a fact. The three markets deal with that in three different ways.

| Market | Target | YES when | What you must accept |
|---|---|---|---|
| **GENESIS** | One key: the public key in the coinbase of Bitcoin's block 0 | A confirmed transaction carries a valid signature by that key on one of its inputs | Nothing about attribution. This key is Satoshi's beyond dispute. |
| **SATOSHI-1K** | A list of block-reward outputs produced by a published fingerprint method | At least 20 distinct listed outputs are spent in the series (1,000 BTC) | The method is a statistical inference. The threshold makes a few wrong entries harmless. |
| **CANARY** | Every unspent block-reward output from blocks 1 to 32,000 | Any one listed output is spent | No attribution at all. Other early miners' coins trigger it, and such coins do move. |

**GENESIS.** The block-0 reward itself can never be spent. But people have paid tips to the address of that key for years, and only the key can spend them. The market pays if it ever signs. It needs no list. It is the purest form of the bet and the smallest in bitcoin terms: a returning Satoshi may move it first as proof, and a quantum attacker may not bother with it first. The number and form of outputs paid to this key must be read from chain before launch (section 14).

**SATOSHI-1K.** The list is not anyone's file. It is the output of code, published with the contract, that applies Sergio Lerner's Patoshi fingerprint (the pattern in the coinbase extranonce and in the last byte of the block nonce) to Bitcoin's own block data, keeps the unspent block rewards it flags, and prints a Merkle root. Anyone with a full node can run it and must get the same root. Its output is to be compared against Lerner's and Jameson Lopp's published lists (Lopp's holds 21,953 blocks) and every difference explained.

The method still produces some false entries. In December 2026 four listed addresses reportedly showed activity and a nonce review judged them probably not Satoshi's. Under a rule of "any one output", that would have paid YES in full. Under a threshold of 20, it does not. A real return, or a quantum sweep of exposed keys, clears 20 easily.

**CANARY.** The objective early-warning market. About 9,450 BTC of 2009 and 2010 rewards reportedly moved in one week of December 2026, so its base rate is far higher than the others' and must be measured from chain history before launch.

A target is still a judgement about what counts. The contract does not remove that judgement. It fixes it before money goes in and makes it checkable, so that nobody can change it on the day.

**Leaves.** For SATOSHI-1K and CANARY a leaf is `(txid, output index, value, 65-byte public key)`: one output. For GENESIS the single leaf is the 65-byte public key alone: any output paid to it counts.

### 5.2 Series

`createSeries(listRoot, kind, threshold)` is permissionless. It records:

- `listRoot`, fixed for the life of the series;
- `kind`: `OUTPUT` (leaves are outputs) or `KEY` (leaves are keys);
- `threshold`: the number of distinct proven spends that resolves the series YES, at least 1;
- `startHeight`: the height of the contract's heaviest Bitcoin tip at creation. The call reverts unless that tip's timestamp is within two hours of `block.timestamp`, so a spend that has already happened but is not yet relayed cannot resolve the new series;
- `endHeight = startHeight + 52,560`;
- `commitDeadline`, which is set later, by Bitcoin's chain and not by a calendar. `markEnd(series)` may be called by anyone once a header at height `endHeight + k` is under the heaviest tip; it sets `commitDeadline` to 14 days after that call. If nobody has called it two years after creation, `commitDeadline` is that two-year mark.

Tying the deadline to relayed headers matters because blocks can run slow, and a collapse in hash rate is plausible in the very event being bet on. With a calendar deadline, a spend near `endHeight` could arrive after commits had closed and NO would win wrongly. Here the 14 days start only when the contract has seen the series end. NO holders are the ones with a reason to relay the headers and call `markEnd`, since they cannot redeem until it is done.

**The bet's boundary is on Bitcoin's chain: a spend counts only if its block height is above `startHeight` and at or below `endHeight`.**

Because creation is open, anyone can create a series with a wrong list. Token symbols are therefore derived from the data, `YES-<first 4 bytes of root>-<threshold>-<endHeight>`, and the names GENESIS, SATOSHI-1K and CANARY are labels a front end applies only to series whose root, kind and threshold match the published values. A series whose root does not match should be ignored.

## 6. Verifying a spend

`openClaim` receives the raw transaction in its legacy serialisation (no witness data) and, for each input it proves, the input index and the leaf with its Merkle branch. One claim may prove several inputs of one transaction, so a sweep of twenty listed outputs in one transaction is one claim. For each input the contract must:

1. Verify the leaf against the series' `listRoot`.
2. Parse the transaction. In an `OUTPUT` series, require that the named input references the leaf's `(txid, output index)`. In a `KEY` series there is no such check: the leaf is the key, and step 5 binds the input to it.
3. Compute the transaction ID as double SHA-256 of the bytes.
4. Locate the signature in the input script at the offset the claimant names. It must be a single data push ending in a hash-type byte, with strict DER encoding, which Bitcoin has required of all signatures since BIP 66 in 2015. The contract does not interpret the rest of the script. This loses nothing: no enabled opcode can assemble a 70-byte signature from parts, so whatever the script does, the signature that satisfies `OP_CHECKSIG` appears in it verbatim.
5. Rebuild the legacy signature hash: every input script emptied, this input's script replaced by the script being spent, the 4-byte hash type appended, hashed twice. In an `OUTPUT` series the script being spent is `<pubkey> OP_CHECKSIG`. In a `KEY` series the claimant states which of two forms the spent output had, and the contract builds it from the key: `<pubkey> OP_CHECKSIG`, or the pay-to-public-key-hash script `OP_DUP OP_HASH160 <hash> OP_EQUALVERIFY OP_CHECKSIG`, where the hash is RIPEMD-160 of SHA-256 of the key (both are precompiles). The signature verifies only against the form that was really spent. Hash type is handled as Bitcoin does: the low five bits select `ALL`, `NONE` or `SINGLE`, any other value behaves as `ALL`, and `0x80` is `ANYONECANPAY`. In the `SIGHASH_SINGLE` case where the input index exceeds the output count, the hash is the constant 1. In an `OUTPUT` series the contract checks the signature against 1, since the outpoint check already ties the input to the listed coin. In a `KEY` series it refuses this case: a signature over a constant fits any transaction, so it would not show the key was used for this one.

The contract blanks the input scripts once per transaction and builds each input's message from that copy with three bulk memory copies (`MCOPY`), so proving many inputs of one transaction costs little more than proving one.
6. Call `ecrecover` with both recovery values and require the result to equal the last 20 bytes of the Keccak-256 hash of the key's 64 coordinate bytes.

**What a `KEY` proof shows.** A valid signature by the genesis key over an input of a transaction that Bitcoin confirmed. The contract does not see the output being spent; it relies on Bitcoin having accepted the transaction, and on the signature, which nobody else can make. Outputs paid to the key in SegWit form use a different signature hash and are not provable in this version; whether any exist is a pre-launch check (section 14).

**Large transactions.** A quantum sweep would likely batch hundreds of old coins into one transaction, so size matters. Measured, on transactions of P2PK-style inputs signed with a test key: one claim proves an input of a 97 kB transaction (850 inputs) for about 5.2 million gas, 20 of its inputs for about 6.8 million, and transactions up to about 165 kB fit under Ethereum's per-transaction cap of 2^24 gas, calldata included. Bitcoin's relay policy caps standard transactions at 100 kB, so any normally relayed spend can be proven. A miner can include non-standard transactions up to about 1 MB; a spend placed in one larger than about 165 kB could not be proven by this version. `uploadTx` (not yet built) would store a transaction in pieces as contract code and remove the calldata part of the cost; with a cheaper parser it should raise the ceiling to a few hundred kB. Hiding a spend this way needs a miner's deliberate cooperation, and is a known limit until then.

## 7. The Bitcoin header chain

### 7.1 Storage

The contract stores one checkpoint at deployment: a header's hash, height, target, cumulative work, the 11 timestamps up to it and the first timestamp of its difficulty epoch. Together these are the *context* the next header is checked against.

Headers are relayed in runs of 1 to 2,016. For each run it stores the hash of its context after every 144 headers, its parent run, the height at which it attaches, its first and last heights, its cumulative work, a hash of its start and end contexts, a Keccak Merkle root over its header hashes, its relayer, and one jump pointer (7.3).

### 7.2 `extend`

`extend(parentRun, attach, context, parentHeaders, headers)` is open to anyone. If `attach` is the parent run's last height, the caller supplies the context there, which must hash to the stored end context. If `attach` is inside the parent run (a fork), the caller supplies a stored context at or below `attach` (the run's start, or one of the checkpoints stored every 144 headers) and the parent's headers from there to the next stored context. The contract replays them, takes the context at `attach` on the way, and requires the replay to end exactly on the next stored context, which pins every replayed header. A fork therefore resends at most 144 parent headers: measured, about 0.75 million gas of execution for a fork near the end of a full run, against 14 million when the whole run had to be resent.

For each new header the contract checks:

- the parent hash links to the previous header;
- double SHA-256 of the header is at or below its stated target;
- the target equals the previous one, except at every 2,016th height, where it must equal Bitcoin's retarget of the previous target by the epoch's actual timespan, clamped to a factor of four and capped at the proof-of-work limit;
- the timestamp exceeds the median of the previous 11. The contract uses the equivalent test "greater than at least 6 of the 11", which needs no sort; a randomised test checks the two agree;
- the timestamp is no more than two hours ahead of `block.timestamp`.

A run identical to one already stored under the same parent is refused.

### 7.3 Ancestry

Every run has a parent pointer and a jump pointer to a run further back, chosen by the skew-binary rule: if the parent's jump and the jump's jump span equal distances, jump past both; otherwise jump to the parent. Whether a header at height `h` in run `r` is **under** a tip is then answered by walking back from the tip, taking the jump whenever it does not overshoot `r`. Any ancestor is reached in a number of steps logarithmic in the number of runs, however many forks there are.

This replaces v1.1's lineage cap and checkpoint advance. There is no fork limit to fill and no deep-reorganisation horizon: the contract follows any reorganisation the proof of work supports. Measured: an ancestry check over 400 runs costs about 29,000 gas.

### 7.4 The heaviest tip

The heaviest tip is the stored run end with the most cumulative work. On a tie, the tip stored first stays the heaviest.

The contract keeps one timestamp, `lastSwitch`. It is set to `block.timestamp` whenever `extend` makes a tip heaviest that is not a descendant of the previous heaviest tip. Extending the heaviest tip itself does not change it.

### 7.5 Cost

Measured: a full run of 2,016 headers costs about 13.5 million gas of execution, about 6,700 a header, or about 8,000 a header with calldata, and fits in one transaction. Bitcoin produces about 52,600 headers a year: about 420 million gas, or about $100 at 0.17 gwei and ETH at $1,433 (8 December 2026), and about $6,000 if fees sat at 10 gwei all year.

## 8. Claims

### 8.1 Commit and open

`commitClaim(series, commitment)` takes the 250 USDC bond and records `keccak256(series, leaves, claimant, salt)`. It must be called at or before `commitDeadline`.

`openClaim` must follow between 2 blocks and 24 hours later. It reveals the commitment and must pass, in addition to section 6:

- the spend's block header is in a stored run, shown by a Merkle branch;
- the transaction's Merkle branch reaches that header's Merkle root;
- the branch of the block's coinbase transaction (position 0) is supplied and has the same length as the transaction's branch;
- the transaction is not exactly 64 bytes long;
- the block's height is above `startHeight` and at or below `endHeight`;
- the block is under the heaviest tip with at least `k` headers above it.

The two Merkle rules close both leaf-and-node confusions in Bitcoin's transaction tree: a node passed off as a transaction, and a 64-byte transaction passed off as a node to "prove" a deeper leaf.

The bond is returned on open. A commitment that is not opened in time lapses and its bond goes to the series' bounty pool. The commitment hides nothing of substance; it stops a bot copying an `openClaim` call from the mempool.

### 8.2 Finalising

`finalize(claimId)` is accepted when both hold:

- the claim's window (`W`, or `W_rival` if flagged) has passed since it opened;
- `block.timestamp − lastSwitch ≥ D`.

It then asks one question: is the claimed block under the heaviest tip? If yes, the claim is **Finalised** and each listed output it proved is marked spent for the series, once. If no, the claim is **Failed**.

**The series resolves YES when the number of distinct marked outputs reaches its `threshold`.** In a `KEY` series the threshold is 1 and the first Finalised claim resolves it. Proofs short of the threshold pay nothing: if the series ends with 19 of 20, NO wins.

The second condition is the rule against last-minute reveals. Any change of the heaviest chain, in either direction, gives everyone a full day to answer with more headers before any claim can settle.

*Worked trace.* A true claim opens on day 0 and nobody relays further headers. A miner with 20% of the hash power has mined privately from below the claim's block and on day 6 holds a fork of about 170 blocks, heavier than the seven headers the contract knows. The real chain, mined by the other 80%, is by then about 690 blocks past the claim. The miner posts it an hour before `W` ends; `lastSwitch` is set and nothing can finalise for 24 hours. Any YES holder relays the real chain in one transaction. `lastSwitch` is set again. The miner cannot answer: its fork grows at a quarter of the real rate. A day later the claim finalises. The honest side needed one relay, at any time in a 24-hour window.

### 8.3 Retry

A claim can fail honestly: a real reorganisation drops the block and the coin is spent again in another, possibly by a different transaction. So for `W` after a claim fails, anyone may commit and open one further claim for the same leaves, even after `commitDeadline`. Its block may be up to 144 blocks above `endHeight`. A retried claim that fails opens no further retry.

This softens the height boundary in one case only, and it cannot be used to stretch a series at will. A retry exists only after a claim that was opened in bounds has failed, which requires a spend that really confirmed at or below `endHeight` and was then reorganised away.

### 8.4 Claim states

| State | Entered when | Leaves when |
|---|---|---|
| Committed | `commitClaim` | `openClaim`, or it lapses |
| Lapsed | 24 hours pass with no `openClaim` | Terminal. Bond to the bounty pool. |
| Open | `openClaim` succeeds | `finalize` |
| Finalised | `finalize` finds the block under the heaviest tip | Terminal. Its outputs count toward the threshold. |
| Failed | `finalize` finds it is not | A retry opens, or `W` passes |
| Expired | `W` passes after failure with no retry, or the retry fails | Terminal |

### 8.5 Series states

| State | Rule |
|---|---|
| Live | Minting until the mint cut-off. Merging at any time. Claims until `commitDeadline` (section 5.2). |
| Resolved YES | Finalised claims have marked `threshold` distinct outputs. Other claims on the series close and their bonds are returned. |
| Resolved NO | `commitDeadline + W` has passed and every claim is Lapsed or Expired. |

`resolveNo` is impossible while any claim is Committed, Open or Failed. Collateral cannot leave on the NO side while a true claim can still succeed.

### 8.6 The rival-chain guard

The guard is for one situation: Bitcoin has split into two chains that are both being mined, and it is not yet clear which will be heavier. A week may be too short to pay out on.

`flagRival(claimId, rivalRun)` may be called by anyone. If the claimed block is not under the end of the named run, and that run reaches at least 144 heights above the claimed block, the claim's window becomes `W_rival`. The side that would lose under the current heaviest chain has the reason to call it.

It can also be triggered by a miner who builds 144 private blocks, which the worked trace shows a 20% miner can do in about five days. That costs them real mining and buys only delay: the claim still finalises on the heaviest chain, 23 days later. The guard trades speed for safety and cannot change an outcome.

## 9. Tokens, collateral and yield

### 9.1 Pair mechanics

- `mint(series, n)`: pulls `n × 1.001` USDC. `n` USDC is collateral; `n × 0.001` goes to the series' bounty pool. Mints `n` YES and `n` NO. Reverts above the series cap, and once the heaviest tip is within 4,320 blocks (about 30 days) of `endHeight`. The cut-off stops a late minter buying NO at the end to take a share of bounty fees that earlier holders paid.
- `merge(series, n)`: burns `n` YES and `n` NO, pays `n` USDC. Interest earned stays in the series.
- `redeem(series, n)`: after resolution, burns winning tokens and pays each its share of the series' assets (9.3); a NO token also takes its share of the bounty pool.
- `roll(from, to, n)` (not yet built): redeems `n` winning tokens of a resolved series and mints pairs in another with the proceeds.

`permit` on YES and NO is not yet built. They trade on any exchange; the YES price is the market's probability.

### 9.2 Where the collateral sits

All collateral is supplied to Aave v3's USDC market on Ethereum at mint and withdrawn at merge or redeem. The contract holds the interest-bearing receipt token. One venue, fixed at deployment, no discretion. Bounty pools and bonds are held as plain USDC and earn nothing.

Aave is used because it is the simplest large venue for a contract with no owner: USDC in, USDC out, no permission, no conversion into another token, same-transaction withdrawal. Other permissionless lenders exist and none is larger. Tokenised Treasury bills pay a similar rate and admit only approved investors.

### 9.3 Accounting

The contract runs one pooled position with internal shares, one balance per series.

- `gross` is the contract's Aave balance plus any unwound USDC held for collateral.
- `deposited` is all collateral ever supplied; `withdrawn` is everything ever paid to holders from the position, principal and interest alike.
- `paidOut` is the protocol share already sent to `feeRecipient`.
- Cumulative interest is `gross + withdrawn + paidOut − deposited`: everything the position has earned, wherever it has gone.
- `highWater` is the largest value cumulative interest has reached at any accrual.
- On every mint, merge, redeem and `skim`, before moving money, the contract accrues: if cumulative interest exceeds `highWater`, 25% of the excess is added to `protocolAccrued` and `highWater` is raised to the new value.
- `skim` sends `protocolAccrued` to `feeRecipient`, adds it to `paidOut` and sets it to zero.

Counting what has left the position matters. Without `paidOut`, each payment to the protocol would drop the position below its own high-water mark and the next stretch of interest would go uncharged; without the interest part of `withdrawn`, every winner's redemption would do the same. A Lean model of these rules (section 14) proves that the protocol is never credited more than a quarter of interest, that deposits are never charged as interest, that a payout cannot touch holders' money, and that holders are covered for their collateral whenever there is no unrecovered loss. The model counts principal withdrawals; extending it to interest paid to holders is open.
- `net = gross − protocolAccrued`. A share is worth `net ÷ total shares`.
- Mint issues shares for `n` USDC at the current share value. Merge burns shares worth exactly `n` USDC.
- At resolution a series' assets are its shares times the share value. Each winning token redeems for `series assets ÷ winning supply`.

Consequences, by construction:

- Winners receive principal plus 75% of the interest their series earned, including interest on collateral that was later merged out.
- `skim()`, callable by anyone, pays `protocolAccrued` to `feeRecipient`. It cannot reach principal or the holders' share.
- If Aave returns less than was supplied, the loss falls on all series in proportion to their shares, and a winning token redeems for less than 1 USDC. The protocol takes no share of a loss and no interest until the previous high is regained.

### 9.4 If Aave is short of cash

Aave lends deposits out; typically about three quarters is lent. If a withdrawal cannot be met in USDC, `redeem` and `merge` pay the shortfall in the Aave receipt token itself. The holder then owns a direct claim on Aave and can withdraw it as borrowers repay. Nobody waits on the contract.

Aave also rounds receipt-token balances down, so the books can exceed the position by a few millionths of a dollar. Every payment is capped at what the position holds, and emptying it withdraws the whole balance; the dust stays with Aave. (Found by the mainnet-fork test.)

### 9.5 The guardian

`unwind()`, callable only by `guardian`, permanently stops further supplying and withdraws as much of the Aave position as Aave can pay into plain USDC held by the contract. If Aave is short of cash it may be called again later to withdraw the rest; until then the remainder stays in Aave's receipt token and is paid out in kind as in 9.4. It cannot send funds anywhere, change any rate, or be replaced. Its purpose is to react if Aave is compromised. The worst a malicious guardian can do is switch the yield off.

## 10. Bounty

Each series has a bounty pool in plain USDC, funded by the 0.10% mint fee and by lapsed bonds. It is a public, growing balance.

- **If the series resolves YES:** the pool owes 0.02 USDC per header to the relayer of each run on the winning chain whose headers are above `startHeight` and at or below the tip at finalisation. The total is known from the two heights, so nothing is iterated: at finalisation the contract sets aside `min(pool, 0.02 × headers)` for refunds and pays the remainder to the claimants whose Finalised claims marked the outputs that reached the threshold, in proportion to the outputs each marked. Each relayer then collects with `claimRefund(series, runId)`, pro rata if the pool was too small.
- **If the series resolves NO:** each NO token redeemed also takes the pool divided by the NO supply at resolution.

The refund is a flat dollar amount because relaying is paid in ETH and the contract has no price feed. Paying near cost means someone who relays the headers and is beaten to the claim still recovers most of their gas, and a bot that copies a relay call earns about what it spends.

Headers below `startHeight`, the catch-up `createSeries` requires, are paid by the series' creator and are not refunded.

## 11. Economics

### 11.1 What each party earns

**YES buyer.** Pays the YES price, receives 1 USDC plus interest if the series resolves YES. At 5 cents this is roughly 20 to 1.

**NO underwriter.** Mints pairs, sells YES, holds NO. In a year with no move, earns the YES premium plus 75% of the interest:

| YES sold at | Interest at 3.8% (holders' 75%) | Return on 1 USDC locked |
|---|---|---|
| 3 cents | 2.85% | about 5.8% |
| 5 cents | 2.85% | about 7.8% |
| 9 cents | 2.85% | about 11.8% |

In a year with a move, loses the collateral less the premium.

**Protocol (`feeRecipient`).** 25% of interest on all collateral outstanding. No entry fee.

| Collateral outstanding | Aave at 2% | At 3.8% | At 5% |
|---|---|---|---|
| 2 million USDC | 10,000 | 19,000 | 25,000 |
| 10 million USDC | 50,000 | 95,000 | 125,000 |
| 50 million USDC | 250,000 | 475,000 | 625,000 |

USDC per year. 3.8% is a recent third-party reading of Aave's USDC supply rate, which has ranged from about 3.6% to 4.4%. Income follows interest rates and the size of the float, and nothing else.

**Claimant.** The bounty pool, less relay refunds, shared by outputs proven where the threshold is above 1.

**How the three markets should price.** GENESIS is the rarest event and should trade lowest. SATOSHI-1K sits above it: it also pays on a large quantum sweep that never touches the genesis key. CANARY trades far higher than both, because ordinary early miners trigger it. The gaps between them are themselves information: CANARY high with SATOSHI-1K low reads as old miners waking; both high reads as a systematic taking of exposed keys.

### 11.2 Why interest and not an entry fee

An entry fee is a spread on the odds. At a YES price of 3% to 9%, even 0.25% is a visible cost and a reason to stay out. The 0.10% bounty fee is kept because it is not income: it is what pays for a YES to be proven, and it returns to NO holders if none is. A share of interest costs the buyer nothing they must pay in, recurs for as long as collateral stays, and scales with the market. Competing venues already pay holders: Kalshi about 3.75% to 4% on balances, Polymarket 4% on positions in selected markets (third-party reports, December 2026). Holders here keep about 2.85%.

### 11.3 Is the bounty enough to get a YES proven?

One series: 3 million USDC of collateral, a true spend in month 11, no header relayed before it. ETH at $2,000 is an illustration.

| Item | Amount |
|---|---|
| Bounty pool (0.10% of 3 million) | 3,000 USDC |
| Headers to relay | about 48,200 |
| Gas, at about 8,000 each (measured) | about 385 million |
| Cost at 1 gwei | about 0.39 ETH, about $770 |
| Cost at 10 gwei | about 3.9 ETH, about $7,700 |
| Relay refund at 0.02 USDC a header | about 960 USDC |

At 1 gwei the pool covers the proof about four times over. At 10 gwei it falls short by more than half, and the proof then leans on YES holders, whose own positions in such a series far exceed the cost. A series much below 3 million USDC relies on YES holders acting in their own interest.

### 11.4 Capacity

The series cap of 10 million USDC bounds what a miner cartel could gain by censoring one list. There is no formula for the right figure. It is a judgement and should start low. It binds only this deployment: anyone can deploy a copy, so the total staked on one event cannot be limited by any contract.

## 12. Security

### 12.1 What an attacker can do

A false YES is impossible without a listed key. The remaining attacks aim to stop or cancel a true YES.

| Attack | Who | Cost to them | Result |
|---|---|---|---|
| Hidden fork revealed late | A minority miner | The mining spent; losing blocks earn nothing | Fails if any YES holder relays the real chain within `D` |
| Published reorganisation of the spend's block | A majority of hash power | Almost nothing direct; the attacker's blocks become the chain. The cost is doing it in public. | Cancels the claim. The spend must then be kept out. |
| Censorship of the spend | A majority of hash power, for the life of the series | The fees on one transaction | No claim can open |
| Flooding with forks | Anyone | Real proof of work per header | Costs the attacker mining; adds runs, which ancestry walks in logarithmic steps (section 7.3). Nothing to fill or block. |

Against a minority, the design is strong. Against a colluding majority of Bitcoin miners it is exactly as safe as a Bitcoin payment, and no safer. No contract on another chain can repair censorship on Bitcoin.

### 12.2 Forks

The contract's Bitcoin is **the chain with the most cumulative SHA-256d work that descends from the checkpoint and obeys the original header format and difficulty rule.** It reads headers only.

| Fork | Contract's behaviour | Result |
|---|---|---|
| Soft fork that freezes the listed coins, with majority hash power | Follows the freezing chain | No spend can confirm. NO wins. |
| Split into two live chains under the same rules | Follows the one with more work; ignores names and tickers | A spend counts only on the heavier chain |
| Fork that changes proof of work, header or difficulty rule | Cannot read the new chain; follows the old one while it is mined | A spend on the new chain never counts |
| Theft, then a fork that reverses it | If the reversal becomes heaviest within the window, the claim fails. Later, YES is already paid. | Depends on speed |

Paying on "any chain" is not a safe alternative: after a freeze, the holder of a cracked key could mine a short private chain and collect. If Ethereum itself splits, USDC and the Aave position are honoured only on the chain their issuers choose.

### 12.3 What you trust

- secp256k1 and SHA-256.
- Bitcoin's hash power not colluding, for the life of a series.
- One party on each side willing to act. A YES holder must commit a true claim and relay the real headers within `D` of a false fork. A NO holder must do the same against a claim built on a private fork. Proof of work decides between them; neither is paid for defence except by their own position.
- Ethereum remaining live for those windows.
- The published target for each market: one key, or the output of published code.
- **Circle**, which can freeze USDC held by the contract or by any holder.
- **Aave**, whose governance can upgrade it and whose solvency and liquidity decide whether principal returns in full and in USDC.
- **The guardian**, not to switch the yield off without cause.

You do not trust an oracle, a bridge or the deployer. Nobody decides the outcome. Two parties hold the money it is paid in.

## 13. Limits

- **It cannot tell Satoshi from a thief.** A quantum attacker who takes a listed coin, or the genesis key's tips, triggers the same payout. The instrument is "Satoshi or Shor".
- **A threshold can be approached and not reached.** Someone could move 19 listed outputs to rattle the market and stop. SATOSHI-1K then pays NO. The threshold is a guard against false entries, bought at the price of ignoring small true moves; GENESIS and CANARY are the markets for those.
- **GENESIS covers little bitcoin.** Its value is as a signal. A holder hedging a large supply shock wants SATOSHI-1K.
- **A quantum break reaches Ethereum too.** Any Ethereum account that has sent a transaction has an exposed key. The contract has no key. A holder should keep tokens in an address that has never sent a transaction, or a contract wallet not secured by a bare ECDSA key. The payout is in dollars and must still be collected on Ethereum.
- **It is not insurance on bitcoin.** It pays a fixed dollar per token if its market's condition is met. It does not pay on an attack that takes other coins, on a key shown off by a signed message with no confirmed transaction, or on a move after the series ends.
- **The key holder is an insider** and can buy YES before moving a coin. NO is a bet against that person.
- **A freeze of USDC is plausible.** A contract that pays on a possible theft and holds a regulated dollar is an address an issuer could be asked to freeze. Nothing mitigates this.
- **A new Bitcoin spend path without an ECDSA signature**, such as a post-quantum rescue route, would let a listed coin move with no provable YES.
- **The interest makes it look like an investment.** A token that pays interest, with a share to the launcher, is closer to an investment product than a wager. `feeRecipient` is a permanent public link to whoever is paid. Event contracts are regulated in many places. This needs legal advice before deployment.
- **The market may be thin.** Whether enough NO capital appears is the main commercial unknown.
- **It can be copied** with a smaller protocol share. The share holds only while this deployment is where the liquidity is.

## 14. Before deployment

**Measured so far (contracts/test)**

1. Header relay: a full 2,016-header run, about 13.5 million gas of execution; about 8,000 a header with calldata.
2. `openClaim` for the real block-170 spend: about 320,000 gas; the signature check alone, about 72,000.
3. Large transactions: 97 kB with 850 inputs, about 5.2 million gas for one input and 6.8 million for 20; the ceiling for one claim is about 165 kB.
4. A fork from inside a full run: about 0.75 million gas of execution.
5. Ancestry over 400 runs: about 29,000 gas.
6. Mint, merge and redeem against the real Aave v3 pool and USDC on a mainnet fork: about 435,000, 92,000 and 107,000 gas. On 999,000 USDC over 30 days Aave paid 2,563.39 USDC of interest; the YES holder received 1,922.54 (75.0%) and the protocol 640.85 (25.0%).

**Must still be measured**

1. `openClaim` for transactions above 165 kB, once `uploadTx` exists.

**Must be tested**

1. The transaction parser, signature hash and signature check against every historical P2PK spend on Bitcoin, which supplies thousands of real vectors, including every hash type that has occurred.
2. Header rules against every real retarget boundary, and against recorded stale blocks and reorganisations.
3. The claim and series state machines, including lapse, failure, retry, the `D` rule and the rival flag.
4. Yield accounting on a mainnet fork: interest accrual and the 25% split are tested on real Aave. A loss, the in-kind payout when Aave is illiquid, and `unwind` are tested against a stand-in only, since they cannot be produced on a copy of mainnet without changing Aave's state by hand.
5. The list derivation code, run independently by at least two parties, with matching roots, and compared entry by entry against Lerner's and Lopp's lists.
6. For GENESIS: every output currently paid to the genesis key, by script form, to confirm that the two supported forms cover them and to find any in SegWit form.
7. Base rates from chain history: how many CANARY outputs, and how many SATOSHI-1K outputs, were spent in each past year. This sets expectations for price and tests whether 20 is the right threshold.

**Already machine-checked (Lean 4, model of this specification, not of code)**

A hand-written Lean 4 model accompanies this document (`lean/`). It was written from v1.1 of the rules, before the code; the contracts were then tested against the same properties. Forty-four theorems are proven with no unproven steps and no added axioms. The main results:

1. *Yield accounting (9.3).* The protocol's total credit never exceeds a quarter of the highest cumulative interest. Deposits are never charged as interest. After a loss the protocol earns nothing until the previous high is regained. Paying the protocol leaves holders' money unchanged. With no unrecovered loss, holders are covered for all collateral owed.
2. *Settlement (8.4, 8.5).* A series that resolves YES has met its threshold and one that resolves NO has not. YES and NO are each final. NO cannot be reached before the commit deadline or while any claim is pending.
3. *Finalising (8.2).* After any change of the heaviest chain, nothing can finalise for `D`. If the honest side relays within `D` of each change, `finalize` can only ever run while the heaviest chain is the real one. Without the `D` rule that property fails, shown by a counterexample.
4. *Ancestry (v1.1 design).* The lineage walk answers "is this block under the tip?" exactly as following parent links block by block would: it never says yes wrongly, and it always says yes within the cap when the answer is yes.
5. *Lineage cap and checkpoint (v1.1 design, since replaced by jump pointers).* If no more than 64 forks join the heaviest chain between checkpoint advances, the cap never blocks it, over any number of periods. More than 64 in one period does block it, so the cap is a real limit and the checkpoint advance is what keeps it from binding.
6. *Distinct outputs (5.1, 8.2).* The marked set never contains an output twice, every marked output was proven by a finalised claim, and proving one coin any number of times counts once. Twenty proofs of one coin cannot meet a threshold of twenty.
7. *Bounty (10).* Relay refunds plus the claimants' share equal the pool exactly. Relayers are paid in full whenever the pool covers them, and no relayer is ever paid more than the per-header rate.

These are proofs about a model written by hand from this document. They show the rules are consistent with their stated properties. They do not show that code implements the rules, and they cannot show that the cryptography (signatures, hashes, proof of work) holds or that the economics work. Not yet modelled: spend verification (6), the header checks themselves (7.2), the jump-pointer ancestry of v1.2 (7.3), interest paid to holders (9.3), and per-series share accounting across several series.

**Must be reviewed**

1. Two independent security audits. The contract cannot be fixed after deployment.
2. Legal review of the event contract, the interest and the fee recipient.

**Must be decided by the deployer**

`feeRecipient`, `guardian`, the series cap, the SATOSHI-1K threshold, and whether to keep the proposed `k`, `W`, `D`, bounty fee and 25% share.

## 15. Interface

As implemented. Full source in `contracts/src`.

```solidity
// HeaderStore: the Bitcoin header chain
struct Ctx { bytes32 hash; uint32 height; uint32 bits; uint32 epochStart; uint256 cumWork; uint32[11] times; }
function extend(uint256 parentRun, uint32 attach, Ctx calldata ctx, bytes calldata parentHeaders, bytes calldata headers) external;
function isUnder(uint256 run, uint256 height, uint256 tip) external view returns (bool);
function headerInRun(uint256 run, uint256 height, bytes calldata header, bytes32[] calldata branch) external view returns (bytes32);
function best() external view returns (uint256);
function checkpointCtx(uint256 run, uint256 k) external view returns (bytes32); // context after k x 144 headers
function bestHeight() external view returns (uint256);
function lastSwitch() external view returns (uint256);

// SpendVerifier: list membership, signature, inclusion
enum Kind { OUTPUT, KEY }
struct InputProof {
    bytes32 txid; uint32 vout; uint64 value; bytes pubkey;   // txid, vout, value zero in a KEY series
    bytes32[] leafBranch; uint256 leafIndex;
    uint256 inputIndex; uint256 sigPushOffset; bool pkhForm;
}

// Tripwire: series, tokens, claims, yield
uint256 public constant BOUNTY_FEE_BPS = 10;          // 0.10% of each mint
uint256 public constant PROTOCOL_YIELD_BPS = 2500;    // 25% of interest
address public immutable feeRecipient;
address public immutable guardian;

function createSeries(bytes32 listRoot, Kind kind, uint32 threshold) external returns (uint256 series);
function markEnd(uint256 series) external;            // once endHeight + k is relayed
function mint(uint256 series, uint256 pairs) external;
function merge(uint256 series, uint256 pairs) external;
function redeem(uint256 series, uint256 amount) external;

function commitClaim(uint256 series, bytes32 commitment) external returns (uint256 claimId);
function commitRetry(uint256 failedClaim, bytes32 commitment) external returns (uint256 claimId);
struct OpenArgs {
    uint256 claimId; bytes32 salt; InputProof[] inputs; bytes btcTx;
    bytes32[] txBranch; uint256 txPosition; bytes coinbaseTx; bytes32[] coinbaseBranch;
    uint256 runId; uint256 height; bytes header; bytes32[] headerBranch;
}
function openClaim(OpenArgs calldata a) external;
function flagRival(uint256 claimId, uint256 rivalRun) external;
function finalize(uint256 claimId) external;
function lapse(uint256 claimId) external;
function expire(uint256 claimId) external;
function closeClaim(uint256 claimId) external;
function resolveNo(uint256 series) external;

function claimBounty(uint256 claimId) external;
function claimRefund(uint256 series, uint256 runId) external;   // relayer's share, after a YES

function skim() external;        // pays the protocol's accrued share to feeRecipient
function unwind() external;      // guardian only
```

Not yet built: `uploadTx`, `roll`, `permit`.

## 16. Prior art

- **Bitcoin header relays on Ethereum.** BTC Relay (2016) and the relay used by tBTC verify Bitcoin headers and Merkle proofs in a contract. Summa's "stateless SPV" checks a short header run with no standing relay.
- **Quantum bounties.** Project Eleven's Q-Day Prize (2025) offers 1 BTC for breaking an elliptic-curve key on a quantum computer, paid and judged by its sponsor.
- **Prediction markets.** Polymarket and Kalshi list the same question and settle it by label and vote.

The author knows of no deployment that verifies a Bitcoin spend signature inside a contract and settles a market on it. No systematic search has been made.

## 17. Sources

- Babbush et al., "Securing Elliptic Curve Cryptocurrencies against Quantum Vulnerabilities", arxiv.org/abs/2603.28846. Figures from its abstract.
- BIP 361, "Post Quantum Migration and Legacy Signature Sunset": bips.dev/361.
- Patoshi fingerprint and lists: Lerner, "The Return of the Deniers and the Revenge of Patoshi" (2019); Lopp's list as summarised at chainquery.com/sources/patoshi. Recent activity on listed addresses: tokenpost.com/news/investing/70560.
- Prediction markets, December 2026: polymarket.com/event/will-satoshi-move-any-bitcoin-in-2026; shattered.io/satoshi-bitcoin-polymarket-odds-arkham-label-spike; news.kalshi.com/p/odds-satoshi-moves-bitcoin-drop.
- Yield paid by other venues: blocmates.com (Polymarket holding rewards); defirate.com (Kalshi and Polymarket compared).
- Aave USDC supply rate: defillama.com/yields (aEthUSDC pool); lend.finance.
- Ethereum precompile costs: `ecrecover` 3,000 gas; `sha256` 60 + 12 per word. Solana equivalent, not used here: `secp256k1_recover`, 25,000 compute units.
