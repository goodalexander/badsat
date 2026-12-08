// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {BtcLib} from "../src/BtcLib.sol";
import {V} from "./Vectors.sol";

contract BtcLibHarness {
    function txid(bytes memory b) external pure returns (bytes32) { return BtcLib.reverse32(BtcLib.sha256d(b)); }
    function prevTxid(bytes memory b, uint256 i) external pure returns (bytes32, uint32) {
        BtcLib.Tx memory t = BtcLib.parse(b);
        return (BtcLib.reverse32(t.ins[i].prevTxid), t.ins[i].vout);
    }
    function verifyP2PK(bytes memory b, uint256 i, uint256 off, bytes memory pub) external pure returns (bool) {
        BtcLib.Tx memory t = BtcLib.parse(b);
        return BtcLib.verifyInput(b, t, i, off, pub, BtcLib.p2pkScript(pub));
    }
    function scriptStart(bytes memory b, uint256 i) external pure returns (uint256) {
        return BtcLib.parse(b).ins[i].scriptStart;
    }
    function pow(bytes memory h) external pure returns (bool) { return BtcLib.powOk(h); }
    function hash(bytes memory h) external pure returns (bytes32) { return BtcLib.reverse32(BtcLib.headerHash(h)); }
    function prev(bytes memory h) external pure returns (bytes32) { return BtcLib.headerPrev(h); }
    function root(bytes memory h) external pure returns (bytes32) { return BtcLib.headerMerkleRoot(h); }
    function merkle(bytes32 leaf, bytes32[] memory br, uint256 idx) external pure returns (bytes32) {
        return BtcLib.merkleRoot(leaf, br, idx);
    }
    function sha256d(bytes memory b) external pure returns (bytes32) { return BtcLib.sha256d(b); }
}

contract BtcLibTest is Test {
    BtcLibHarness h;

    function setUp() public { h = new BtcLibHarness(); }

    function test_txid_matches_node() public view {
        assertEq(h.txid(V.SPEND170), V.SPEND170_TXID_DISPLAY);
    }

    function test_spend_references_block9_coin() public view {
        (bytes32 p, uint32 vout) = h.prevTxid(V.SPEND170, 0);
        assertEq(p, V.PREV9_TXID_DISPLAY);
        assertEq(vout, 0);
    }

    /// The core claim: the EVM verifies a real Satoshi-era Bitcoin signature.
    function test_verifies_satoshi_signature() public {
        uint256 off = h.scriptStart(V.SPEND170, 0);
        uint256 g = gasleft();
        bool ok = h.verifyP2PK(V.SPEND170, 0, off, V.PUBKEY9);
        emit log_named_uint("gas: parse + sighash + DER + ecrecover", g - gasleft());
        assertTrue(ok);
    }

    function test_rejects_wrong_key() public view {
        bytes memory other = V.PUBKEY9;
        other[64] = bytes1(uint8(other[64]) ^ 1);
        uint256 off = h.scriptStart(V.SPEND170, 0);
        assertFalse(h.verifyP2PK(V.SPEND170, 0, off, other));
    }

    function test_rejects_tampered_transaction() public view {
        bytes memory t = V.SPEND170;
        t[t.length - 10] = bytes1(uint8(t[t.length - 10]) ^ 1); // flip a bit in an output
        uint256 off = h.scriptStart(t, 0);
        assertFalse(h.verifyP2PK(t, 0, off, V.PUBKEY9));
    }

    function test_rejects_tampered_signature() public {
        bytes memory t = V.SPEND170;
        uint256 off = h.scriptStart(t, 0);
        t[off + 10] = bytes1(uint8(t[off + 10]) ^ 1); // inside r
        assertFalse(h.verifyP2PK(t, 0, off, V.PUBKEY9));
    }

    function test_headers_proof_of_work() public view {
        assertTrue(h.pow(V.HEADER0));
        assertTrue(h.pow(V.HEADER1));
        assertTrue(h.pow(V.HEADER169));
        assertTrue(h.pow(V.HEADER170));
        assertTrue(h.pow(V.HEADER171));
        assertEq(h.hash(V.HEADER170), V.HASH170_DISPLAY);
    }

    function test_rejects_header_without_work() public view {
        bytes memory bad = V.HEADER170;
        bad[76] = bytes1(uint8(bad[76]) ^ 1); // change the nonce
        assertFalse(h.pow(bad));
    }

    function test_header_links() public view {
        assertEq(h.prev(V.HEADER170), h.sha256d(V.HEADER169));
        assertEq(h.prev(V.HEADER171), h.sha256d(V.HEADER170));
    }

    function test_spend_is_in_block170() public view {
        bytes32[] memory br = new bytes32[](1);
        br[0] = V.CB170_TXID_INTERNAL;
        bytes32 leaf = h.sha256d(V.SPEND170);
        assertEq(h.merkle(leaf, br, 1), h.root(V.HEADER170));
    }
}
