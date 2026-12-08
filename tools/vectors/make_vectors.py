#!/usr/bin/env python3
"""Rebuild contracts/vectors/bin/* from the mainnet text vectors.

Mainnet runs are cut from real headers. The test-network ("regtest") chains are
mined here at the minimum difficulty, deterministically, so the output is
byte-identical on every run. Run with --check to compare against the files in
the repository instead of writing them.
"""

from __future__ import annotations

import hashlib
import json
import struct
import sys
from pathlib import Path

VEC = Path(__file__).resolve().parents[2] / "contracts" / "vectors"
BIN = VEC / "bin"

BITS = 0x207FFFFF  # regtest minimum difficulty
TARGET = (BITS & 0x7FFFFF) << (8 * ((BITS >> 24) - 3))
T0 = 1_700_000_000
COINBASE = b"synthetic coinbase for tests, not 64 bytes long......"


def sha256d(b: bytes) -> bytes:
    return hashlib.sha256(hashlib.sha256(b).digest()).digest()


def header(prev: bytes, merkle: bytes, time: int, nonce: int) -> bytes:
    return struct.pack("<I", 1) + prev + merkle + struct.pack("<III", time, BITS, nonce)


def ok(h: bytes) -> bool:
    return int.from_bytes(sha256d(h)[::-1], "big") <= TARGET


def mine(prev: bytes, merkle: bytes, time: int) -> bytes:
    n = 0
    while not ok(h := header(prev, merkle, time, n)):
        n += 1
    return h


def chain(prev: bytes, start_time: int, n: int, merkle_of) -> list[bytes]:
    out = []
    for i in range(n):
        h = mine(prev, merkle_of(i), start_time + i)
        out.append(h)
        prev = sha256d(h)
    return out


def build() -> dict[str, bytes]:
    files: dict[str, bytes] = {}

    # ---- mainnet: checkpoint at 30,240, then two full runs across the retarget at 32,256
    H = {}
    for line in (VEC / "headers.txt").read_text().splitlines():
        h, x = line.split()
        H[int(h)] = bytes.fromhex(x)
    files["main_a.bin"] = b"".join(H[i] for i in range(30241, 32257))
    files["main_b.bin"] = b"".join(H[i] for i in range(32257, 34273))

    def t(h):
        return struct.unpack("<I", h[68:72])[0]

    def bits(h):
        return struct.unpack("<I", h[72:76])[0]

    cp = {
        "hash": "0x" + sha256d(H[30240]).hex(),
        "height": 30240,
        "bits": bits(H[30240]),
        "epochStart": t(H[30240]),
        "times": [t(H[i]) for i in range(30230, 30241)],
        "tip_time": t(H[34272]),
        "bits32256": bits(H[32256]),
    }
    files["main_cp.json"] = json.dumps(cp).encode()

    # ---- regtest: chain A with the real block-170 spend in height 5, forks B and C, a long chain L
    v = dict(line.split(" ", 1) for line in (VEC / "block170.txt").read_text().splitlines())
    spend = bytes.fromhex(v["spend170"].strip())
    spend_root = sha256d(sha256d(COINBASE) + sha256d(spend))
    g = mine(b"\0" * 32, b"\x11" * 32, T0)

    def tagged(tag):
        return lambda i: hashlib.sha256(tag + bytes([i])).digest()

    A = chain(sha256d(g), T0 + 1, 30, lambda i: spend_root if i == 4 else tagged(b"A")(i))  # heights 1..30
    B = chain(sha256d(A[9]), T0 + 100, 25, tagged(b"B"))  # forks after height 10
    C = chain(sha256d(A[3]), T0 + 500, 30, tagged(b"C"))  # forks after height 4: excludes the spend
    L = chain(sha256d(A[-1]), T0 + 200, 400, lambda i: hashlib.sha256(b"L" + i.to_bytes(2, "little")).digest())

    bad = header(sha256d(A[-1]), b"\x22" * 32, T0 + 40, 0)
    n = 0
    while ok(bad := header(sha256d(A[-1]), b"\x22" * 32, T0 + 40, n)):
        n += 1

    # a full 2,016-header run after A, and a fork from inside it near its end (worst-case replay)
    F = chain(sha256d(A[-1]), T0 + 1000, 2016, lambda i: hashlib.sha256(b"F" + i.to_bytes(2, "little")).digest())
    G = chain(sha256d(F[1999]), T0 + 5000, 30, tagged(b"G"))
    files["reg_full.bin"] = b"".join(F)
    files["reg_fullfork.bin"] = b"".join(G)
    files["reg_a.bin"] = b"".join(A)
    files["reg_b.bin"] = b"".join(B)
    files["reg_c.bin"] = b"".join(C)
    files["reg_long.bin"] = b"".join(L)
    files["reg_badpow.bin"] = bad
    files["reg_oldtime.bin"] = mine(sha256d(A[-1]), b"\x33" * 32, T0 + 5)  # below the median of the last 11
    reg = {
        "hash": "0x" + sha256d(g).hex(),
        "height": 0,
        "bits": BITS,
        "epochStart": T0,
        "times": [T0 - 10 + i for i in range(11)],
        "cb": "0x" + COINBASE.hex(),
        "spendHeight": 5,
    }
    files["reg_cp.json"] = json.dumps(reg).encode()
    return files


def main() -> int:
    files = build()
    if "--check" in sys.argv:
        bad = [k for k, b in files.items() if (BIN / k).read_bytes() != b]
        for k in files:
            print(("DIFFERS " if k in bad else "same    ") + k)
        return 1 if bad else 0
    BIN.mkdir(parents=True, exist_ok=True)
    for k, b in files.items():
        (BIN / k).write_bytes(b)
    print(f"wrote {len(files)} files to {BIN}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
