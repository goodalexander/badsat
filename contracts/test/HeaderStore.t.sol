// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {HeaderStore} from "../src/HeaderStore.sol";
import {BtcLib} from "../src/BtcLib.sol";
import {CP} from "./Checkpoints.sol";

contract Store is HeaderStore {
    constructor(Ctx memory c, uint32 lim, bool rt) HeaderStore(c, lim, rt) {}
    function applyAll(Ctx memory c, bytes memory hs) external view returns (Ctx memory) {
        for (uint256 i = 0; i < hs.length / 80; i++) {
            bytes memory h = new bytes(80);
            for (uint256 k = 0; k < 80; k++) h[k] = hs[i * 80 + k];
            c = _apply(c, h, false);
        }
        return c;
    }
    function retarget(uint32 b, uint256 ts) external view returns (uint32) { return _retarget(b, ts); }
}

contract HeaderTestBase is Test {
    function sub(bytes memory b, uint256 from, uint256 n) internal pure returns (bytes memory o) {
        o = new bytes(n * 80);
        for (uint256 i = 0; i < n * 80; i++) o[i] = b[from * 80 + i];
    }

    /// keccak Merkle branch over header hashes, as the store builds it
    function branch(bytes memory hs, uint256 idx) internal pure returns (bytes32[] memory br) {
        uint256 cnt = hs.length / 80;
        uint256 n = 1;
        uint256 depth = 0;
        while (n < cnt) { n <<= 1; depth++; }
        bytes32[] memory l = new bytes32[](n);
        for (uint256 i = 0; i < cnt; i++) l[i] = BtcLib.sha256d(sub(hs, i, 1));
        br = new bytes32[](depth);
        for (uint256 d = 0; d < depth; d++) {
            br[d] = l[idx ^ 1];
            for (uint256 i = 0; i < n / 2; i++) l[i] = keccak256(abi.encodePacked(l[2 * i], l[2 * i + 1]));
            n /= 2;
            idx >>= 1;
        }
    }
}

contract MainnetHeaderTest is HeaderTestBase {
    Store s;
    bytes A;
    bytes B;

    function setUp() public {
        vm.warp(CP.MAIN_TIP_TIME + 1 hours);
        s = new Store(CP.mainnet30240(), 0x1d00ffff, true);
        A = vm.readFileBinary("vectors/bin/main_a.bin");
        B = vm.readFileBinary("vectors/bin/main_b.bin");
    }

    function test_retarget_formula_matches_bitcoin() public view {
        // Block 32,256: the first difficulty change in Bitcoin's history.
        HeaderStore.Ctx memory c = s.applyAll(CP.mainnet30240(), sub(A, 0, 2015)); // up to 32,255
        assertEq(s.retarget(c.bits, c.times[10] - c.epochStart), CP.BITS_32256);
    }

    function test_relay_full_runs_across_retarget() public {
        HeaderStore.Ctx memory c0 = CP.mainnet30240();
        uint256 g = gasleft();
        uint256 r1 = s.extend(0, 30240, c0, "", A);
        uint256 used = g - gasleft();
        emit log_named_uint("gas, 2,016 real headers incl. retarget", used);
        emit log_named_uint("gas per header", used / 2016);
        assertEq(s.bestHeight(), 32256);
        HeaderStore.Ctx memory c1 = s.applyAll(c0, A);
        uint256 r2 = s.extend(r1, 32256, c1, "", B);
        assertEq(s.bestHeight(), 34272);
        assertTrue(s.isUnder(r1, 31000, r2));
        assertTrue(s.isUnder(r2, 34272, r2));
        assertFalse(s.isUnder(r2, 34273, r2));
    }

    function test_rejects_wrong_difficulty() public {
        bytes memory bad = A;
        // keep the link but break the bits of the first header
        bad[72] = bytes1(uint8(bad[72]) ^ 1);
        vm.expectRevert(HeaderStore.BadBits.selector);
        s.extend(0, 30240, CP.mainnet30240(), "", sub(bad, 0, 1));
    }

    function test_rejects_future_header() public {
        vm.warp(1261000000); // 2009-12-16, before block 30,241's timestamp
        vm.expectRevert(HeaderStore.BadTime.selector);
        s.extend(0, 30240, CP.mainnet30240(), "", sub(A, 0, 1));
    }
}

