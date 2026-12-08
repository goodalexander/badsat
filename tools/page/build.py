#!/usr/bin/env python3
"""Build docs/index.html from index.template.html: inline the diagrams and the 2009 transaction."""

from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

import diagrams  # noqa: E402


def tx_hex() -> str:
    """Block 170 tx 1, split into its fields, with the signature marked."""
    v = dict(l.split(" ", 1) for l in (ROOT / "contracts/vectors/block170.txt").read_text().splitlines())
    t = bytes.fromhex(v["spend170"].strip())
    o = 4 + 1
    prev = t[o : o + 36]
    o += 36
    slen = t[o]
    script = t[o + 1 : o + 1 + slen]
    siglen = script[0]
    sig = script[1 : 1 + siglen]
    rest = t[o + 1 + slen :]
    out = [
        t[:5].hex(),
        f"<b>{prev.hex()}</b>",
        f"{slen:02x}{siglen:02x}",
        f'<span class="sig">{sig.hex()}</span>',
        rest.hex(),
    ]
    assert "".join(x.replace("<b>", "").replace("</b>", "").replace('<span class="sig">', "").replace("</span>", "") for x in out) == t.hex()
    return "".join(out)


def tx_sig() -> str:
    h = tx_hex()
    return h[h.index('<span class="sig">') :].split("</span>")[0] + "</span>"


def tx_sig_short() -> str:
    h = tx_sig().replace('<span class="sig">', "").replace("</span>", "")
    return f'<span class="sig">{h[:8]}\u2026{h[-8:]}</span>'


def main() -> None:
    html = (HERE / "index.template.html").read_text()
    html = html.replace("{{TXHEX}}", tx_hex()).replace("{{TXSIG}}", tx_sig()).replace("{{TXSIGSHORT}}", tx_sig_short())
    for k, svg in diagrams.ALL.items():
        html = html.replace("{{" + k + "}}", svg)
    assert "{{" not in html, "unfilled placeholder"
    (ROOT / "docs/index.html").write_text(html)
    print("wrote docs/index.html", len(html), "bytes")


if __name__ == "__main__":
    main()
