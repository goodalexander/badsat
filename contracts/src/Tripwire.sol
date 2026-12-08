// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20, IAavePool, IBtcRelay} from "./Interfaces.sol";
import {SeriesToken} from "./SeriesToken.sol";
import {SpendVerifier} from "./SpendVerifier.sol";
import {BtcLib} from "./BtcLib.sol";

/// @title Satoshi Tripwire: a USDC market on whether listed Bitcoin outputs or keys are spent.
/// @notice Implements specification v1.1. Not audited. No owner, no upgrade, no pause.
contract Tripwire {
    // ------------------------------------------------------------------ errors
    error NotLive();
    error CutOff();
    error OverCap();
    error StaleTip();
    error BadState();
    error TooEarly();
    error TooLate();
    error WrongCommitment();
    error OutOfRange();
    error NotUnderBest();
    error NotGuardian();
    error NothingDue();
    error BadThreshold();

    // ------------------------------------------------------------------ parameters (spec section 4)
    uint256 public constant K = 6;
    uint256 public constant W = 7 days;
    uint256 public constant W_RIVAL = 30 days;
    uint256 public constant D = 24 hours;
    uint256 public constant RIVAL_LEN = 144;
    uint256 public constant COMMIT_SLACK = 14 days;
    uint256 public constant BACKSTOP = 730 days;
    uint256 public constant OPEN_MIN_BLOCKS = 2;
    uint256 public constant OPEN_WINDOW = 24 hours;
    uint256 public constant RETRY_EXTRA = 144;
    uint256 public constant BOND = 250e6;
    uint256 public constant BOUNTY_FEE_BPS = 10;
    uint256 public constant PROTOCOL_YIELD_BPS = 2500;
    uint256 public constant RELAY_REFUND = 20_000; // 0.02 USDC per header
    uint256 public constant FRESH = 2 hours;

    /// Deployment parameters. Mainnet: seriesLength 52,560, mintCutoff 4,320, cap 10,000,000e6.
    uint256 public immutable seriesLength;
    uint256 public immutable mintCutoff;
    uint256 public immutable seriesCap;

    IERC20 public immutable usdc;
    IERC20 public immutable aToken;
    IAavePool public immutable pool;
    IBtcRelay public immutable relay;
    address public immutable feeRecipient;
    address public immutable guardian;

    // ------------------------------------------------------------------ series
    enum Status { LIVE, YES, NO }

    struct Series {
        bytes32 listRoot;
        SpendVerifier.Kind kind;
        uint32 threshold;
        uint32 startHeight;
        uint32 endHeight;
        uint64 created;
        uint64 commitDeadline; // 0 until markEnd, or the backstop
        Status status;
        SeriesToken yes;
        SeriesToken no;
        uint256 collateral; // principal outstanding (pairs)
        uint256 shares; // share of the pooled Aave position
        uint256 bountyPool;
        uint32 pending; // claims Committed, Open or Failed
        uint32 marked; // distinct outputs proven spent
        // resolution
        uint256 winningSupply;
        uint256 finalRun;
        uint32 finalHeight;
        uint256 refundReserve;
        uint256 claimantPool;
        uint256 noBounty; // bounty left for NO redeemers
    }

    Series[] internal series;
    mapping(uint256 => mapping(bytes32 => bool)) public isMarked;
    mapping(uint256 => mapping(uint256 => bool)) public refundPaid; // series => run => paid

    // ------------------------------------------------------------------ claims
    enum CStatus { COMMITTED, LAPSED, OPEN, FINALISED, FAILED, EXPIRED, CLOSED }

    struct Claim {
        uint256 series;
        address claimant;
        bytes32 commitment;
        uint64 committedAt;
        uint64 commitBlock;
        CStatus status;
        uint64 openedAt;
        uint64 window;
        uint64 failedAt;
        uint256 run;
        uint32 height;
        bool isRetry;
        bool retried;
        bool bountyPaid;
        uint32 newMarks;
        bytes32 leavesHash;
    }

    Claim[] internal claims;

    struct OpenArgs {
        uint256 claimId;
        bytes32 salt;
        SpendVerifier.InputProof[] inputs;
        bytes btcTx;
        bytes32[] txBranch;
        uint256 txPosition;
        bytes coinbaseTx;
        bytes32[] coinbaseBranch;
        uint256 runId;
        uint256 height;
        bytes header;
        bytes32[] headerBranch;
    }

    mapping(uint256 => bytes32[]) internal claimLeaves;

    // ------------------------------------------------------------------ vault (spec section 9.3)
    uint256 public totalShares;
    uint256 public deposited; // all principal ever supplied
    uint256 public withdrawn; // all collateral value ever paid to holders
    uint256 public paidOut; // all interest ever paid to the protocol
    uint256 public highWater;
    uint256 public protocolAccrued;
    uint256 public idleCollateral; // collateral held as plain USDC after unwind
    bool public unwound;

    event SeriesCreated(uint256 indexed id, bytes32 listRoot, SpendVerifier.Kind kind, uint32 threshold, uint32 startHeight, uint32 endHeight);
    event Committed(uint256 indexed claimId, uint256 indexed series, address claimant, bool retry);
    event Opened(uint256 indexed claimId, bytes32 txid, uint256 height);
    event Finalised(uint256 indexed claimId, uint32 newMarks);
    event Failed(uint256 indexed claimId);
    event Resolved(uint256 indexed series, Status status);

    struct Config {
        address usdc;
        address aToken;
        address pool;
        address relay;
        address feeRecipient;
        address guardian;
        uint256 seriesLength;
        uint256 mintCutoff;
        uint256 seriesCap;
    }

    constructor(Config memory c) {
        usdc = IERC20(c.usdc);
        aToken = IERC20(c.aToken);
        pool = IAavePool(c.pool);
        relay = IBtcRelay(c.relay);
        feeRecipient = c.feeRecipient;
        guardian = c.guardian;
        seriesLength = c.seriesLength;
        mintCutoff = c.mintCutoff;
        seriesCap = c.seriesCap;
        IERC20(c.usdc).approve(c.pool, type(uint256).max);
    }

    // ================================================================== series

    function createSeries(bytes32 listRoot, SpendVerifier.Kind kind, uint32 threshold) external returns (uint256 id) {
        if (threshold == 0 || (kind == SpendVerifier.Kind.KEY && threshold != 1)) revert BadThreshold();
        uint256 best = relay.best();
        (, uint32 endHeight, uint32 endTime,) = relay.runSummary(best);
        if (endTime + FRESH < block.timestamp) revert StaleTip();
        id = series.length;
        string memory tag = string.concat(_hex4(listRoot), "-", _u(threshold), "-", _u(endHeight + seriesLength));
        Series storage s = series.push();
        s.listRoot = listRoot;
        s.kind = kind;
        s.threshold = threshold;
        s.startHeight = endHeight;
        s.endHeight = uint32(endHeight + seriesLength);
        s.created = uint64(block.timestamp);
        s.yes = new SeriesToken(string.concat("Tripwire YES ", tag), string.concat("YES-", tag));
        s.no = new SeriesToken(string.concat("Tripwire NO ", tag), string.concat("NO-", tag));
        emit SeriesCreated(id, listRoot, kind, threshold, s.startHeight, s.endHeight);
    }

    /// @notice Start the 14-day commit slack once the series' end is relayed and buried by K.
    function markEnd(uint256 id) external {
        Series storage s = series[id];
        if (s.commitDeadline != 0) revert BadState();
        if (relay.bestHeight() < uint256(s.endHeight) + K) revert TooEarly();
        s.commitDeadline = uint64(block.timestamp + COMMIT_SLACK);
    }

    function commitDeadline(uint256 id) public view returns (uint256) {
        Series storage s = series[id];
        uint256 backstop = s.created + BACKSTOP;
        if (s.commitDeadline == 0) return backstop;
        return s.commitDeadline < backstop ? s.commitDeadline : backstop;
    }

    // ================================================================== tokens and collateral

    function mint(uint256 id, uint256 n) external {
        Series storage s = series[id];
        if (s.status != Status.LIVE) revert NotLive();
        if (relay.bestHeight() + mintCutoff >= s.endHeight) revert CutOff();
        if (s.collateral + n > seriesCap) revert OverCap();
        _accrue();
        uint256 fee = n * BOUNTY_FEE_BPS / 10_000;
        usdc.transferFrom(msg.sender, address(this), n + fee);
        s.bountyPool += fee;
        uint256 net = _net();
        uint256 sh = (totalShares == 0 || net == 0) ? n : n * totalShares / net;
        _supply(n);
        deposited += n;
        s.shares += sh;
        totalShares += sh;
        s.collateral += n;
        s.yes.mint(msg.sender, n);
        s.no.mint(msg.sender, n);
    }

    function merge(uint256 id, uint256 n) external {
        Series storage s = series[id];
        if (s.status != Status.LIVE) revert NotLive();
        _accrue();
        s.yes.burn(msg.sender, n);
        s.no.burn(msg.sender, n);
        uint256 net = _net();
        uint256 sh = (n * totalShares + net - 1) / net; // round up: the series keeps the interest
        if (sh > s.shares) sh = s.shares;
        s.shares -= sh;
        totalShares -= sh;
        s.collateral -= n;
        withdrawn += n;
        _payOut(msg.sender, n);
    }

    function redeem(uint256 id, uint256 n) external {
        Series storage s = series[id];
        if (s.status == Status.LIVE) revert NotLive();
        _accrue();
        SeriesToken win = s.status == Status.YES ? s.yes : s.no;
        uint256 supply = win.totalSupply();
        uint256 sh = s.shares * n / supply;
        uint256 amount = sh * _net() / totalShares;
        uint256 bounty;
        if (s.status == Status.NO) {
            bounty = s.noBounty * n / supply;
            s.noBounty -= bounty;
        }
        win.burn(msg.sender, n);
        s.shares -= sh;
        totalShares -= sh;
        withdrawn += amount;
        _payOut(msg.sender, amount);
        if (bounty > 0) usdc.transfer(msg.sender, bounty);
    }

    // ================================================================== claims

    function commitClaim(uint256 id, bytes32 commitment) external returns (uint256 cid) {
        Series storage s = series[id];
        if (s.status != Status.LIVE) revert NotLive();
        if (block.timestamp > commitDeadline(id)) revert TooLate();
        cid = _newClaim(id, commitment, false);
    }

    /// @notice A further claim for the same outputs, within W of a failure (spec 8.3).
    function commitRetry(uint256 failedId, bytes32 commitment) external returns (uint256 cid) {
        Claim storage f = claims[failedId];
        if (f.status != CStatus.FAILED || f.isRetry || f.retried) revert BadState();
        if (block.timestamp > f.failedAt + W) revert TooLate();
        if (series[f.series].status != Status.LIVE) revert NotLive();
        f.retried = true;
        f.status = CStatus.EXPIRED;
        series[f.series].pending -= 1;
        cid = _newClaim(f.series, commitment, true);
        claims[cid].leavesHash = f.leavesHash;
    }

    function _newClaim(uint256 id, bytes32 commitment, bool retry) private returns (uint256 cid) {
        usdc.transferFrom(msg.sender, address(this), BOND);
        cid = claims.length;
        Claim storage c = claims.push();
        c.series = id;
        c.claimant = msg.sender;
        c.commitment = commitment;
        c.committedAt = uint64(block.timestamp);
        c.commitBlock = uint64(block.number);
        c.isRetry = retry;
        series[id].pending += 1;
        emit Committed(cid, id, msg.sender, retry);
    }

    function openClaim(OpenArgs calldata a) external {
        Claim storage c = claims[a.claimId];
        Series storage s = series[c.series];
        if (c.status != CStatus.COMMITTED || s.status != Status.LIVE) revert BadState();
        if (msg.sender != c.claimant) revert WrongCommitment();
        if (block.number < c.commitBlock + OPEN_MIN_BLOCKS) revert TooEarly();
        if (block.timestamp > c.committedAt + OPEN_WINDOW) revert TooLate();

        bytes32[] memory leaves = SpendVerifier.verifyInputs(s.kind, s.listRoot, a.btcTx, a.inputs);
        bytes32 lh = keccak256(abi.encode(leaves));
        if (keccak256(abi.encode(c.series, leaves, c.claimant, a.salt)) != c.commitment) revert WrongCommitment();
        if (c.isRetry && lh != c.leavesHash) revert WrongCommitment();
        bytes32 txid = _verifyBlock(a);
        _checkHeight(s, c.isRetry, a.runId, a.height);

        c.status = CStatus.OPEN;
        c.openedAt = uint64(block.timestamp);
        c.window = uint64(W);
        c.run = a.runId;
        c.height = uint32(a.height);
        c.leavesHash = lh;
        claimLeaves[a.claimId] = leaves;
        usdc.transfer(c.claimant, BOND);
        emit Opened(a.claimId, txid, a.height);
    }

    function _verifyBlock(OpenArgs calldata a) private view returns (bytes32) {
        relay.headerInRun(a.runId, a.height, a.header, a.headerBranch);
        return SpendVerifier.verifyInclusion(
            a.btcTx, a.txBranch, a.txPosition, a.coinbaseTx, a.coinbaseBranch, BtcLib.headerMerkleRoot(a.header)
        );
    }

    function _checkHeight(Series storage s, bool retry, uint256 runId, uint256 height) private view {
        uint256 top = retry ? uint256(s.endHeight) + RETRY_EXTRA : s.endHeight;
        if (height <= s.startHeight || height > top) revert OutOfRange();
        if (!relay.isUnder(runId, height, relay.best()) || relay.bestHeight() < height + K) revert NotUnderBest();
    }

    /// @notice Lengthen a claim's window while a rival chain without its block is live (spec 8.6).
    function flagRival(uint256 cid, uint256 rivalRun) external {
        Claim storage c = claims[cid];
        if (c.status != CStatus.OPEN) revert BadState();
        (, uint32 rEnd,,) = relay.runSummary(rivalRun);
        if (relay.isUnder(c.run, c.height, rivalRun) || rEnd < uint256(c.height) + RIVAL_LEN) revert BadState();
        c.window = uint64(W_RIVAL);
    }

    function finalize(uint256 cid) external {
        Claim storage c = claims[cid];
        Series storage s = series[c.series];
        if (c.status != CStatus.OPEN || s.status != Status.LIVE) revert BadState();
        if (block.timestamp < c.openedAt + c.window) revert TooEarly();
        if (block.timestamp < relay.lastSwitch() + D) revert TooEarly();
        uint256 best = relay.best();
        if (!relay.isUnder(c.run, c.height, best)) {
            c.status = CStatus.FAILED;
            c.failedAt = uint64(block.timestamp);
            emit Failed(cid);
            return;
        }
        c.status = CStatus.FINALISED;
        s.pending -= 1;
        bytes32[] storage leaves = claimLeaves[cid];
        uint32 fresh;
        for (uint256 i = 0; i < leaves.length; i++) {
            if (!isMarked[c.series][leaves[i]]) {
                isMarked[c.series][leaves[i]] = true;
                fresh++;
            }
        }
        c.newMarks = fresh;
        s.marked += fresh;
        emit Finalised(cid, fresh);
        if (s.marked >= s.threshold) _resolveYes(c.series, best);
    }

    function lapse(uint256 cid) external {
        Claim storage c = claims[cid];
        if (c.status != CStatus.COMMITTED || block.timestamp <= c.committedAt + OPEN_WINDOW) revert BadState();
        c.status = CStatus.LAPSED;
        Series storage s = series[c.series];
        s.pending -= 1;
        s.bountyPool += BOND;
    }

    function expire(uint256 cid) external {
        Claim storage c = claims[cid];
        if (c.status != CStatus.FAILED || block.timestamp <= c.failedAt + W) revert BadState();
        c.status = CStatus.EXPIRED;
        series[c.series].pending -= 1;
    }

    /// @notice After a series resolves, a claim still committed takes its bond back.
    function closeClaim(uint256 cid) external {
        Claim storage c = claims[cid];
        if (series[c.series].status == Status.LIVE || c.status != CStatus.COMMITTED) revert BadState();
        c.status = CStatus.CLOSED;
        usdc.transfer(c.claimant, BOND);
    }

    function resolveNo(uint256 id) external {
        Series storage s = series[id];
        if (s.status != Status.LIVE || s.pending != 0) revert BadState();
        if (block.timestamp <= commitDeadline(id) + W) revert TooEarly();
        s.status = Status.NO;
        s.winningSupply = s.no.totalSupply();
        s.noBounty = s.bountyPool;
        s.bountyPool = 0;
        emit Resolved(id, Status.NO);
    }

    function _resolveYes(uint256 id, uint256 best) private {
        Series storage s = series[id];
        s.status = Status.YES;
        s.winningSupply = s.yes.totalSupply();
        s.finalRun = best;
        s.finalHeight = uint32(relay.bestHeight());
        uint256 owed = RELAY_REFUND * (uint256(s.finalHeight) - s.startHeight);
        s.refundReserve = owed < s.bountyPool ? owed : s.bountyPool;
        s.claimantPool = s.bountyPool - s.refundReserve;
        s.bountyPool = 0;
        emit Resolved(id, Status.YES);
    }

    // ================================================================== bounty (spec section 10)

    function claimBounty(uint256 cid) external {
        Claim storage c = claims[cid];
        Series storage s = series[c.series];
        if (c.status != CStatus.FINALISED || c.bountyPaid || s.status != Status.YES || c.newMarks == 0) revert NothingDue();
        c.bountyPaid = true;
        usdc.transfer(c.claimant, s.claimantPool * c.newMarks / s.marked);
    }

    /// @notice Refund a relayer for the headers of `runId` on the winning chain within the series.
    function claimRefund(uint256 id, uint256 runId) external {
        Series storage s = series[id];
        if (s.status != Status.YES || refundPaid[id][runId]) revert NothingDue();
        (uint32 rStart, uint32 rEnd,, address relayer) = relay.runSummary(runId);
        uint256 lo = rStart > s.startHeight ? rStart : uint256(s.startHeight) + 1;
        uint256 hi = rEnd < s.finalHeight ? rEnd : s.finalHeight;
        if (lo > hi || !relay.isUnder(runId, lo, s.finalRun)) revert NothingDue();
        // the run's part on the winning chain is [lo, last]; find `last` by bisection
        uint256 a = lo;
        uint256 b = hi;
        while (a < b) {
            uint256 m = (a + b + 1) / 2;
            if (relay.isUnder(runId, m, s.finalRun)) a = m;
            else b = m - 1;
        }
        refundPaid[id][runId] = true;
        uint256 total = uint256(s.finalHeight) - s.startHeight;
        usdc.transfer(relayer, s.refundReserve * (a - lo + 1) / total);
    }

    // ================================================================== yield (spec section 9)

    function gross() public view returns (uint256) {
        return aToken.balanceOf(address(this)) + idleCollateral;
    }

    function cumulativeInterest() public view returns (uint256) {
        uint256 inflow = deposited;
        uint256 value = gross() + withdrawn + paidOut;
        return value > inflow ? value - inflow : 0;
    }

    function _net() internal view returns (uint256) {
        uint256 g = gross();
        return g > protocolAccrued ? g - protocolAccrued : 0;
    }

    function _accrue() internal {
        uint256 i = cumulativeInterest();
        if (i > highWater) {
            protocolAccrued += (i - highWater) * PROTOCOL_YIELD_BPS / 10_000;
            highWater = i;
        }
    }

    function skim() external {
        _accrue();
        uint256 amt = protocolAccrued;
        if (amt == 0) revert NothingDue();
        protocolAccrued = 0;
        paidOut += amt;
        _payOut(feeRecipient, amt);
    }

    function unwind() external {
        if (msg.sender != guardian) revert NotGuardian();
        unwound = true;
        uint256 bal = aToken.balanceOf(address(this));
        uint256 liquid = usdc.balanceOf(address(aToken));
        uint256 w = bal < liquid ? bal : liquid;
        if (w > 0) {
            idleCollateral += pool.withdraw(address(usdc), w == bal ? type(uint256).max : w, address(this));
        }
    }

    function _supply(uint256 n) internal {
        if (unwound) idleCollateral += n;
        else pool.supply(address(usdc), n, address(this), 0);
    }

    /// @dev Pay collateral value: idle USDC first, then Aave; any shortfall in Aave's own receipt token.
    function _payOut(address to, uint256 amount) internal {
        uint256 fromIdle = amount < idleCollateral ? amount : idleCollateral;
        if (fromIdle > 0) {
            idleCollateral -= fromIdle;
            usdc.transfer(to, fromIdle);
        }
        uint256 rest = amount - fromIdle;
        if (rest == 0) return;
        // Aave rounds receipt-token balances down, so the books can exceed the position by a few
        // units of the smallest denomination. Pay what the position holds; the dust stays with Aave.
        uint256 held = aToken.balanceOf(address(this));
        if (rest > held) rest = held;
        uint256 liquid = usdc.balanceOf(address(aToken));
        uint256 w = rest < liquid ? rest : liquid;
        if (w > 0) pool.withdraw(address(usdc), w == held ? type(uint256).max : w, to);
        if (rest > w) aToken.transfer(to, rest - w);
    }

    // ================================================================== views and helpers

    function getSeries(uint256 id) external view returns (Series memory) {
        return series[id];
    }

    function getClaim(uint256 id) external view returns (Claim memory) {
        return claims[id];
    }

    function statusOf(uint256 id) external view returns (Status) {
        return series[id].status;
    }

    function seriesCount() external view returns (uint256) {
        return series.length;
    }

    function claimCount() external view returns (uint256) {
        return claims.length;
    }

    function tokens(uint256 id) external view returns (address yesToken, address noToken) {
        return (address(series[id].yes), address(series[id].no));
    }

    function _hex4(bytes32 x) private pure returns (string memory) {
        bytes memory h = "0123456789abcdef";
        bytes memory o = new bytes(8);
        for (uint256 i = 0; i < 4; i++) {
            o[2 * i] = h[uint8(x[i]) >> 4];
            o[2 * i + 1] = h[uint8(x[i]) & 15];
        }
        return string(o);
    }

    function _u(uint256 v) private pure returns (string memory) {
        if (v == 0) return "0";
        uint256 n;
        for (uint256 t = v; t != 0; t /= 10) n++;
        bytes memory o = new bytes(n);
        for (; v != 0; v /= 10) o[--n] = bytes1(uint8(48 + v % 10));
        return string(o);
    }
}
