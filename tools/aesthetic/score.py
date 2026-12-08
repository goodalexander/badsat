#!/usr/bin/env python3
"""Score how well the badsat page matches goodalexander.com, from screenshots.

Sends the reference tiles and the page tiles to a vision model from a different
family than the page's author, with a fixed rubric, and writes score.json and
score.md next to the shots.

    OPENROUTER_API_KEY=... python3 tools/aesthetic/score.py RUN_DIR

Model: $BADSAT_JUDGE_MODEL, default openai/gpt-6.2-sol.
"""

from __future__ import annotations

import base64
import json
import os
import sys
import urllib.request
from pathlib import Path

MODEL = os.environ.get("BADSAT_JUDGE_MODEL", "openai/gpt-6.2-sol")

RUBRIC = """You are the design editor of goodalexander.com, a markets broadsheet set "in ink":
cream paper, near-black ink, one red accent, Jost for display and body, IBM Plex Mono for
small uppercase labels, hairline rules and double rules, generous whitespace, no rounded
corners, no shadows, no gradients, no italics.

You are shown REFERENCE screenshots of the live site (home page and an article), then
CANDIDATE screenshots of a new long-form page that must sit on the same site at
goodalexander.com/badsat/. Desktop tiles are 1440 px wide scaled down; phone tiles are 390 px.

Score the CANDIDATE from 0 to 10 on each criterion, strictly. 10 means a reader could not
tell it was made separately; 7 means good but with visible seams; 5 means it looks like a
different site.

1. house_match: palette, type, rules, labels and components match the references.
2. typography: hierarchy, measure, sizes and spacing read well and consistently.
3. diagrams: figures are clear, legible at their size, on-style, and earn their place.
4. layout: rhythm between text and wide figures, alignment, whitespace, section breaks.
5. phone: the phone tiles are as good as desktop; nothing cramped, tiny or overflowing.
6. polish: no defects (overlaps, clipping, orphaned lines, misaligned edges, broken bits).

Then list the most important fixes, most important first. Each fix must name where it is
(tile file name and the element), what is wrong, and the concrete CSS or content change.
Do not suggest new content sections. Do not praise.

Reply with JSON only:
{"scores": {"house_match": n, "typography": n, "diagrams": n, "layout": n, "phone": n, "polish": n},
 "overall": n_0_to_100,
 "verdict": "one sentence",
 "fixes": [{"severity": "high|medium|low", "where": "...", "problem": "...", "fix": "..."}]}
"""


def img_part(p: Path) -> dict:
    b64 = base64.b64encode(p.read_bytes()).decode()
    return {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}


def main() -> int:
    run = Path(sys.argv[1])
    shots = run / "shots"
    m = json.loads((run / "manifest.json").read_text())
    key = os.environ.get("OPENROUTER_API_KEY", "").strip()
    if not key:
        print("set OPENROUTER_API_KEY", file=sys.stderr)
        return 2
    content: list[dict] = [{"type": "text", "text": RUBRIC}]
    refs = [t for t in m["tiles"] if t["page"].startswith("ref-")]
    cand = [t for t in m["tiles"] if t["page"] == "badsat"]
    content.append({"type": "text", "text": "REFERENCE screenshots follow."})
    for t in refs:
        content.append({"type": "text", "text": f"[{t['file']}] {t['page']} {t['viewport']} tile {t['tile']}/{t['of']}"})
        content.append(img_part(shots / t["file"]))
    content.append({"type": "text", "text": "CANDIDATE screenshots follow."})
    for t in cand:
        flag = " (page scrolls sideways!)" if t["horizontal_overflow"] else ""
        content.append({"type": "text", "text": f"[{t['file']}] candidate {t['viewport']} tile {t['tile']}/{t['of']}{flag}"})
        content.append(img_part(shots / t["file"]))
    body = {"model": MODEL, "messages": [{"role": "user", "content": content}],
            "response_format": {"type": "json_object"}, "temperature": 0}
    req = urllib.request.Request("https://openrouter.ai/api/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        resp = json.load(r)
    text = resp["choices"][0]["message"]["content"]
    text = text[text.find("{") : text.rfind("}") + 1]
    res = json.loads(text)
    res["model"] = resp.get("model", MODEL)
    res["usage"] = resp.get("usage")
    (run / "score.json").write_text(json.dumps(res, indent=1))
    lines = [f"# {res['overall']}/100 ({res['model']})", "", res.get("verdict", ""), "",
             " ".join(f"{k} {v}" for k, v in res["scores"].items()), ""]
    for f in res.get("fixes", []):
        lines.append(f"- **{f['severity']}** {f['where']}: {f['problem']} → {f['fix']}")
    (run / "score.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
