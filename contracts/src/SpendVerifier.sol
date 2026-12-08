// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BtcLib} from "./BtcLib.sol";

/// @title Checks that a Bitcoin transaction spends listed outputs or keys.
/// @notice Deployed as a separate library to keep the market contract under the size limit.
library SpendVerifier {
    error NotListed();
    error WrongOutpoint();
    error BadSignature();
    error SixtyFourBytes();
    error MerkleMismatch();

    enum Kind {
        OUTPUT, // leaves are specific outputs: (txid, vout, value, pubkey)
        KEY // leaves are keys: any output paid to the key counts
    }

    struct InputProof {
        bytes32 txid; // internal byte order; zero in a KEY series
        uint32 vout;
        uint64 value;
        bytes pubkey; // 65 bytes, uncompressed
        bytes32[] leafBranch;
        uint256 leafIndex;
        uint256 inputIndex;
        uint256 sigPushOffset;
        bool pkhForm; // KEY series only: the spent output was pay-to-public-key-hash
    }

    function leafHash(Kind kind, InputProof memory p) internal pure returns (bytes32) {
        return kind == Kind.KEY
            ? keccak256(abi.encode(p.pubkey))
            : keccak256(abi.encode(p.txid, p.vout, p.value, p.pubkey));
    }

    function keccakRoot(bytes32 leaf, bytes32[] memory branch, uint256 index) internal pure returns (bytes32 cur) {
        cur = leaf;
        for (uint256 i = 0; i < branch.length; i++) {
            cur = (index & 1) == 1 ? keccak256(abi.encodePacked(branch[i], cur)) : keccak256(abi.encodePacked(cur, branch[i]));
            index >>= 1;
        }
        if (index != 0) revert NotListed();
    }

    /// @notice Verify every input proof against the list and the transaction.
    /// @return leaves the leaf hash of each proven input
    function verifyInputs(Kind kind, bytes32 listRoot, bytes memory btcTx, InputProof[] memory proofs)
        public
        pure
        returns (bytes32[] memory leaves)
    {
        if (btcTx.length == 64) revert SixtyFourBytes();
        BtcLib.Tx memory t = BtcLib.parse(btcTx);
        BtcLib.Blank memory blanked = BtcLib.blank(btcTx, t);
        leaves = new bytes32[](proofs.length);
        for (uint256 k = 0; k < proofs.length; k++) {
            InputProof memory p = proofs[k];
            bytes32 leaf = leafHash(kind, p);
            if (keccakRoot(leaf, p.leafBranch, p.leafIndex) != listRoot) revert NotListed();
            leaves[k] = leaf;
            if (p.inputIndex >= t.ins.length) revert WrongOutpoint();
            bytes memory scriptCode;
            if (kind == Kind.OUTPUT) {
                BtcLib.Input memory inp = t.ins[p.inputIndex];
                if (inp.prevTxid != p.txid || inp.vout != p.vout) revert WrongOutpoint();
                scriptCode = BtcLib.p2pkScript(p.pubkey);
            } else {
                scriptCode = p.pkhForm ? BtcLib.p2pkhScript(p.pubkey) : BtcLib.p2pkScript(p.pubkey);
            }
            bool ok = BtcLib.verifyInputWith(
                btcTx, t, blanked, p.inputIndex, p.sigPushOffset, p.pubkey, scriptCode, kind == Kind.KEY
            );
            if (!ok) revert BadSignature();
        }
    }

    /// @notice Check the transaction and the block's coinbase are in a block with `merkleRoot`,
    /// with branches of equal length (which pins the tree's depth).
    function verifyInclusion(
        bytes memory btcTx,
        bytes32[] memory txBranch,
        uint256 txPosition,
        bytes memory coinbaseTx,
        bytes32[] memory coinbaseBranch,
        bytes32 merkleRoot
    ) public pure returns (bytes32 txid) {
        if (coinbaseTx.length == 64 || txBranch.length != coinbaseBranch.length) revert MerkleMismatch();
        txid = BtcLib.sha256d(btcTx);
        if (BtcLib.merkleRoot(txid, txBranch, txPosition) != merkleRoot) revert MerkleMismatch();
        if (BtcLib.merkleRoot(BtcLib.sha256d(coinbaseTx), coinbaseBranch, 0) != merkleRoot) revert MerkleMismatch();
    }
}
