// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Test} from "forge-std/Test.sol";
import {HeaderStore} from "../src/HeaderStore.sol";
import {CP} from "./Checkpoints.sol";

contract Probe is HeaderStore {
    constructor(Ctx memory c) HeaderStore(c, 0x1d00ffff, true) {}
    function steps(Ctx calldata c0, bytes calldata hs, bool check) external view returns (uint256 gasUsed) {
        Ctx memory c = c0;
        uint256 g = gasleft();
        for (uint256 i = 0; i < hs.length / 80; i++) _step(c, hs, i * 80, check);
        gasUsed = g - gasleft();
    }
    function medians(uint32[11] memory t, uint256 n) external view returns (uint256 gasUsed) {
        uint256 g = gasleft();
        uint256 acc;
        for (uint256 i = 0; i < n; i++) acc += _medianInPlace(t);
        gasUsed = g - gasleft();
        if (acc == 1) gasUsed++;
    }
}

contract GasTest is Test {
    function test_breakdown() public {
        vm.warp(CP.MAIN_TIP_TIME + 1 hours);
        Probe p = new Probe(CP.mainnet30240());
        bytes memory A = vm.readFileBinary("vectors/bin/main_a.bin");
        emit log_named_uint("per header, parse+hash+bits+work (no checks)", p.steps(CP.mainnet30240(), A, false) / 2016);
        emit log_named_uint("per header, with pow+median+time checks", p.steps(CP.mainnet30240(), A, true) / 2016);
        emit log_named_uint("per median", p.medians(CP.mainnet30240().times, 100) / 100);
        HeaderStore.Ctx memory c0 = CP.mainnet30240();
        uint256 g = gasleft();
        p.extend(0, 30240, c0, "", A);
        emit log_named_uint("per header, whole extend()", (g - gasleft()) / 2016);
    }
}
contract MedianEquivTest is Test {
    function test_aboveMedian_equals_median_rule(uint32[11] memory t, uint32 time) public {
        vm.warp(1);
        Probe2 p = new Probe2();
        assertEq(p.above(t, time), time > p.median(t));
    }
}
contract Probe2 is HeaderStore {
    constructor() HeaderStore(_c(), 0x1d00ffff, true) {}
    function _c() private pure returns (Ctx memory c) {}
    function above(uint32[11] memory t, uint256 time) external pure returns (bool) { return _aboveMedian(t, time); }
    function median(uint32[11] memory t) external pure returns (uint256) { return _medianInPlace(t); }
}
