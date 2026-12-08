// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {BtcLib} from "../src/BtcLib.sol";
import {SpendVerifier} from "../src/SpendVerifier.sol";

/// Runs the check in its own call frame, as a real claim does, and reports the gas used there.
contract VerifyHarness {
    function measure(SpendVerifier.Kind kind, bytes32 root, bytes calldata t, SpendVerifier.InputProof[] calldata proofs)
        external
        returns (uint256 parseAndSig, uint256 inclusionHash)
    {
        uint256 g = gasleft();
        SpendVerifier.verifyInputs(kind, root, t, proofs);
        parseAndSig = g - gasleft();
        g = gasleft();
        BtcLib.sha256d(t);
        inclusionHash = g - gasleft();
    }
}

/// @notice Large, many-input transactions: the shape a quantum sweep of old coins would take.
/// Builds a legacy transaction with `n` P2PK-style inputs signed by a test key, and measures
/// what proving some of its inputs costs. Ethereum caps one transaction at 2^24 gas (EIP-7825).
contract BigTxTest is Test {
    uint256 constant KEY = 0xA11CE;
    uint256 constant TX_GAS_CAP = 1 << 24;
    uint256 constant N_ORDER = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    /// Minimal DER for (r, s) with the hash-type byte appended.
    function der(uint256 r, uint256 s) internal pure returns (bytes memory) {
        bytes memory rb = _int(r);
        bytes memory sb = _int(s);
        return abi.encodePacked(uint8(0x30), uint8(4 + rb.length + sb.length), uint8(2), uint8(rb.length), rb, uint8(2), uint8(sb.length), sb, uint8(1));
    }

    function _int(uint256 v) internal pure returns (bytes memory out) {
        bytes memory full = abi.encodePacked(v);
        uint256 i = 0;
        while (i < 31 && full[i] == 0) i++;
        bool pad = uint8(full[i]) >= 0x80;
        out = new bytes(32 - i + (pad ? 1 : 0));
        uint256 o = pad ? 1 : 0;
        for (uint256 j = i; j < 32; j++) out[o++] = full[j];
    }

    function _le(uint256 v, uint256 n) internal pure returns (bytes memory out) {
        out = new bytes(n);
        for (uint256 i = 0; i < n; i++) out[i] = bytes1(uint8(v >> (8 * i)));
    }

    function _varint(uint256 v) internal pure returns (bytes memory) {
        if (v < 0xfd) return abi.encodePacked(uint8(v));
        if (v <= 0xffff) return abi.encodePacked(uint8(0xfd), _le(v, 2));
        return abi.encodePacked(uint8(0xfe), _le(v, 4));
    }

    /// Assemble the transaction with the given scriptSigs (preallocated, so large ones stay cheap to build).
    function build(uint256 n, bytes[] memory sigs) internal pure returns (bytes memory t) {
        bytes memory spk = abi.encodePacked(uint8(0x76), uint8(0xa9), uint8(20), bytes20(0), uint8(0x88), uint8(0xac));
        bytes memory head = abi.encodePacked(_le(1, 4), _varint(n));
        bytes memory tail = abi.encodePacked(uint8(1), _le(5000000000, 8), uint8(spk.length), spk, _le(0, 4));
        uint256 size = head.length + tail.length;
        for (uint256 i = 0; i < n; i++) size += 36 + _varint(sigs[i].length + 1).length + 1 + sigs[i].length + 4;
        t = new bytes(size);
        uint256 o = _put(t, 0, head);
        for (uint256 i = 0; i < n; i++) {
            o = _put(t, o, abi.encodePacked(keccak256(abi.encode("prev", i)), _le(0, 4), _varint(sigs[i].length + 1), uint8(sigs[i].length), sigs[i], _le(0xffffffff, 4)));
        }
        o = _put(t, o, tail);
        require(o == size);
    }

    function _put(bytes memory dst, uint256 o, bytes memory src) internal pure returns (uint256) {
        assembly ("memory-safe") {
            mcopy(add(add(dst, 32), o), add(src, 32), mload(src))
        }
        return o + src.length;
    }

    function makeTx(uint256 n, uint256 signed, bytes memory pub)
        internal
        returns (bytes memory tx_, SpendVerifier.InputProof[] memory proofs)
    {
        bytes[] memory sigs = new bytes[](n);
        bytes memory dummy = new bytes(72);
        for (uint256 i = 0; i < n; i++) sigs[i] = dummy;
        bytes memory tmpl = build(n, sigs); // scriptSigs are blanked by the sighash, so any filler works
        BtcLib.Tx memory t = BtcLib.parse(tmpl);
        for (uint256 i = 0; i < signed; i++) {
            bytes32 h = BtcLib.legacySighash(tmpl, t, i, BtcLib.p2pkScript(pub), 1);
            (, bytes32 r, bytes32 s) = vm.sign(KEY, h);
            uint256 sv = uint256(s);
            if (sv > N_ORDER / 2) sv = N_ORDER - sv;
            sigs[i] = der(uint256(r), sv);
        }
        tx_ = build(n, sigs);
        BtcLib.Tx memory f = BtcLib.parse(tx_);
        proofs = new SpendVerifier.InputProof[](signed);
        for (uint256 i = 0; i < signed; i++) {
            proofs[i].pubkey = pub;
            proofs[i].inputIndex = i;
            proofs[i].sigPushOffset = f.ins[i].scriptStart;
        }
    }

    function _pubOf() internal returns (bytes memory) {
        Vm.Wallet memory w = vm.createWallet(KEY);
        return abi.encodePacked(uint8(4), w.publicKeyX, w.publicKeyY);
    }

    function _measure(uint256 n, uint256 signed) internal returns (uint256 size, uint256 gasUsed) {
        bytes memory pub = _pubOf();
        (bytes memory t, SpendVerifier.InputProof[] memory proofs) = makeTx(n, signed, pub);
        bytes32 root = keccak256(abi.encode(pub)); // KEY series: the root is the single leaf
        VerifyHarness h = new VerifyHarness();
        (uint256 a, uint256 b) = h.measure(SpendVerifier.Kind.KEY, root, t, proofs);
        gasUsed = a + b;
        size = t.length;
        // calldata for the transaction bytes, at the EIP-7623 floor of 40 gas a byte
        assertLt(gasUsed + 40 * size + 400_000, TX_GAS_CAP, "does not fit in one Ethereum transaction");
    }

    function test_gas_by_size() public {
        uint256[6] memory ns = [uint256(10), 50, 100, 200, 400, 850];
        for (uint256 k = 0; k < ns.length; k++) {
            (uint256 size, uint256 g1) = _measure(ns[k], 1);
            emit log_named_uint(string.concat("inputs ", vm.toString(ns[k]), " bytes ", vm.toString(size), " | gas, prove 1 input"), g1);
        }
    }

    function test_gas_many_inputs_100kb() public {
        (uint256 size, uint256 g20) = _measure(850, 20);
        emit log_named_uint(string.concat("bytes ", vm.toString(size), " | gas, prove 20 inputs"), g20);
    }

    /// The fast signature hash (blank once, splice per input) must equal the general one
    /// for every hash type that behaves as ALL, at every input.
    function testFuzz_fast_sighash_matches_general(uint8 n_, uint8 i_, uint8 ht_) public {
        uint256 n = bound(n_, 1, 40);
        uint256 i = bound(i_, 0, n - 1);
        uint32 ht = uint32(ht_);
        vm.assume((ht & 0x80) == 0 && (ht & 0x1f) != 2 && (ht & 0x1f) != 3);
        bytes[] memory sigs = new bytes[](n);
        for (uint256 j = 0; j < n; j++) sigs[j] = abi.encodePacked(keccak256(abi.encode(j)), bytes7(0));
        bytes memory t = build(n, sigs);
        BtcLib.Tx memory p = BtcLib.parse(t);
        bytes memory sc = BtcLib.p2pkScript(_pubOf());
        assertEq(BtcLib.sighashAll(BtcLib.blank(t, p), i, sc, ht), BtcLib.legacySighash(t, p, i, sc, ht));
    }

    /// In a KEY series, a SIGHASH_SINGLE signature on an input with no matching output is refused:
    /// its message is the constant 1, so it would fit any transaction.
    function test_key_series_refuses_single_bug() public {
        bytes memory pub = _pubOf();
        bytes[] memory sigs = new bytes[](2);
        (, bytes32 r, bytes32 s) = vm.sign(KEY, bytes32(uint256(1) << 248));
        uint256 sv = uint256(s);
        if (sv > N_ORDER / 2) sv = N_ORDER - sv;
        bytes memory d = der(uint256(r), sv);
        d[d.length - 1] = 0x03; // SIGHASH_SINGLE
        sigs[0] = new bytes(72);
        sigs[1] = d; // input 1, but the transaction has one output
        bytes memory t = build(2, sigs);
        BtcLib.Tx memory f = BtcLib.parse(t);
        SpendVerifier.InputProof[] memory proofs = new SpendVerifier.InputProof[](1);
        proofs[0].pubkey = pub;
        proofs[0].inputIndex = 1;
        proofs[0].sigPushOffset = f.ins[1].scriptStart;
        VerifyHarness h = new VerifyHarness();
        vm.expectRevert(BtcLib.BadSig.selector);
        h.measure(SpendVerifier.Kind.KEY, keccak256(abi.encode(pub)), t, proofs);
    }

    /// The largest transaction one claim can prove: logged, not asserted. Bitcoin's relay policy caps
    /// standard transactions at 100 kB; a miner can include larger ones.
    function test_size_limit() public {
        uint256[4] memory ns = [uint256(1300), 1700, 2100, 2600];
        bytes memory pub = _pubOf();
        for (uint256 k = 0; k < ns.length; k++) {
            (bytes memory t, SpendVerifier.InputProof[] memory proofs) = makeTx(ns[k], 1, pub);
            VerifyHarness h = new VerifyHarness();
            (uint256 a, uint256 b) = h.measure(SpendVerifier.Kind.KEY, keccak256(abi.encode(pub)), t, proofs);
            emit log_named_uint(string.concat("bytes ", vm.toString(t.length), " | exec + calldata at 40/byte"), a + b + 40 * t.length);
        }
    }
}
