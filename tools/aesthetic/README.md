# Aesthetic check

Does the badsat page look like the rest of goodalexander.com? This screenshots it beside the live site and has a vision model score the match.

```sh
python3 -m venv --system-site-packages .venv && .venv/bin/pip install pillow playwright
.venv/bin/python tools/aesthetic/serve.py &                 # preview at /badsat/, site assets from the live site
.venv/bin/python tools/aesthetic/shoot.py                   # writes tools/aesthetic/runs/<stamp>/
OPENROUTER_API_KEY=... .venv/bin/python tools/aesthetic/score.py tools/aesthetic/runs/<stamp>
```

- **`serve.py`** serves `docs/` at `/badsat/` and proxies every other path to goodalexander.com, so the preview uses the site's real stylesheet, fonts and scripts.
- **`shoot.py`** takes full-page screenshots at 1440 px (desktop) and 390 px (phone), cuts them into two-screen tiles, and flags sideways scrolling. It also shoots the first two tiles of the home page and an article as references. `--page URL` shoots the live page instead.
- **`score.py`** sends references and tiles to a vision model (default `openai/gpt-6.2-sol`, set `BADSAT_JUDGE_MODEL` to change; it should be a different model family from whoever wrote the page). The model scores six criteria out of 10 (house match, typography, diagrams, layout, phone, polish), gives an overall score out of 100, and lists fixes with the tile and element they apply to. Writes `score.json` and `score.md`.

One scoring run costs about $0.09.

## History

| Run | Score | Main changes before it |
|---|---|---|
| r4 | 77 | First scored version (wide figures were off-screen in r1, fixed) |
| r6 | 75 | Code reflowed, phone contents collapsed, exhibit numbering unified |
| r7 | 75 | Timeline split at the chain switch, phone tables as cards |
| r8 | 83 | Article masthead, signature excerpt with raw transaction behind a disclosure, link cues |
| r9 | 82 | Larger diagram text, compressed phone diagrams |
| r10 | 85 | Separate arrow landings in the pointer diagram |
| r11 | 82 | Figures aligned to the masthead, tighter phone panels, bracketed 24-hour hold |
| r13 | 82 | New section: the business model, against Polymarket and Kalshi |

The model's scores move by about three points between runs of the same page, so treat changes smaller than that as noise.
