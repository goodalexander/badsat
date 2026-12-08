#!/usr/bin/env python3
"""Screenshot the badsat page and reference pages from goodalexander.com.

Desktop (1440 wide) and phone (390 wide), full page, cut into tiles a vision
model can read. Writes tools/aesthetic/runs/<stamp>/shots/ and a manifest.

    python3 tools/aesthetic/shoot.py [--page URL] [--out DIR]

By default the page is the local preview (start tools/aesthetic/serve.py first).
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import time
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
REFS = {
    "home": "https://goodalexander.com/",
    "article": "https://goodalexander.com/commentary/war-trade-deep-dive-crypto-update/",
}
VIEWPORTS = {"desktop": (1440, 900), "phone": (390, 844)}
TILE_H = {"desktop": 1800, "phone": 1690}  # two screens per tile
REF_TILES = 2  # reference pages: the first two tiles are enough to show the house style


def _chrome() -> str | None:
    """Playwright's default browser, or a full Chromium it installed earlier, or $CHROME."""
    if os.environ.get("CHROME"):
        return os.environ["CHROME"]
    found = sorted(glob.glob(os.path.expanduser("~/.cache/ms-playwright/chromium-*/chrome-linux*/chrome")))
    return found[-1] if found else None


def shoot(page_url: str, out: Path, name: str, max_tiles: int | None) -> list[dict]:
    rows = []
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path=_chrome())
        for vp, (w, h) in VIEWPORTS.items():
            ctx = b.new_context(viewport={"width": w, "height": h}, device_scale_factor=1)
            pg = ctx.new_page()
            pg.goto(page_url, wait_until="networkidle", timeout=60_000)
            pg.evaluate("document.fonts.ready")
            pg.wait_for_timeout(600)
            full = out / f"{name}-{vp}-full.png"
            pg.screenshot(path=str(full), full_page=True)
            overflow = pg.evaluate("document.documentElement.scrollWidth > document.documentElement.clientWidth")
            ctx.close()
            img = Image.open(full)
            th = TILE_H[vp]
            n = (img.height + th - 1) // th
            if max_tiles:
                n = min(n, max_tiles)
            for i in range(n):
                tile = img.crop((0, i * th, img.width, min(img.height, (i + 1) * th)))
                if vp == "desktop":
                    tile = tile.resize((1100, round(tile.height * 1100 / img.width)))
                f = out / f"{name}-{vp}-{i + 1:02d}.png"
                tile.save(f, optimize=True)
                rows.append({"page": name, "viewport": vp, "tile": i + 1, "of": n, "file": f.name,
                             "full_height": img.height, "horizontal_overflow": overflow})
        b.close()
    return rows


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--page", default="http://127.0.0.1:8955/badsat/")
    ap.add_argument("--out", default=str(HERE / "runs" / time.strftime("%Y%m%d-%H%M%S")))
    a = ap.parse_args()
    out = Path(a.out) / "shots"
    out.mkdir(parents=True, exist_ok=True)
    rows = shoot(a.page, out, "badsat", None)
    for k, u in REFS.items():
        rows += shoot(u, out, f"ref-{k}", REF_TILES)
    (out.parent / "manifest.json").write_text(json.dumps({"page": a.page, "refs": REFS, "tiles": rows}, indent=1))
    print(out.parent)


if __name__ == "__main__":
    main()
