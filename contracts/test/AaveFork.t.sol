// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {HeaderTestBase} from "./HeaderStore.t.sol";
import {HeaderStore} from "../src/HeaderStore.sol";
import {Tripwire} from "../src/Tripwire.sol";
import {SeriesToken} from "../src/SeriesToken.sol";
import {SpendVerifier} from "../src/SpendVerifier.sol";
import {BtcLib} from "../src/BtcLib.sol";
import {IERC20} from "../src/Interfaces.sol";
import {CP} from "./Checkpoints.sol";
import {V} from "./Vectors.sol";

interface IAaveData {
    struct ReserveDataLegacy {
        uint256 configuration;
        uint128 liquidityIndex;
        uint128 currentLiquidityRate;
        uint128 variableBorrowIndex;
        uint128 currentVariableBorrowRate;
        uint128 currentStableBorrowRate;
        uint40 lastUpdateTimestamp;
        uint16 id;
        address aTokenAddress;
        address stableDebtTokenAddress;
        address variableDebtTokenAddress;
        address interestRateStrategyAddress;
        uint128 accruedToTreasury;
        uint128 unbacked;
        uint128 isolationModeTotalDebt;
    }

    function getReserveData(address asset) external view returns (ReserveDataLegacy memory);
}

/// @notice The money path against the real Aave v3 pool and the real USDC contract, on a copy
/// of Ethereum mainnet. Run with:  FORK_URL=<mainnet RPC> forge test --match-contract AaveFork -vv
/// Skipped when FORK_URL is not set.
///
/// The Bitcoin side is a test-network chain mined inside the test, with current timestamps,
/// whose block 5 holds the real 2009 transaction in which Satoshi spent the block-9 coin.
contract AaveForkTest is HeaderTestBase {
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant POOL = 0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2; // Aave v3 Ethereum
    uint32 constant BITS = 0x207fffff;

    HeaderStore relay;
    Tripwire tw;
    IERC20 usdc = IERC20(USDC);
    address aToken;
    bytes chainA; // heights 1..30
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address fees = address(0xFEE);
    address guardian = address(0x6A2D);

    function setUp() public {
        string memory url = vm.envOr("FORK_URL", string(""));
        if (bytes(url).length == 0) {
            vm.skip(true);
            return;
        }
        // a few blocks behind the head, so load-balanced public nodes all have the state
        vm.createSelectFork(url);
        vm.createSelectFork(url, block.number - 8);
        aToken = IAaveData(POOL).getReserveData(USDC).aTokenAddress;
        relay = new HeaderStore(CP.regtest0(), BITS, false);
        tw = new Tripwire(
            Tripwire.Config({
                usdc: USDC,
                aToken: aToken,
                pool: POOL,
                relay: address(relay),
                feeRecipient: fees,
                guardian: guardian,
                seriesLength: 20,
                mintCutoff: 2,
                seriesCap: 10_000_000e6
            })
        );
        chainA = _mineChain();
        deal(USDC, alice, 2_000_000e6);
        deal(USDC, bob, 1_000e6);
        vm.prank(alice);
        usdc.approve(address(tw), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(tw), type(uint256).max);
    }

    // ------------------------------------------------------------ mining the test chain

    function _le(uint256 v, uint256 n) internal pure returns (bytes memory out) {
        out = new bytes(n);
        for (uint256 i = 0; i < n; i++) out[i] = bytes1(uint8(v >> (8 * i)));
    }

    function _mine(bytes32 prev, bytes32 merkle, uint256 time) internal pure returns (bytes memory h) {
        uint256 target = BtcLib.bitsToTarget(BITS);
        for (uint256 nonce = 0;; nonce++) {
            h = abi.encodePacked(_le(1, 4), prev, merkle, _le(time, 4), _le(BITS, 4), _le(nonce, 4));
            if (uint256(BtcLib.reverse32(BtcLib.sha256d(h))) <= target) return h;
        }
    }

    function _mineChain() internal view returns (bytes memory out) {
        bytes32 spendRoot = BtcLib.sha256d(abi.encodePacked(BtcLib.sha256d(CP.REG_COINBASE), BtcLib.sha256d(V.SPEND170)));
        bytes32 prev = CP.regtest0().hash;
        uint256 t = block.timestamp - 1 hours;
        for (uint256 i = 0; i < 30; i++) {
            bytes32 m = i == 4 ? spendRoot : keccak256(abi.encode("A", i));
            bytes memory h = _mine(prev, m, t + i);
            out = abi.encodePacked(out, h);
            prev = BtcLib.sha256d(h);
        }
    }

    // ------------------------------------------------------------ helpers

    function _coin() internal pure returns (SpendVerifier.InputProof memory p) {
        p.txid = BtcLib.reverse32(V.PREV9_TXID_DISPLAY);
        p.vout = 0;
        p.value = 50e8;
        p.pubkey = V.PUBKEY9;
        p.inputIndex = 0;
        p.sigPushOffset = 42;
    }

    function _openArgs(uint256 cid, SpendVerifier.InputProof memory p, uint256 run) internal view returns (Tripwire.OpenArgs memory a) {
        a.claimId = cid;
        a.salt = bytes32(uint256(42));
        a.inputs = new SpendVerifier.InputProof[](1);
        a.inputs[0] = p;
        a.btcTx = V.SPEND170;
        a.txBranch = new bytes32[](1);
        a.txBranch[0] = BtcLib.sha256d(CP.REG_COINBASE);
        a.txPosition = 1;
        a.coinbaseTx = CP.REG_COINBASE;
        a.coinbaseBranch = new bytes32[](1);
        a.coinbaseBranch[0] = BtcLib.sha256d(V.SPEND170);
        a.runId = run;
        a.height = 5;
        a.header = sub(chainA, 4, 1);
        a.headerBranch = branch(sub(chainA, 3, 27), 1); // run covers heights 4..30; height 5 is index 1
    }

    function _approxEq(uint256 a, uint256 b, uint256 tol, string memory why) internal pure {
        assertLe(a > b ? a - b : b - a, tol, why);
    }

    // ------------------------------------------------------------ the test

    function test_yes_path_on_real_aave() public {
        // a fresh tip: heights 1..3
        uint256 r1 = relay.extend(0, 0, CP.regtest0(), "", sub(chainA, 0, 3));
        bytes32 leaf = SpendVerifier.leafHash(SpendVerifier.Kind.OUTPUT, _coin());
        bytes32 other = keccak256("another listed output");
        uint256 sid = tw.createSeries(keccak256(abi.encodePacked(leaf, other)), SpendVerifier.Kind.OUTPUT, 1);

        // alice deposits 1,000,000 USDC; real Aave receives it
        uint256 g = gasleft();
        vm.prank(alice);
        tw.mint(sid, 1_000_000e6);
        emit log_named_uint("gas: mint, real Aave supply", g - gasleft());
        _approxEq(IERC20(aToken).balanceOf(address(tw)), 1_000_000e6, 2, "collateral is on Aave");
        assertEq(usdc.balanceOf(address(tw)), 1_000e6, "only the 0.1% bounty is idle USDC");

        // alice keeps NO and sells YES to bob
        (address yesT, address noT) = tw.tokens(sid);
        vm.prank(alice);
        SeriesToken(yesT).transfer(bob, 1_000_000e6);

        // she also merges a small amount back, through real Aave
        vm.prank(bob);
        SeriesToken(yesT).transfer(alice, 1_000e6);
        g = gasleft();
        vm.prank(alice);
        tw.merge(sid, 1_000e6);
        emit log_named_uint("gas: merge, real Aave withdraw", g - gasleft());

        // the rest of the chain arrives, with the spend at height 5
        HeaderStore.Ctx memory c = _ctxAfter(3);
        vm.prank(bob);
        uint256 r2 = relay.extend(r1, 3, c, "", sub(chainA, 3, 27));

        // 23 days pass: real Aave interest accrues
        vm.warp(block.timestamp + 23 days);
        uint256 aBefore = IERC20(aToken).balanceOf(address(tw));
        emit log_named_uint("USDC interest earned on Aave in 23 days (6 decimals)", aBefore - 999_000e6);
        assertGt(aBefore, 999_000e6, "Aave paid interest");

        // bob claims with the real 2009 signature
        SpendVerifier.InputProof memory p = _coin();
        p.leafBranch = new bytes32[](1);
        p.leafBranch[0] = other;
        bytes32[] memory leaves = new bytes32[](1);
        leaves[0] = leaf;
        deal(USDC, bob, usdc.balanceOf(bob) + 250e6); // the commit bond
        vm.prank(bob);
        uint256 cid = tw.commitClaim(sid, keccak256(abi.encode(sid, leaves, bob, bytes32(uint256(42)))));
        vm.roll(block.number + 2);
        Tripwire.OpenArgs memory oa = _openArgs(cid, p, r2); // built first: hashing calls a precompile
        vm.prank(bob);
        tw.openClaim(oa);
        vm.warp(block.timestamp + 7 days);
        tw.finalize(cid);
        assertEq(uint256(tw.statusOf(sid)), uint256(Tripwire.Status.YES));

        // the books, before paying anyone
        uint256 gross = tw.gross();
        uint256 interest = gross - 999_000e6;
        uint256 bobBefore = usdc.balanceOf(bob);
        g = gasleft();
        vm.prank(bob);
        tw.redeem(sid, 999_000e6);
        emit log_named_uint("gas: redeem, real Aave withdraw", g - gasleft());
        uint256 paid = usdc.balanceOf(bob) - bobBefore;
        emit log_named_uint("YES holder paid (USDC, 6 decimals)", paid);
        emit log_named_uint("of which interest", paid - 999_000e6);

        tw.skim();
        uint256 proto = usdc.balanceOf(fees);
        emit log_named_uint("protocol share (USDC, 6 decimals)", proto);

        // 75 / 25 split of real interest, to within rounding
        _approxEq(paid - 999_000e6, interest * 3 / 4, interest / 1000 + 10, "holder gets 75% of interest");
        _approxEq(proto, interest / 4, interest / 1000 + 10, "protocol gets 25% of interest");
        // nothing is left behind but dust
        assertLe(IERC20(aToken).balanceOf(address(tw)), 10, "Aave position fully paid out");
        assertEq(SeriesToken(noT).balanceOf(alice), 999_000e6, "NO is worthless but still held");

        // bounty: refund to the relayer plus the claimant's share = the 1,000 USDC pool
        uint256 b0 = usdc.balanceOf(bob);
        tw.claimRefund(sid, r2);
        vm.prank(bob);
        tw.claimBounty(cid);
        assertEq(usdc.balanceOf(bob) - b0, 1_000e6, "bounty paid in full");
    }

    function _ctxAfter(uint256 n) internal view returns (HeaderStore.Ctx memory c) {
        c = CP.regtest0();
        for (uint256 i = 0; i < n; i++) {
            bytes memory h = sub(chainA, i, 1);
            uint256 t = BtcLib.headerTime(h);
            c.hash = BtcLib.sha256d(h);
            c.height += 1;
            c.cumWork += BtcLib.work(BtcLib.bitsToTarget(BITS));
            for (uint256 k = 0; k < 10; k++) c.times[k] = c.times[k + 1];
            c.times[10] = uint32(t);
        }
    }
}
