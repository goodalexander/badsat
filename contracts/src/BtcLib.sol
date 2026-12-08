// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title Bitcoin parsing and verification for legacy (pre-SegWit) transactions.
/// @notice Byte order: hashes are kept in Bitcoin's internal order (the raw output
/// of double SHA-256). Displayed txids and block hashes are the byte-reverse.
library BtcLib {
    error BadTx();
    error WitnessNotSupported();
    error BadSig();
    error BadPush();

    struct Input {
        bytes32 prevTxid; // internal byte order
        uint32 vout;
        uint256 prevoutStart; // offset of the 36-byte outpoint
        uint256 scriptStart;
        uint256 scriptLen;
        uint32 sequence;
    }

    struct Output {
        uint256 start; // offset of the 8-byte value
        uint256 end; // offset after the script
    }

    struct Tx {
        Input[] ins;
        Output[] outs;
        uint256 outsStart; // offset of the output count
        uint256 outsEnd; // offset of the locktime
    }

    // ---------------------------------------------------------------- hashing

    function sha256d(bytes memory b) internal pure returns (bytes32) {
        return sha256(abi.encodePacked(sha256(b)));
    }

    function reverse32(bytes32 x) internal pure returns (bytes32 r) {
        uint256 v = uint256(x);
        v = ((v & 0xFF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00) >> 8)
            | ((v & 0x00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF) << 8);
        v = ((v & 0xFFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000) >> 16)
            | ((v & 0x0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF0000FFFF) << 16);
        v = ((v & 0xFFFFFFFF00000000FFFFFFFF00000000FFFFFFFF00000000FFFFFFFF00000000) >> 32)
            | ((v & 0x00000000FFFFFFFF00000000FFFFFFFF00000000FFFFFFFF00000000FFFFFFFF) << 32);
        v = ((v & 0xFFFFFFFFFFFFFFFF0000000000000000FFFFFFFFFFFFFFFF0000000000000000) >> 64)
            | ((v & 0x0000000000000000FFFFFFFFFFFFFFFF0000000000000000FFFFFFFFFFFFFFFF) << 64);
        r = bytes32((v >> 128) | (v << 128));
    }

    // ---------------------------------------------------------------- reading

    function readLE(bytes memory b, uint256 off, uint256 n) internal pure returns (uint256 v) {
        if (off + n > b.length) revert BadTx();
        for (uint256 i = 0; i < n; i++) {
            v |= uint256(uint8(b[off + i])) << (8 * i);
        }
    }

    function readVarInt(bytes memory b, uint256 off) internal pure returns (uint256 v, uint256 next) {
        if (off >= b.length) revert BadTx();
        uint8 p = uint8(b[off]);
        if (p < 0xfd) return (p, off + 1);
        if (p == 0xfd) return (readLE(b, off + 1, 2), off + 3);
        if (p == 0xfe) return (readLE(b, off + 1, 4), off + 5);
        return (readLE(b, off + 1, 8), off + 9);
    }

    function slice32(bytes memory b, uint256 off) internal pure returns (bytes32 r) {
        if (off + 32 > b.length) revert BadTx();
        assembly {
            r := mload(add(add(b, 32), off))
        }
    }

    /// @notice Parse a transaction in legacy serialisation. Rejects the SegWit
    /// serialisation: claimants must strip witness data.
    function parse(bytes memory b) internal pure returns (Tx memory t) {
        if (b.length < 10) revert BadTx();
        uint256 off = 4; // version
        if (uint8(b[off]) == 0x00) revert WitnessNotSupported();
        uint256 nIn;
        (nIn, off) = readVarInt(b, off);
        if (nIn == 0 || nIn > b.length / 41) revert BadTx();
        t.ins = new Input[](nIn);
        for (uint256 i = 0; i < nIn; i++) {
            Input memory inp = t.ins[i];
            inp.prevoutStart = off;
            inp.prevTxid = slice32(b, off);
            inp.vout = uint32(readLE(b, off + 32, 4));
            off += 36;
            uint256 len;
            (len, off) = readVarInt(b, off);
            inp.scriptStart = off;
            inp.scriptLen = len;
            off += len;
            inp.sequence = uint32(readLE(b, off, 4));
            off += 4;
        }
        t.outsStart = off;
        uint256 nOut;
        (nOut, off) = readVarInt(b, off);
        if (nOut > b.length / 9) revert BadTx();
        t.outs = new Output[](nOut);
        for (uint256 i = 0; i < nOut; i++) {
            t.outs[i].start = off;
            off += 8;
            uint256 len;
            (len, off) = readVarInt(b, off);
            off += len;
            t.outs[i].end = off;
        }
        t.outsEnd = off;
        if (off + 4 != b.length) revert BadTx();
    }

    // ---------------------------------------------------------------- writing

    struct W {
        bytes buf;
        uint256 n;
    }

    function wByte(W memory w, uint8 x) private pure {
        w.buf[w.n++] = bytes1(x);
    }

    function wLE(W memory w, uint256 v, uint256 n) private pure {
        for (uint256 i = 0; i < n; i++) wByte(w, uint8(v >> (8 * i)));
    }

    function wVarInt(W memory w, uint256 v) private pure {
        if (v < 0xfd) wByte(w, uint8(v));
        else if (v <= 0xffff) { wByte(w, 0xfd); wLE(w, v, 2); }
        else if (v <= 0xffffffff) { wByte(w, 0xfe); wLE(w, v, 4); }
        else { wByte(w, 0xff); wLE(w, v, 8); }
    }

    /// @dev Bulk copy with MCOPY (EIP-5656). Bounds are checked here because MCOPY does not.
    function wCopy(W memory w, bytes memory src, uint256 from, uint256 to) private pure {
        bytes memory buf = w.buf;
        uint256 n = w.n;
        if (to < from || to > src.length || n + (to - from) > buf.length) revert BadTx();
        uint256 len = to - from;
        assembly ("memory-safe") {
            mcopy(add(add(buf, 32), n), add(add(src, 32), from), len)
        }
        w.n = n + len;
    }

    function wBytes(W memory w, bytes memory src) private pure {
        wCopy(w, src, 0, src.length);
    }

    // ---------------------------------------------------------------- sighash

    /// @notice Bitcoin's legacy signature hash for input `i`.
    /// @param scriptCode the script being spent (for P2PK: <pubkey> OP_CHECKSIG).
    /// @param hashType the full hash-type value (last byte of the signature).
    /// @return h the 32-byte message, as passed to ECDSA (and to ecrecover).
    function legacySighash(bytes memory b, Tx memory t, uint256 i, bytes memory scriptCode, uint32 hashType)
        internal
        pure
        returns (bytes32 h)
    {
        uint256 base = hashType & 0x1f;
        bool acp = (hashType & 0x80) != 0;
        if (base == 3 && i >= t.outs.length) {
            // The SIGHASH_SINGLE bug: the message is uint256(1), little-endian.
            return bytes32(uint256(1) << 248);
        }
        // The buffer is scratch: free it on return, so proving many inputs does not grow memory.
        uint256 fmp;
        assembly ("memory-safe") {
            fmp := mload(0x40)
        }
        W memory w = W(new bytes(b.length + scriptCode.length + 32 + 9 * t.outs.length), 0);
        wCopy(w, b, 0, 4); // version
        if (acp) {
            wVarInt(w, 1);
            _wInput(w, b, t.ins[i], scriptCode, t.ins[i].sequence);
        } else {
            wVarInt(w, t.ins.length);
            for (uint256 j = 0; j < t.ins.length; j++) {
                bool zeroSeq = j != i && (base == 2 || base == 3);
                _wInput(w, b, t.ins[j], j == i ? scriptCode : bytes(""), zeroSeq ? 0 : t.ins[j].sequence);
            }
        }
        if (base == 2) {
            wVarInt(w, 0);
        } else if (base == 3) {
            wVarInt(w, i + 1);
            for (uint256 j = 0; j < i; j++) {
                wLE(w, type(uint64).max, 8);
                wVarInt(w, 0);
            }
            wCopy(w, b, t.outs[i].start, t.outs[i].end);
        } else {
            wCopy(w, b, t.outsStart, t.outsEnd);
        }
        wCopy(w, b, t.outsEnd, t.outsEnd + 4); // locktime
        wLE(w, hashType, 4);
        bytes memory out = w.buf;
        uint256 n = w.n;
        assembly ("memory-safe") {
            mstore(out, n)
        }
        h = sha256d(out);
        assembly ("memory-safe") {
            mstore(0x40, fmp)
        }
    }

    function _wInput(W memory w, bytes memory b, Input memory inp, bytes memory script, uint32 seq) private pure {
        wCopy(w, b, inp.prevoutStart, inp.prevoutStart + 36);
        wVarInt(w, script.length);
        wBytes(w, script);
        wLE(w, seq, 4);
    }

    // ---------------------------------------------------------------- signatures

    /// @notice Read one data push from a script at `off`. Accepts direct pushes
    /// and OP_PUSHDATA1/2, all of which are valid by consensus.
    function readPush(bytes memory b, uint256 off, uint256 end) internal pure returns (uint256 start, uint256 len) {
        if (off >= end) revert BadPush();
        uint8 op = uint8(b[off]);
        if (op >= 1 && op <= 75) {
            start = off + 1;
            len = op;
        } else if (op == 0x4c) {
            len = uint8(b[off + 1]);
            start = off + 2;
        } else if (op == 0x4d) {
            len = readLE(b, off + 1, 2);
            start = off + 3;
        } else {
            revert BadPush();
        }
        if (start + len > end) revert BadPush();
    }

    /// @notice Strict DER (BIP 66) check and decode. `sig` excludes the hash-type byte.
    function parseDER(bytes memory sig) internal pure returns (uint256 r, uint256 s) {
        uint256 n = sig.length;
        if (n < 8 || n > 72) revert BadSig();
        if (uint8(sig[0]) != 0x30 || uint8(sig[1]) != n - 2) revert BadSig();
        uint256 lenR = uint8(sig[3]);
        if (uint8(sig[2]) != 0x02 || lenR == 0 || 5 + lenR >= n) revert BadSig();
        uint256 lenS = uint8(sig[5 + lenR]);
        if (uint8(sig[4 + lenR]) != 0x02 || lenS == 0 || lenR + lenS + 6 != n) revert BadSig();
        if (uint8(sig[4]) & 0x80 != 0) revert BadSig();
        if (lenR > 1 && uint8(sig[4]) == 0 && uint8(sig[5]) & 0x80 == 0) revert BadSig();
        uint256 sOff = 6 + lenR;
        if (uint8(sig[sOff]) & 0x80 != 0) revert BadSig();
        if (lenS > 1 && uint8(sig[sOff]) == 0 && uint8(sig[sOff + 1]) & 0x80 == 0) revert BadSig();
        r = _int(sig, 4, lenR);
        s = _int(sig, sOff, lenS);
    }

    function _int(bytes memory b, uint256 off, uint256 len) private pure returns (uint256 v) {
        // Strip a single leading zero; a value longer than 32 bytes is invalid.
        if (len == 33) {
            if (uint8(b[off]) != 0) revert BadSig();
            off++;
            len--;
        }
        if (len > 32) revert BadSig();
        for (uint256 i = 0; i < len; i++) v = (v << 8) | uint8(b[off + i]);
    }

    /// @notice Ethereum-style address of an uncompressed secp256k1 key (65 bytes, 0x04 prefix).
    function keyAddress(bytes memory pubkey) internal pure returns (address) {
        if (pubkey.length != 65 || uint8(pubkey[0]) != 0x04) revert BadSig();
        bytes32 h;
        assembly {
            h := keccak256(add(pubkey, 33), 64)
        }
        return address(uint160(uint256(h)));
    }

    /// @notice True if (r, s) is a valid ECDSA signature by `who` over `msgHash`.
    function verify(bytes32 msgHash, uint256 r, uint256 s, address who) internal pure returns (bool) {
        if (r == 0 || s == 0) return false;
        for (uint8 v = 27; v <= 28; v++) {
            if (ecrecover(msgHash, v, bytes32(r), bytes32(s)) == who) return true;
        }
        return false;
    }

    /// @notice The P2PK script for a key: <65-byte pubkey> OP_CHECKSIG.
    function p2pkScript(bytes memory pubkey) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(65), pubkey, uint8(0xac));
    }

    /// @notice The P2PKH script for a key: OP_DUP OP_HASH160 <20> OP_EQUALVERIFY OP_CHECKSIG.
    function p2pkhScript(bytes memory pubkey) internal pure returns (bytes memory) {
        bytes20 h = ripemd160(abi.encodePacked(sha256(pubkey)));
        return abi.encodePacked(uint8(0x76), uint8(0xa9), uint8(20), h, uint8(0x88), uint8(0xac));
    }

    /// @notice Verify that input `i` of `b` carries a valid signature by `pubkey`
    /// spending an output whose script is `scriptCode`.
    /// @param sigPushOffset offset (within the whole transaction) of the push holding the signature.
    function verifyInput(bytes memory b, Tx memory t, uint256 i, uint256 sigPushOffset, bytes memory pubkey, bytes memory scriptCode)
        internal
        pure
        returns (bool)
    {
        return verifyInputWith(b, t, blank(b, t), i, sigPushOffset, pubkey, scriptCode, false);
    }

    /// @notice As `verifyInput`, reusing a blanked copy of the transaction across inputs.
    /// @param noSingleBug refuse the SIGHASH_SINGLE case whose message is the constant 1. A signature
    /// over that constant fits any transaction, so it proves key use only when the spent outpoint is
    /// pinned by other means (an OUTPUT series), not in a KEY series.
    function verifyInputWith(
        bytes memory b,
        Tx memory t,
        Blank memory k,
        uint256 i,
        uint256 sigPushOffset,
        bytes memory pubkey,
        bytes memory scriptCode,
        bool noSingleBug
    ) internal pure returns (bool) {
        Input memory inp = t.ins[i];
        uint256 end = inp.scriptStart + inp.scriptLen;
        if (sigPushOffset < inp.scriptStart) revert BadPush();
        (uint256 start, uint256 len) = readPush(b, sigPushOffset, end);
        if (len < 9) revert BadSig();
        bytes memory der = new bytes(len - 1);
        for (uint256 j = 0; j < len - 1; j++) der[j] = b[start + j];
        uint32 hashType = uint8(b[start + len - 1]);
        (uint256 r, uint256 s) = parseDER(der);
        uint256 base = hashType & 0x1f;
        if (noSingleBug && base == 3 && i >= t.outs.length) revert BadSig();
        bytes32 m = (hashType & 0x80) == 0 && base != 2 && base != 3
            ? sighashAll(k, i, scriptCode, hashType)
            : legacySighash(b, t, i, scriptCode, hashType);
        return verify(m, r, s, keyAddress(pubkey));
    }

    // ---------------------------------------------------------------- fast signature hash

    /// @notice The transaction with every input script emptied, and where each emptied
    /// script's length byte sits. Built once; every ALL-type signature hash is a splice of it.
    struct Blank {
        bytes buf;
        uint256[] pos;
    }

    function blank(bytes memory b, Tx memory t) internal pure returns (Blank memory k) {
        uint256 n = t.ins.length;
        uint256 size = b.length;
        for (uint256 j = 0; j < n; j++) {
            Input memory inp = t.ins[j];
            size -= inp.scriptLen + (inp.scriptStart - inp.prevoutStart - 36) - 1;
        }
        W memory w = W(new bytes(size), 0);
        k.pos = new uint256[](n);
        wCopy(w, b, 0, t.ins[0].prevoutStart); // version and input count
        for (uint256 j = 0; j < n; j++) {
            Input memory inp = t.ins[j];
            wCopy(w, b, inp.prevoutStart, inp.prevoutStart + 36);
            k.pos[j] = w.n;
            wByte(w, 0);
            uint256 seq = inp.scriptStart + inp.scriptLen;
            wCopy(w, b, seq, seq + 4);
        }
        wCopy(w, b, t.outsStart, b.length); // outputs and locktime
        if (w.n != size) revert BadTx();
        k.buf = w.buf;
    }

    /// @notice Legacy signature hash for a hash type that behaves as ALL (no ANYONECANPAY, not
    /// NONE or SINGLE): the blanked transaction with `scriptCode` spliced in at input `i`.
    function sighashAll(Blank memory k, uint256 i, bytes memory scriptCode, uint32 hashType)
        internal
        pure
        returns (bytes32 h)
    {
        if (scriptCode.length >= 0xfd) revert BadTx();
        uint256 fmp;
        assembly ("memory-safe") {
            fmp := mload(0x40)
        }
        bytes memory src = k.buf;
        uint256 p = k.pos[i];
        uint256 sl = scriptCode.length;
        bytes memory m = new bytes(src.length + sl + 4);
        assembly ("memory-safe") {
            let d := add(m, 32)
            let s := add(src, 32)
            mcopy(d, s, p)
            mstore8(add(d, p), sl)
            mcopy(add(d, add(p, 1)), add(scriptCode, 32), sl)
            let rest := sub(mload(src), add(p, 1))
            mcopy(add(d, add(p, add(1, sl))), add(s, add(p, 1)), rest)
            let o := add(d, add(add(p, add(1, sl)), rest))
            mstore8(o, and(hashType, 0xff))
            mstore8(add(o, 1), and(shr(8, hashType), 0xff))
            mstore8(add(o, 2), and(shr(16, hashType), 0xff))
            mstore8(add(o, 3), and(shr(24, hashType), 0xff))
        }
        h = sha256d(m);
        assembly ("memory-safe") {
            mstore(0x40, fmp)
        }
    }

    // ---------------------------------------------------------------- headers

    function headerHash(bytes memory h) internal pure returns (bytes32) {
        if (h.length != 80) revert BadTx();
        return sha256d(h);
    }

    function headerPrev(bytes memory h) internal pure returns (bytes32) { return slice32(h, 4); }
    function headerMerkleRoot(bytes memory h) internal pure returns (bytes32) { return slice32(h, 36); }
    function headerTime(bytes memory h) internal pure returns (uint32) { return uint32(readLE(h, 68, 4)); }
    function headerBits(bytes memory h) internal pure returns (uint32) { return uint32(readLE(h, 72, 4)); }

    function bitsToTarget(uint32 bits) internal pure returns (uint256) {
        uint256 exp = bits >> 24;
        uint256 mant = bits & 0x007fffff;
        if (bits & 0x00800000 != 0) return 0; // negative: invalid
        return exp <= 3 ? mant >> (8 * (3 - exp)) : mant << (8 * (exp - 3));
    }

    /// @notice Work represented by a target, as Bitcoin computes it.
    function work(uint256 target) internal pure returns (uint256) {
        return (~target / (target + 1)) + 1;
    }

    /// @notice True if the header's hash meets the target in its own bits field.
    function powOk(bytes memory h) internal pure returns (bool) {
        uint256 target = bitsToTarget(headerBits(h));
        return target != 0 && uint256(reverse32(headerHash(h))) <= target;
    }

    /// @notice Compute a Merkle root from a leaf (internal order), its branch, and its index.
    function merkleRoot(bytes32 leaf, bytes32[] memory branch, uint256 index) internal pure returns (bytes32 cur) {
        cur = leaf;
        for (uint256 i = 0; i < branch.length; i++) {
            cur = (index & 1) == 1
                ? sha256d(abi.encodePacked(branch[i], cur))
                : sha256d(abi.encodePacked(cur, branch[i]));
            index >>= 1;
        }
        if (index != 0) revert BadTx();
    }
}