contract RegtestHeaderTest is HeaderTestBase {
    Store s;
    bytes A;
    bytes B;

    function setUp() public {
        vm.warp(1_700_000_000 + 10 days);
        s = new Store(CP.regtest0(), 0x207fffff, false);
        A = vm.readFileBinary("vectors/bin/reg_a.bin");
        B = vm.readFileBinary("vectors/bin/reg_b.bin");
    }

    function test_fork_switches_best_and_ancestry() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        uint256 a = s.extend(0, 0, c0, "", A); // heights 1..30
        assertEq(s.best(), a);
        uint256 t0 = s.lastSwitch();
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        // B forks after height 10 and is longer: heights 11..35
        uint256 b = s.extend(a, 10, c0, A, B);
        assertEq(s.best(), b);
        assertGt(s.lastSwitch(), t0, "a fork becoming heaviest is a switch");
        assertTrue(s.isUnder(a, 5, b), "shared history");
        assertTrue(s.isUnder(a, 10, b), "fork point is shared");
        assertFalse(s.isUnder(a, 11, b), "A's 11 is not on B");
        assertTrue(s.isUnder(b, 11, b));
        assertTrue(s.isUnder(a, 30, a));
        assertFalse(s.isUnder(b, 20, a));
    }

    /// Worst case for an honest relayer: a fork from near the end of a full 2,016-header run.
    /// With in-run checkpoints it resends at most 144 parent headers, not the whole run.
    function test_fork_inside_full_run_replays_one_checkpoint() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        bytes memory F = vm.readFileBinary("vectors/bin/reg_full.bin");
        bytes memory G = vm.readFileBinary("vectors/bin/reg_fullfork.bin");
        uint256 a = s.extend(0, 0, c0, "", A); // heights 1..30
        HeaderStore.Ctx memory cA = s.applyAll(c0, A);
        uint256 f = s.extend(a, 30, cA, "", F); // heights 31..2046, one full run
        // the context after 13 x 144 = 1,872 of F's headers is stored as checkpoint 13
        HeaderStore.Ctx memory ck = s.applyAll(cA, sub(F, 0, 1872));
        assertEq(s.checkpointCtx(f, 13), keccak256(abi.encode(ck)));

        // resending the whole run is refused: only the segment from the checkpoint is accepted
        vm.expectRevert(HeaderStore.BadRun.selector);
        s.extend(f, 30 + 2000, ck, F, G);
        // a context that is not a stored checkpoint is refused
        HeaderStore.Ctx memory off = s.applyAll(cA, sub(F, 0, 1871));
        vm.expectRevert(HeaderStore.BadContext.selector);
        s.extend(f, 30 + 2000, off, sub(F, 1871, 145), G);

        bytes memory seg = sub(F, 1872, 144);
        uint256 g = gasleft();
        uint256 r = s.extend(f, 30 + 2000, ck, seg, G); // forks after height 2,030
        uint256 used = g - gasleft();
        emit log_named_uint("gas: fork from inside a full run, execution", used);
        emit log_named_uint("gas: same, with calldata at 64 gas a byte", used + 64 * (seg.length + G.length + 1000));
        assertLt(used + 64 * (seg.length + G.length + 1000) + 21_000, 4_000_000);
        assertEq(s.best(), r);
        assertTrue(s.isUnder(f, 2030, r));
        assertFalse(s.isUnder(f, 2031, r));
    }

    /// A replayed segment that does not end on the stored context is refused, so headers
    /// that link but are not the parent's own cannot be slipped in.
    function test_fork_replay_must_match_stored_segment() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        uint256 a = s.extend(0, 0, c0, "", A);
        // B's first ten headers are A's; from height 11 B differs, so B as "A's headers" fails
        bytes memory fake = abi.encodePacked(sub(A, 0, 10), sub(B, 0, 20));
        vm.expectRevert(HeaderStore.BadContext.selector);
        s.extend(a, 12, c0, fake, sub(B, 2, 1));
    }

    function test_extending_best_is_not_a_switch() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        uint256 a = s.extend(0, 0, c0, "", sub(A, 0, 20));
        uint256 t0 = s.lastSwitch();
        vm.warp(vm.getBlockTimestamp() + 1 hours);
        s.extend(a, 20, s.applyAll(c0, sub(A, 0, 20)), "", sub(A, 20, 10));
        assertEq(s.lastSwitch(), t0);
    }

    function test_rejects_rerelay_as_fork() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        uint256 a = s.extend(0, 0, c0, "", A);
        vm.expectRevert(HeaderStore.DuplicateRun.selector);
        s.extend(a, 9, c0, A, sub(A, 9, 5)); // A's own headers 10..14 as a "fork"
    }

    function test_rejects_bad_pow_and_link_and_time() public {
        HeaderStore.Ctx memory c0 = CP.regtest0();
        uint256 a = s.extend(0, 0, c0, "", A);
        HeaderStore.Ctx memory c = s.applyAll(c0, A);
        vm.expectRevert(HeaderStore.BadPow.selector);
        s.extend(a, 30, c, "", vm.readFileBinary("vectors/bin/reg_badpow.bin"));
        vm.expectRevert(HeaderStore.BadTime.selector);
        s.extend(a, 30, c, "", vm.readFileBinary("vectors/bin/reg_oldtime.bin"));
        vm.expectRevert(HeaderStore.BadLink.selector);
        s.extend(a, 30, c, "", sub(A, 3, 1));
    }

    function test_header_membership_proof() public {
        uint256 a = s.extend(0, 0, CP.regtest0(), "", A);
        bytes32 h = s.headerInRun(a, 5, sub(A, 4, 1), branch(A, 4));
        assertEq(h, BtcLib.sha256d(sub(A, 4, 1)));
        bytes memory hdr = sub(A, 4, 1);
        bytes32[] memory br = branch(A, 4);
        vm.expectRevert(HeaderStore.BadRun.selector);
        s.headerInRun(a, 6, hdr, br);
    }

    /// 400 single-header runs on top of A: an old block's ancestry check stays cheap.
    function test_ancestry_cost_is_logarithmic() public {
        HeaderStore.Ctx memory c = CP.regtest0();
        uint256 r = s.extend(0, 0, c, "", A);
        c = s.applyAll(c, A);
        bytes memory L = vm.readFileBinary("vectors/bin/reg_long.bin");
        for (uint256 i = 0; i < 400; i++) {
            bytes memory h = sub(L, i, 1);
            r = s.extend(r, uint32(30 + i), c, "", h);
            c = s.applyAll(c, h);
        }
        uint256 g = gasleft();
        bool ok = s.isUnder(1, 5, r);
        emit log_named_uint("gas, ancestry of height 5 under a tip 400 runs above", g - gasleft());
        assertTrue(ok);
        assertEq(s.bestHeight(), 430);
    }
}
