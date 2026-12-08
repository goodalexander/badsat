// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BtcLib} from "./BtcLib.sol";

/// @title A lazily relayed, fork-aware Bitcoin header chain.
/// @notice Headers are relayed in runs of 1 to 2,016. Each run records its parent
/// run and the height at which it attaches. Forks are runs that attach below the
/// end of their parent. Ancestry is answered with skew-binary jump pointers over
/// runs, so a query costs O(log runs) whatever the number of forks; no fork limit
/// and no checkpoint advance are needed.
contract HeaderStore {
    error BadContext();
    error BadLink();
    error BadBits();
    error BadPow();
    error BadTime();
    error BadRun();
    error DuplicateRun();

    uint256 public constant MAX_RUN = 2016;
    /// Inside a run, the context is stored every CHECKPOINT headers, so a fork from inside a run
    /// resends at most CHECKPOINT parent headers, never the whole run.
    uint256 public constant CHECKPOINT = 144;
    uint256 public constant MAX_FUTURE = 2 hours;
    uint256 internal constant TARGET_TIMESPAN = 14 days;
    uint256 internal constant RETARGET_INTERVAL = 2016;

    /// Proof-of-work limit, as compact bits. Mainnet: 0x1d00ffff.
    uint32 public immutable powLimitBits;
    /// False only for test networks that do not retarget.
    bool public immutable retargeting;

    /// The state of the chain at one header: what the next header is checked against.
    struct Ctx {
        bytes32 hash; // internal byte order
        uint32 height;
        uint32 bits;
        uint32 epochStart; // timestamp of the first block of the current difficulty epoch
        uint256 cumWork;
        uint32[11] times; // timestamps of the last 11 headers, oldest first
    }

    struct Run {
        uint32 parent;
        uint32 jump;
        uint32 depth;
        uint32 startHeight; // height of the first header in the run
        uint32 endHeight;
        uint32 attach; // height in the parent at which this run attaches
        uint32 endTime; // timestamp of the last header
        address relayer;
        uint256 cumWork; // at the last header
        bytes32 root; // keccak Merkle root over the run's header hashes
        bytes32 startCtx; // hash of the context at `attach`
        bytes32 endCtx; // hash of the context at `endHeight`
    }

    Run[] public runs;
    uint256 public best; // run with the most cumulative work at its end
    uint256 public lastSwitch; // when the best chain last changed to a non-descendant
    mapping(bytes32 => bool) private seenChild;
    /// run => k => hash of the context after the run's first k * CHECKPOINT headers
    mapping(uint256 => mapping(uint256 => bytes32)) public checkpointCtx;

    event Extended(uint256 indexed run, uint256 indexed parent, uint256 startHeight, uint256 endHeight, address relayer);
    event BestChanged(uint256 indexed run, bool switched);

    constructor(Ctx memory checkpoint, uint32 powLimitBits_, bool retargeting_) {
        powLimitBits = powLimitBits_;
        retargeting = retargeting_;
        bytes32[] memory leaf = new bytes32[](1);
        leaf[0] = checkpoint.hash;
        runs.push(
            Run({
                parent: 0,
                jump: 0,
                depth: 0,
                startHeight: checkpoint.height,
                endHeight: checkpoint.height,
                attach: checkpoint.height,
                endTime: checkpoint.times[10],
                relayer: address(0),
                cumWork: checkpoint.cumWork,
                root: _merkle(leaf),
                startCtx: bytes32(0),
                endCtx: keccak256(abi.encode(checkpoint))
            })
        );
        lastSwitch = block.timestamp;
    }

    // ---------------------------------------------------------------- relaying

    /// @notice Relay headers that attach to `parentRun` at height `attach`.
    /// @param ctx the context at `attach`, if `attach` is the parent's end: it must hash to the
    /// parent's end context. Otherwise (a fork from inside the parent) it is the parent's start
    /// context or one of its stored checkpoints at or below `attach`, and `parentHeaders` are the
    /// parent's headers from there to the next checkpoint or the parent's end. The replay must
    /// reproduce that stored context exactly, which pins every replayed header.
    function extend(uint256 parentRun, uint32 attach, Ctx calldata ctx, bytes calldata parentHeaders, bytes calldata headers)
        external
        returns (uint256 id)
    {
        if (parentRun >= runs.length) revert BadRun();
        Run storage p = runs[parentRun];
        uint256 n = headers.length / 80;
        if (n == 0 || n > MAX_RUN || headers.length != n * 80) revert BadRun();
        if (attach < p.startHeight || attach > p.endHeight) revert BadRun();

        Ctx memory c = ctx; // copied from calldata into memory once
        bytes32 nextInParent; // the parent's own header after `attach`, if any
        if (attach == p.endHeight) {
            if (keccak256(abi.encode(ctx)) != p.endCtx) revert BadContext();
        } else {
            (c, nextInParent) = _replay(parentRun, p, attach, ctx, parentHeaders);
        }

        // Refuse a run whose first header is already stored at the same place.
        bytes32 first = BtcLib.headerHash(headers[0:80]);
        if (first == nextInParent) revert DuplicateRun();
        bytes32 key = keccak256(abi.encode(parentRun, attach, first));
        if (seenChild[key]) revert DuplicateRun();
        seenChild[key] = true;

        bytes32 startCtx = keccak256(abi.encode(c));
        bytes32[] memory leaves = new bytes32[](n);
        id = runs.length;
        for (uint256 i = 0; i < n; i++) {
            _step(c, headers, i * 80, true);
            leaves[i] = c.hash;
            if ((i + 1) % CHECKPOINT == 0 && i + 1 < n) checkpointCtx[id][(i + 1) / CHECKPOINT] = keccak256(abi.encode(c));
        }

        uint32 jmp = _jumpFor(parentRun);
        runs.push(
            Run({
                parent: uint32(parentRun),
                jump: jmp,
                depth: p.depth + 1,
                startHeight: attach + 1,
                endHeight: c.height,
                attach: attach,
                endTime: c.times[10],
                relayer: msg.sender,
                cumWork: c.cumWork,
                root: _merkle(leaves),
                startCtx: startCtx,
                endCtx: keccak256(abi.encode(c))
            })
        );
        emit Extended(id, parentRun, attach + 1, c.height, msg.sender);

        if (c.cumWork > runs[best].cumWork) {
            Run storage b = runs[best];
            bool descendant = isUnder(best, b.endHeight, id);
            if (!descendant) lastSwitch = block.timestamp;
            best = id;
            emit BestChanged(id, !descendant);
        }
    }


    /// @dev Replay part of run `pr` to find the context at `attach` and the parent's own next header.
    /// Starts from an authenticated context and must end on the next stored one.
    function _replay(uint256 pr, Run storage p, uint32 attach, Ctx calldata ctx, bytes calldata hs)
        internal
        view
        returns (Ctx memory c, bytes32 nextInParent)
    {
        if (pr == 0) revert BadContext();
        bytes32 h0 = keccak256(abi.encode(ctx));
        uint256 j0; // parent headers already applied in `ctx`
        if (ctx.height + 1 == p.startHeight) {
            if (h0 != p.startCtx) revert BadContext();
        } else {
            if (ctx.height < p.startHeight) revert BadContext();
            j0 = ctx.height - p.startHeight + 1;
            if (j0 % CHECKPOINT != 0 || checkpointCtx[pr][j0 / CHECKPOINT] != h0) revert BadContext();
        }
        uint256 pn = p.endHeight - p.startHeight + 1;
        uint256 jEnd = (j0 / CHECKPOINT + 1) * CHECKPOINT;
        if (jEnd > pn) jEnd = pn;
        uint256 a = attach - p.startHeight; // index of the parent's header at `attach`
        if (attach < ctx.height || a + 1 >= jEnd || hs.length != (jEnd - j0) * 80) revert BadRun();
        Ctx memory r = ctx;
        if (attach == ctx.height) c = _copy(r);
        for (uint256 i = 0; i < jEnd - j0; i++) {
            _step(r, hs, i * 80, false); // proof of work was checked when stored
            if (j0 + i == a) c = _copy(r);
            if (j0 + i == a + 1) nextInParent = r.hash;
        }
        bytes32 endHash = keccak256(abi.encode(r));
        if (jEnd == pn ? endHash != p.endCtx : endHash != checkpointCtx[pr][jEnd / CHECKPOINT]) revert BadContext();
    }

    /// @dev Apply the header at byte offset `off` of `hs` to `c`, in place, allocating no memory.
    function _step(Ctx memory c, bytes calldata hs, uint256 off, bool check) internal view {
        bytes32 prev;
        uint256 time;
        uint256 bits;
        bytes32 h;
        assembly {
            let p := add(hs.offset, off)
            prev := calldataload(add(p, 4))
            let t := shr(224, calldataload(add(p, 68)))
            time := or(or(shl(24, and(t, 0xff)), shl(8, and(t, 0xff00))), or(and(shr(8, t), 0xff00), shr(24, t)))
            let b := shr(224, calldataload(add(p, 72)))
            bits := or(or(shl(24, and(b, 0xff)), shl(8, and(b, 0xff00))), or(and(shr(8, b), 0xff00), shr(24, b)))
            let m := mload(0x40) // use free memory as scratch, without moving the pointer
            calldatacopy(m, p, 80)
            if iszero(staticcall(gas(), 2, m, 80, 0x00, 32)) { revert(0, 0) }
            if iszero(staticcall(gas(), 2, 0x00, 32, 0x00, 32)) { revert(0, 0) }
            h := mload(0x00)
        }
        if (prev != c.hash) revert BadLink();
        uint32 height = c.height + 1;
        bool boundary = retargeting && height % RETARGET_INTERVAL == 0;
        uint256 expected = boundary ? _retarget(c.bits, c.times[10] - c.epochStart) : c.bits;
        if (bits != expected) revert BadBits();
        uint256 target = BtcLib.bitsToTarget(uint32(bits));
        if (check) {
            if (target == 0 || uint256(BtcLib.reverse32(h)) > target) revert BadPow();
            if (!_aboveMedian(c.times, time)) revert BadTime();
            if (time > block.timestamp + MAX_FUTURE) revert BadTime();
        }
        c.hash = h;
        c.height = height;
        c.bits = uint32(bits);
        if (boundary) c.epochStart = uint32(time);
        c.cumWork += BtcLib.work(target);
        uint32[11] memory ts = c.times;
        assembly {
            // shift the 11 timestamps down by one word and append the new one
            for { let i := 0 } lt(i, 10) { i := add(i, 1) } {
                mstore(add(ts, mul(i, 32)), mload(add(ts, mul(add(i, 1), 32))))
            }
            mstore(add(ts, 320), time)
        }
    }

    /// @dev `time` is above the median of the 11 values exactly when at least 6 of them are below it.
    function _aboveMedian(uint32[11] memory a, uint256 time) internal pure returns (bool ok) {
        assembly {
            let below := 0
            for { let i := 0 } lt(i, 11) { i := add(i, 1) } {
                below := add(below, lt(mload(add(a, mul(i, 32))), time))
            }
            ok := gt(below, 5)
        }
    }

    /// @dev Median of 11 values: the 6th smallest, by counting, with no copy.
    function _medianInPlace(uint32[11] memory a) internal pure returns (uint256) {
        for (uint256 i = 0; i < 11; i++) {
            uint256 v = a[i];
            uint256 less;
            uint256 equal;
            for (uint256 j = 0; j < 11; j++) {
                if (a[j] < v) less++;
                else if (a[j] == v) equal++;
            }
            if (less <= 5 && less + equal > 5) return v;
        }
        return 0; // unreachable
    }

    /// @dev Apply one header to a context (memory version, for tests). `check` enables proof-of-work and time rules.
    function _apply(Ctx memory c, bytes memory h, bool check) internal view returns (Ctx memory) {
        if (BtcLib.headerPrev(h) != c.hash) revert BadLink();
        uint32 height = c.height + 1;
        uint32 bits = BtcLib.headerBits(h);
        uint32 time = BtcLib.headerTime(h);
        bool boundary = retargeting && height % RETARGET_INTERVAL == 0;
        uint32 expected = boundary ? _retarget(c.bits, c.times[10] - c.epochStart) : c.bits;
        if (bits != expected) revert BadBits();
        if (check) {
            if (!BtcLib.powOk(h)) revert BadPow();
            if (time <= _median(c.times)) revert BadTime();
            if (time > block.timestamp + MAX_FUTURE) revert BadTime();
        }
        Ctx memory n;
        n.hash = BtcLib.headerHash(h);
        n.height = height;
        n.bits = bits;
        n.epochStart = boundary ? time : c.epochStart;
        n.cumWork = c.cumWork + BtcLib.work(BtcLib.bitsToTarget(bits));
        for (uint256 i = 0; i < 10; i++) n.times[i] = c.times[i + 1];
        n.times[10] = time;
        return n;
    }

    function _copy(Ctx memory a) internal pure returns (Ctx memory b) {
        b.hash = a.hash;
        b.height = a.height;
        b.bits = a.bits;
        b.epochStart = a.epochStart;
        b.cumWork = a.cumWork;
        for (uint256 i = 0; i < 11; i++) b.times[i] = a.times[i];
    }

    function _retarget(uint32 oldBits, uint256 timespan) internal view returns (uint32) {
        if (timespan < TARGET_TIMESPAN / 4) timespan = TARGET_TIMESPAN / 4;
        if (timespan > TARGET_TIMESPAN * 4) timespan = TARGET_TIMESPAN * 4;
        uint256 t = BtcLib.bitsToTarget(oldBits) * timespan / TARGET_TIMESPAN;
        uint256 limit = BtcLib.bitsToTarget(powLimitBits);
        if (t > limit) t = limit;
        return _toCompact(t);
    }

    function _toCompact(uint256 t) internal pure returns (uint32) {
        uint256 size = 0;
        for (uint256 x = t; x != 0; x >>= 8) size++;
        uint256 compact = size <= 3 ? t << (8 * (3 - size)) : t >> (8 * (size - 3));
        if (compact & 0x00800000 != 0) {
            compact >>= 8;
            size++;
        }
        return uint32(compact | (size << 24));
    }

    function _median(uint32[11] memory a) internal pure returns (uint32) {
        uint32[11] memory s = a;
        for (uint256 i = 1; i < 11; i++) {
            uint32 v = s[i];
            uint256 j = i;
            while (j > 0 && s[j - 1] > v) {
                s[j] = s[j - 1];
                j--;
            }
            s[j] = v;
        }
        return s[5];
    }

    // ---------------------------------------------------------------- ancestry

    function _jumpFor(uint256 parentRun) internal view returns (uint32) {
        Run storage p = runs[parentRun];
        Run storage pj = runs[p.jump];
        Run storage pjj = runs[pj.jump];
        if (parentRun != 0 && p.depth - pj.depth == pj.depth - pjj.depth) return pj.jump;
        return uint32(parentRun);
    }

    /// @notice Is the header at `height` in run `r` an ancestor of (or equal to) the end of run `tip`?
    function isUnder(uint256 r, uint256 height, uint256 tip) public view returns (bool) {
        Run storage t = runs[tip];
        if (height > t.endHeight || height < runs[0].startHeight) return false;
        if (t.startHeight <= height) return tip == r;
        // Find the last run on tip's path whose start is above `height`.
        uint256 x = tip;
        while (runs[runs[x].parent].startHeight > height) {
            uint256 j = runs[x].jump;
            x = runs[j].startHeight > height ? j : runs[x].parent;
        }
        // The path enters runs[x].parent only up to runs[x].attach.
        return runs[x].parent == r && height <= runs[x].attach;
    }

    /// @notice Prove that `header` is the header at `height` in run `r`, and return its hash.
    function headerInRun(uint256 r, uint256 height, bytes memory header, bytes32[] memory branch)
        public
        view
        returns (bytes32 h)
    {
        Run storage run = runs[r];
        if (height < run.startHeight || height > run.endHeight) revert BadRun();
        h = BtcLib.headerHash(header);
        bytes32 cur = h;
        uint256 idx = height - run.startHeight;
        for (uint256 i = 0; i < branch.length; i++) {
            cur = (idx & 1) == 1 ? keccak256(abi.encodePacked(branch[i], cur)) : keccak256(abi.encodePacked(cur, branch[i]));
            idx >>= 1;
        }
        if (idx != 0 || cur != run.root) revert BadRun();
    }

    /// @notice The fields of a run the market needs.
    function runSummary(uint256 r) external view returns (uint32 startHeight, uint32 endHeight, uint32 endTime, address relayer) {
        Run storage x = runs[r];
        return (x.startHeight, x.endHeight, x.endTime, x.relayer);
    }

    function bestHeight() public view returns (uint256) {
        return runs[best].endHeight;
    }

    function runCount() external view returns (uint256) {
        return runs.length;
    }

    /// @dev Keccak Merkle root over a list, padded with zeros to a power of two.
    function _merkle(bytes32[] memory leaves) internal pure returns (bytes32) {
        uint256 n = 1;
        while (n < leaves.length) n <<= 1;
        bytes32[] memory l = new bytes32[](n);
        for (uint256 i = 0; i < leaves.length; i++) l[i] = leaves[i];
        while (n > 1) {
            for (uint256 i = 0; i < n / 2; i++) l[i] = keccak256(abi.encodePacked(l[2 * i], l[2 * i + 1]));
            n /= 2;
        }
        return l[0];
    }
}
