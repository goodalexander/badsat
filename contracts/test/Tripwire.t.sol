// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {HeaderTestBase, Store} from "./HeaderStore.t.sol";
import {HeaderStore} from "../src/HeaderStore.sol";
import {Tripwire} from "../src/Tripwire.sol";
import {SeriesToken} from "../src/SeriesToken.sol";
import {SpendVerifier} from "../src/SpendVerifier.sol";
import {BtcLib} from "../src/BtcLib.sol";
import {MockERC20, MockPool} from "./mocks/Mocks.sol";
import {CP} from "./Checkpoints.sol";
import {V} from "./Vectors.sol";

/// End-to-end tests on a synthetic test-network chain whose block 5 contains the real
/// 2009 transaction in which Satoshi spent the block-9 coin (Bitcoin block 170, tx 1).
contract TripwireTest is HeaderTestBase {
    uint256 constant T0 = 1_700_000_000;
    HeaderStore relay;
    Store helper; // only for computing contexts off-chain-style
    MockERC20 usdc;
    MockPool pool;
    Tripwire tw;
    bytes A;
    bytes C;
    bytes L;
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address fees = address(0xFEE);
    address guardian = address(0x6A2D);

    HeaderStore.Ctx ctxA; // context at A's tip
    uint256 runA;

    function setUp() public {
        vm.warp(T0 + 60);
        relay = new HeaderStore(CP.regtest0(), 0x207fffff, false);
        helper = new Store(CP.regtest0(), 0x207fffff, false);
        usdc = new MockERC20("USDC");
        pool = new MockPool(usdc);
        tw = new Tripwire(
            Tripwire.Config({
                usdc: address(usdc),
                aToken: address(pool.aToken()),
                pool: address(pool),
                relay: address(relay),
                feeRecipient: fees,
                guardian: guardian,
                seriesLength: 20,
                mintCutoff: 2,
                seriesCap: 10_000_000e6
            })
        );
        A = vm.readFileBinary("vectors/bin/reg_a.bin");
        C = vm.readFileBinary("vectors/bin/reg_c.bin");
        L = vm.readFileBinary("vectors/bin/reg_long.bin");
        for (uint256 i = 0; i < 3; i++) {
            address u = [alice, bob, address(this)][i];
            usdc.mint(u, 10_000_000e6);
            vm.prank(u);
            usdc.approve(address(tw), type(uint256).max);
        }
    }

    // ------------------------------------------------------------ helpers

    function relayA(uint256 upto) internal {
        // relay heights 1..upto as one run from the checkpoint
        runA = relay.extend(0, 0, CP.regtest0(), "", sub(A, 0, upto));
    }

    function coinLeaf() internal pure returns (SpendVerifier.InputProof memory p) {
        p.txid = BtcLib.reverse32(V.PREV9_TXID_DISPLAY); // internal order
        p.vout = 0;
        p.value = 50e8;
        p.pubkey = V.PUBKEY9;
        p.inputIndex = 0;
        p.sigPushOffset = 42;
    }

    /// a two-leaf list: the block-9 coin and a dummy
    function outputList() internal pure returns (bytes32 root, bytes32[] memory br) {
        bytes32 l0 = SpendVerifier.leafHash(SpendVerifier.Kind.OUTPUT, coinLeaf());
        bytes32 l1 = keccak256("another listed output");
        root = keccak256(abi.encodePacked(l0, l1));
        br = new bytes32[](1);
        br[0] = l1;
    }

    function keyList() internal pure returns (bytes32 root) {
        return SpendVerifier.leafHash(SpendVerifier.Kind.KEY, coinLeaf()); // a single key: root = leaf
    }

    function openArgs(uint256 cid, SpendVerifier.InputProof memory p, uint256 run, uint256 runStart, uint256 runLen)
        internal
        view
        returns (Tripwire.OpenArgs memory a)
    {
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
        a.header = sub(A, 4, 1);
        // header membership: index within the run
        a.headerBranch = branch(sub(A, runStart - 1, runLen), 5 - runStart);
    }

    function commitFor(uint256 sid, SpendVerifier.InputProof memory p, SpendVerifier.Kind kind, address who)
        internal
        returns (uint256 cid)
    {
        bytes32[] memory leaves = new bytes32[](1);
        leaves[0] = SpendVerifier.leafHash(kind, p);
        bytes32 commitment = keccak256(abi.encode(sid, leaves, who, bytes32(uint256(42))));
        vm.prank(who);
        cid = tw.commitClaim(sid, commitment);
        vm.roll(block.number + 2);
    }

    function newOutputSeries(uint32 threshold) internal returns (uint256 sid, SpendVerifier.InputProof memory p) {
        relayA(3); // tip at height 3; series runs 4..23
        (bytes32 root, bytes32[] memory br) = outputList();
        sid = tw.createSeries(root, SpendVerifier.Kind.OUTPUT, threshold);
        p = coinLeaf();
        p.leafBranch = br;
        p.leafIndex = 0;
    }

    function extendA(uint256 parent, uint256 fromHeight, uint256 n) internal returns (uint256) {
        return extendAAs(parent, fromHeight, n, address(this));
    }

    function extendAAs(uint256 parent, uint256 fromHeight, uint256 n, address who) internal returns (uint256) {
        HeaderStore.Ctx memory c = helper.applyAll(CP.regtest0(), sub(A, 0, fromHeight));
        bytes memory hs = sub(A, fromHeight, n);
        vm.prank(who);
        return relay.extend(parent, uint32(fromHeight), c, "", hs);
    }

    // ------------------------------------------------------------ tests

    function test_yes_path_pays_principal_interest_and_bounty() public {
        (uint256 sid, SpendVerifier.InputProof memory p) = newOutputSeries(1);
        vm.prank(alice);
        tw.mint(sid, 1000e6);
        (address yesT, address noT) = tw.tokens(sid);
        assertEq(SeriesToken(yesT).balanceOf(alice), 1000e6);
        // alice sells her YES to bob
        vm.prank(alice);
        SeriesToken(yesT).transfer(bob, 1000e6);

        // the rest of chain A arrives (spend in height 5), relayed by bob
        uint256 r2 = extendAAs(runA, 3, 27, bob);
        pool.earn(address(tw), 40e6); // Aave pays 40 USDC of interest

        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory a = openArgs(cid, p, r2, 4, 27);
        uint256 g = gasleft();
        vm.prank(bob);
        tw.openClaim(a);
        emit log_named_uint("gas, openClaim with real Satoshi spend", g - gasleft());

        vm.expectRevert(Tripwire.TooEarly.selector);
        tw.finalize(cid);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        tw.finalize(cid);
        Tripwire.Status st = tw.statusOf(sid);
        assertEq(uint256(st), uint256(Tripwire.Status.YES));

        // NO is worthless; YES redeems principal plus 75% of interest
        vm.expectRevert();
        vm.prank(alice);
        tw.redeem(sid, 1); // alice holds NO only... she holds no YES
        uint256 before = usdc.balanceOf(bob);
        vm.prank(bob);
        tw.redeem(sid, 1000e6);
        assertEq(usdc.balanceOf(bob) - before, 1030e6, "1000 principal + 30 = 75% of 40 interest");

        // protocol takes its 25%
        tw.skim();
        assertEq(usdc.balanceOf(fees), 10e6);

        // bounty: pool 1 USDC (0.1% of 1000); relay refund owed 0.02 * (30 - 3) = 0.54 USDC
        uint256 b0 = usdc.balanceOf(bob);
        tw.claimRefund(sid, r2);
        vm.prank(bob);
        tw.claimBounty(cid);
        assertEq(usdc.balanceOf(bob) - b0, 1e6, "relayer refund + claimant share = whole pool");
        assertEq(SeriesToken(noT).balanceOf(alice), 1000e6);
    }

    function test_no_path_pays_principal_interest_and_bounty_to_no() public {
        (uint256 sid,) = newOutputSeries(1);
        vm.prank(alice);
        tw.mint(sid, 1000e6);
        // chain advances past the end (23 + K) with no spend proven: use A then the long chain
        uint256 r2 = extendA(runA, 3, 27); // to 30
        HeaderStore.Ctx memory c = helper.applyAll(CP.regtest0(), A);
        relay.extend(r2, 30, c, "", sub(L, 0, 5));
        pool.earn(address(tw), 40e6);
        tw.markEnd(sid);
        vm.expectRevert(Tripwire.TooEarly.selector);
        tw.resolveNo(sid);
        vm.warp(vm.getBlockTimestamp() + 14 days + 7 days + 1);
        tw.resolveNo(sid);
        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        tw.redeem(sid, 1000e6);
        assertEq(usdc.balanceOf(alice) - before, 1031e6, "1000 + 30 interest + 1 bounty");
    }

    function test_last_minute_fork_cannot_fail_a_true_claim() public {
        (uint256 sid, SpendVerifier.InputProof memory p) = newOutputSeries(1);
        tw.mint(sid, 100e6);
        uint256 r2 = extendA(runA, 3, 27);
        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory oa_ = openArgs(cid, p, r2, 4, 27);
        vm.prank(bob);
        tw.openClaim(oa_);

        // an hour before the window ends, an attacker posts fork C (heights 5..34), heavier than A (..30)
        vm.warp(vm.getBlockTimestamp() + 7 days - 1 hours);
        HeaderStore.Ctx memory c3 = helper.applyAll(CP.regtest0(), sub(A, 0, 3)); // r2's start context
        relay.extend(r2, 4, c3, sub(A, 3, 27), sub(C, 0, 30)); // C: heights 5..34, without the spend
        assertEq(relay.bestHeight(), 34);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        vm.expectRevert(Tripwire.TooEarly.selector); // D has not passed since the switch
        tw.finalize(cid);

        // an honest YES holder relays the real chain further: A + 10 long headers = height 40 > 34
        HeaderStore.Ctx memory cA = helper.applyAll(CP.regtest0(), A);
        relay.extend(r2, 30, cA, "", sub(L, 0, 10));
        vm.warp(vm.getBlockTimestamp() + 24 hours);
        tw.finalize(cid);
        Tripwire.Status st = tw.statusOf(sid);
        assertEq(uint256(st), uint256(Tripwire.Status.YES));
    }

    function test_unanswered_fork_fails_the_claim() public {
        (uint256 sid, SpendVerifier.InputProof memory p) = newOutputSeries(1);
        uint256 r2 = extendA(runA, 3, 27);
        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory oa_ = openArgs(cid, p, r2, 4, 27);
        vm.prank(bob);
        tw.openClaim(oa_);
        HeaderStore.Ctx memory c3 = helper.applyAll(CP.regtest0(), sub(A, 0, 3));
        relay.extend(r2, 4, c3, sub(A, 3, 27), sub(C, 0, 30));
        vm.warp(vm.getBlockTimestamp() + 7 days);
        tw.finalize(cid); // nobody answered within D: the heaviest chain lacks the spend
        assertEq(uint256(tw.getClaim(cid).status), uint256(Tripwire.CStatus.FAILED));
        vm.warp(vm.getBlockTimestamp() + 7 days + 1);
        tw.expire(cid);
    }

    function test_threshold_two_needs_two_distinct_outputs() public {
        (uint256 sid, SpendVerifier.InputProof memory p) = newOutputSeries(2);
        tw.mint(sid, 100e6);
        uint256 r2 = extendA(runA, 3, 27);
        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory oa_ = openArgs(cid, p, r2, 4, 27);
        vm.prank(bob);
        tw.openClaim(oa_);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        tw.finalize(cid);
        Tripwire.Status st = tw.statusOf(sid);
        assertEq(uint256(st), uint256(Tripwire.Status.LIVE), "one output of two: not resolved");
        // proving the same coin again marks nothing new
        uint256 cid2 = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory oa2_ = openArgs(cid2, p, r2, 4, 27);
        vm.prank(bob);
        tw.openClaim(oa2_);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        tw.finalize(cid2);
        st = tw.statusOf(sid);
        assertEq(uint256(st), uint256(Tripwire.Status.LIVE), "a repeat proof does not count");
    }

    function test_key_market_genesis_style() public {
        relayA(3);
        uint256 sid = tw.createSeries(keyList(), SpendVerifier.Kind.KEY, 1);
        uint256 r2 = extendA(runA, 3, 27);
        SpendVerifier.InputProof memory p = coinLeaf();
        p.txid = bytes32(0);
        p.vout = 0;
        p.value = 0;
        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.KEY, bob);
        Tripwire.OpenArgs memory oa_ = openArgs(cid, p, r2, 4, 27);
        vm.prank(bob);
        tw.openClaim(oa_);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        tw.finalize(cid);
        Tripwire.Status st = tw.statusOf(sid);
        assertEq(uint256(st), uint256(Tripwire.Status.YES));
    }

    function test_wrong_salt_or_claimant_rejected() public {
        (uint256 sid, SpendVerifier.InputProof memory p) = newOutputSeries(1);
        uint256 r2 = extendA(runA, 3, 27);
        uint256 cid = commitFor(sid, p, SpendVerifier.Kind.OUTPUT, bob);
        Tripwire.OpenArgs memory a = openArgs(cid, p, r2, 4, 27);
        vm.prank(alice);
        vm.expectRevert(Tripwire.WrongCommitment.selector);
        tw.openClaim(a);
        a.salt = bytes32(uint256(43));
        vm.prank(bob);
        vm.expectRevert(Tripwire.WrongCommitment.selector);
        tw.openClaim(a);
    }

    function test_mint_cutoff_and_stale_tip() public {
        (uint256 sid,) = newOutputSeries(1);
        extendA(runA, 3, 27); // tip 30 > end 23 - 2
        vm.expectRevert(Tripwire.CutOff.selector);
        tw.mint(sid, 1e6);
        vm.warp(vm.getBlockTimestamp() + 3 hours);
        vm.expectRevert(Tripwire.StaleTip.selector);
        tw.createSeries(bytes32(uint256(1)), SpendVerifier.Kind.OUTPUT, 1);
    }

    function test_illiquid_aave_pays_in_receipt_token_and_unwind() public {
        (uint256 sid,) = newOutputSeries(1);
        vm.prank(alice);
        tw.mint(sid, 1000e6);
        pool.drain(900e6); // borrowers hold 90% of the liquidity
        uint256 b0 = usdc.balanceOf(alice);
        vm.prank(alice);
        tw.merge(sid, 500e6);
        assertEq(usdc.balanceOf(alice) - b0, 100e6, "what Aave can pay, in USDC");
        assertEq(pool.aToken().balanceOf(alice), 400e6, "the rest as a direct claim on Aave");
        vm.expectRevert(Tripwire.NotGuardian.selector);
        tw.unwind();
        vm.prank(guardian);
        tw.unwind();
        assertTrue(tw.unwound());
    }

    function test_loss_shared_and_no_fee_until_recovered() public {
        (uint256 sid,) = newOutputSeries(1);
        vm.prank(alice);
        tw.mint(sid, 1000e6);
        pool.earn(address(tw), 40e6);
        tw.skim(); // 10 to the protocol
        assertEq(usdc.balanceOf(fees), 10e6);
        pool.lose(address(tw), 50e6);
        vm.expectRevert(Tripwire.NothingDue.selector);
        tw.skim(); // below the high-water mark: nothing
        pool.earn(address(tw), 50e6); // back to the previous high exactly
        vm.expectRevert(Tripwire.NothingDue.selector);
        tw.skim();
        pool.earn(address(tw), 8e6);
        tw.skim();
        assertEq(usdc.balanceOf(fees), 12e6, "25% of the 8 above the old high");
    }
}
