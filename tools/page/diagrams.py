"""SVG diagrams for the badsat page, drawn in the site's ink, paper and red.

Each diagram comes in a wide form (desktop) and a tall form (phones); the page
shows one or the other with a media query. Colours come from CSS classes so the
page's own variables apply.
"""

from __future__ import annotations

INK = "var(--ink)"
INK2 = "var(--ink-2)"
INK3 = "var(--ink-3)"
RULE = "var(--rule)"
RED = "var(--red)"
PAPER = "#fffdf6"


def _svg(w: int, h: int, body: str, cls: str, title: str, key: str) -> str:
    return (
        f'<svg class="{cls}" viewBox="0 0 {w} {h}" role="img" aria-label="{title}" '
        f'xmlns="http://www.w3.org/2000/svg"><title>{title}</title>'
        '<defs>'
        f'<marker id="ah-{key}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{INK}"/></marker>'
        f'<marker id="ar-{key}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{RED}"/></marker>'
        f'<pattern id="hatch-{key}" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="7" height="7" fill="{PAPER}"/><line x1="0" y1="0" x2="0" y2="7" stroke="{RED}" stroke-width="2.2" opacity=".55"/></pattern>'
        '</defs>'
        f"{body}</svg>"
    )


def _t(x, y, s, size=13, cls="t-ink", anchor="start", weight=500, extra=""):
    return f'<text x="{x}" y="{y}" font-size="{size}" class="{cls}" text-anchor="{anchor}" font-weight="{weight}" {extra}>{s}</text>'


# ---------------------------------------------------------------- claim timeline

def timeline_wide() -> str:
    cls = "tl-w"
    W, H = 1000, 330
    x0, x1 = 70, 840
    days = 9

    def X(d):
        return x0 + (x1 - x0) * d / days

    b = []
    # day axis
    b.append(f'<line x1="{x0}" y1="300" x2="{x1}" y2="300" stroke="{INK}" stroke-width="1"/>')
    for d in range(days + 1):
        b.append(f'<line x1="{X(d):.1f}" y1="296" x2="{X(d):.1f}" y2="304" stroke="{INK}"/>')
        b.append(_t(f"{X(d):.1f}", 322, f"DAY {d}", 12.5, "t-3", "middle"))
    # lane labels
    b.append(_t(x0, 46, "A TRUE CLAIM", 13, "t-3", extra='letter-spacing="1.4"'))
    b.append(_t(x0, 176, "A MINER TRIES TO CANCEL IT", 13, "t-red", extra='letter-spacing="1.4"'))
    # claim lane
    b.append(f'<rect x="{X(0):.1f}" y="64" width="{X(7) - X(0):.1f}" height="30" fill="{PAPER}" stroke="{INK}"/>')
    b.append(_t(f"{(X(0) + X(7)) / 2:.1f}", 84, "7-DAY CHALLENGE WINDOW", 13, "t-ink", "middle", extra='letter-spacing="1.2"'))
    b.append(f'<circle cx="{X(0):.1f}" cy="79" r="7" fill="{INK}"/>')
    b.append(_t(f"{X(0):.1f}", 120, "Claim opens:", 14.5, "t-ink"))
    b.append(_t(f"{X(0):.1f}", 137, "signature + block proven", 14.5, "t-2", weight=400))
    # attack lane
    fork, relay, final = 6.96, 7.3, 8.3
    b.append(f'<line x1="{X(fork):.1f}" y1="209" x2="{X(relay):.1f}" y2="209" stroke="{RED}" stroke-width="1.2"/>')
    b.append(f'<rect x="{X(relay):.1f}" y="194" width="{X(final) - X(relay):.1f}" height="30" fill="url(#hatch-{cls})" stroke="{INK}"/>')
    b.append(f'<line x1="{X(fork):.1f}" y1="150" x2="{X(fork):.1f}" y2="236" stroke="{RED}" stroke-width="2"/>')
    b.append(_t(f"{X(fork) - 8:.1f}", 252, "Day 6, 23:00: a heavier", 14.5, "t-red", "end"))
    b.append(_t(f"{X(fork) - 8:.1f}", 269, "private fork is posted", 14.5, "t-red", "end", weight=400))
    b.append(f'<line x1="{X(relay):.1f}" y1="186" x2="{X(relay):.1f}" y2="236" stroke="{INK}" stroke-width="2"/>')
    b.append(_t(f"{X(relay) + 8:.1f}", 252, "Anyone relays the real chain:", 14.5, "t-ink"))
    b.append(_t(f"{X(relay) + 8:.1f}", 269, "the 24-hour clock restarts", 14.5, "t-2", weight=400))
    b.append(f'<path d="M{X(relay):.1f},180 L{X(relay):.1f},174 L{X(final):.1f},174 L{X(final):.1f},180" fill="none" stroke="{INK}"/>')
    b.append(_t(f"{(X(relay) + X(final)) / 2:.1f}", 166, "24 H", 12, "t-ink", "middle", extra='letter-spacing="1"'))
    # final
    b.append(f'<path d="M{X(final):.1f},224 L{X(final):.1f},94" stroke="{INK}" stroke-width="1" stroke-dasharray="3 3" fill="none"/>')
    b.append(f'<circle cx="{X(final):.1f}" cy="79" r="9" fill="{RED}"/>')
    b.append(_t(f"{X(final) + 16:.1f}", 76, "Claim finalises.", 14.5, "t-ink"))
    b.append(_t(f"{X(final) + 16:.1f}", 93, "YES pays.", 14.5, "t-red"))
    b.append(_t(f"{X(final) + 16:.1f}", 110, "24 h after the", 13.5, "t-2", weight=400))
    b.append(_t(f"{X(final) + 16:.1f}", 125, "last chain switch", 13.5, "t-2", weight=400))
    return _svg(W, H, "".join(b), "wide-art", "Timeline: a true claim, a last-minute fork, and the 24-hour hold that defeats it", cls)


def timeline_tall() -> str:
    """Phone version: days 1 to 6 are compressed behind a break so the late events get room."""
    cls = "tl-t"
    W, H = 340, 520
    top = 30

    def Y(d):
        if d <= 1:
            return top + d * 70
        if d <= 6.6:
            return top + 70 + (d - 1) * 8  # compressed
        return top + 70 + 5.6 * 8 + (d - 6.6) * 150

    b = []
    b.append(f'<line x1="40" y1="{Y(0)}" x2="40" y2="{Y(9)}" stroke="{INK}"/>')
    for d in (0, 1, 7, 8, 9):
        b.append(f'<line x1="35" y1="{Y(d):.1f}" x2="45" y2="{Y(d):.1f}" stroke="{INK}"/>')
        b.append(_t(28, f"{Y(d) + 4:.1f}", f"D{d}", 11, "t-3", "end"))
    # break marks between day 1 and day 6
    yb = (Y(1) + Y(6.6)) / 2
    b.append(f'<rect x="30" y="{yb - 9:.1f}" width="60" height="18" fill="{PAPER}"/>')
    for dy in (-5, 5):
        b.append(f'<path d="M30,{yb + dy + 3:.1f} L50,{yb + dy - 3:.1f} L70,{yb + dy + 3:.1f} L90,{yb + dy - 3:.1f}" stroke="{INK3}" fill="none"/>')
    b.append(f'<rect x="56" y="{Y(0):.1f}" width="24" height="{yb - 9 - Y(0):.1f}" fill="{PAPER}" stroke="{INK}"/>')
    b.append(f'<rect x="56" y="{yb + 9:.1f}" width="24" height="{Y(7) - yb - 9:.1f}" fill="{PAPER}" stroke="{INK}"/>')
    b.append(f'<circle cx="68" cy="{Y(0):.1f}" r="7" fill="{INK}"/>')
    b.append(_t(96, f"{Y(0) + 5:.1f}", "Claim opens", 13.5, "t-ink"))
    b.append(_t(96, f"{Y(0) + 23:.1f}", "Signature and block proven.", 13, "t-2", weight=400))
    b.append(_t(96, f"{Y(0) + 41:.1f}", "The 7-day window starts.", 13, "t-2", weight=400))
    fork, relay, final = 6.96, 7.3, 8.3
    b.append(f'<line x1="68" y1="{Y(fork):.1f}" x2="68" y2="{Y(relay):.1f}" stroke="{RED}" stroke-width="1.2"/>')
    b.append(f'<path d="M84,{Y(relay):.1f} h6 V{Y(final):.1f} h-6" fill="none" stroke="{INK}"/>')
    b.append(f'<rect x="56" y="{Y(relay):.1f}" width="24" height="{Y(final) - Y(relay):.1f}" fill="url(#hatch-{cls})" stroke="{INK}"/>')
    b.append(f'<line x1="56" y1="{Y(fork):.1f}" x2="92" y2="{Y(fork):.1f}" stroke="{RED}" stroke-width="2"/>')
    b.append(_t(96, f"{Y(fork) - 22:.1f}", "Day 6, 23:00", 13.5, "t-red"))
    b.append(_t(96, f"{Y(fork) - 4:.1f}", "A private fork is posted.", 13, "t-red", weight=400))
    b.append(_t(96, f"{Y(fork) + 16:.1f}", "Nothing can settle for 24 h.", 13, "t-red", weight=400))
    b.append(f'<line x1="56" y1="{Y(relay):.1f}" x2="92" y2="{Y(relay):.1f}" stroke="{INK}" stroke-width="2"/>')
    b.append(_t(96, f"{Y(relay) + 26:.1f}", "Anyone relays the real chain", 13.5, "t-ink"))
    b.append(_t(96, f"{Y(relay) + 44:.1f}", "in one transaction. The 24-hour", 13, "t-2", weight=400))
    b.append(_t(96, f"{Y(relay) + 62:.1f}", "clock restarts from here.", 13, "t-2", weight=400))
    b.append(f'<circle cx="68" cy="{Y(final):.1f}" r="9" fill="{RED}"/>')
    b.append(_t(96, f"{Y(final) + 5:.1f}", "Claim finalises. YES pays.", 13.5, "t-red"))
    b.append(_t(96, f"{Y(final) + 23:.1f}", "24 h after the last switch.", 13, "t-2", weight=400))
    return _svg(W, H, "".join(b), "tall", "Timeline: a true claim, a last-minute fork, and the 24-hour hold that defeats it", cls)


# ---------------------------------------------------------------- runs and jump pointers

def _jumps(n: int) -> list[int]:
    """Skew-binary jump targets for a linear chain of runs 0..n (run 0 is the checkpoint)."""
    depth = list(range(n + 1))
    jump = [0] * (n + 1)
    for r in range(1, n + 1):
        p = r - 1
        pj = jump[p]
        pjj = jump[pj]
        jump[r] = jump[pj] if p != 0 and depth[p] - depth[pj] == depth[pj] - depth[pjj] else p
    return jump


def runs_wide() -> str:
    cls = "rn-w"
    W, H = 1000, 300
    n = 10
    jump = _jumps(n)
    bw, gap = 66, 22
    x = lambda i: 18 + i * (bw + gap)  # noqa: E731
    y = 150
    b = []
    b.append(_t(18, 26, "JUMP POINTERS (RED): HOW THE CONTRACT SKIPS BACK", 13, "t-red", extra='letter-spacing="1.2"'))
    landed: dict[int, int] = {}
    for r in range(1, n + 1):
        j = jump[r]
        if j != r - 1:
            k = landed.get(j, 0)
            landed[j] = k + 1
            xa, xb = x(r) + bw / 2, x(j) + bw / 2 - 12 + 24 * k
            h = 26 + (r - j) * 11
            b.append(f'<path d="M{xa},{y - 2} C{xa},{y - h - 18} {xb},{y - h - 18} {xb},{y - 4}" fill="none" stroke="{RED}" stroke-width="1.8" marker-end="url(#ar-{cls})"/>')
    for r in range(n + 1):
        fill = INK if r == 0 else PAPER
        b.append(f'<rect x="{x(r)}" y="{y}" width="{bw}" height="40" fill="{fill}" stroke="{INK}"/>')
        b.append(_t(x(r) + bw / 2, y + 25, "START" if r == 0 else f"RUN {r}", 13, "t-ink" if r else "", "middle", extra='' if r else f'fill="{PAPER}"'))
        if r:
            b.append(f'<line x1="{x(r) - 1}" y1="{y + 20}" x2="{x(r - 1) + bw + 2}" y2="{y + 20}" stroke="{INK}" marker-end="url(#ah-{cls})"/>')
    # a fork off run 6, mid-run
    fx = x(7) + 10
    b.append(f'<path d="M{x(6) + bw * 0.6},{y + 40} L{x(6) + bw * 0.6},{y + 90} L{fx},{y + 90}" fill="none" stroke="{INK}" stroke-dasharray="4 3" marker-start="url(#ah-{cls})"/>')
    b.append(f'<rect x="{fx}" y="{y + 72}" width="{bw * 2 + gap}" height="36" fill="{PAPER}" stroke="{INK}" stroke-dasharray="4 3"/>')
    b.append(_t(fx + (bw * 2 + gap) / 2, y + 95, "A FORK", 13, "t-2", "middle"))
    b.append(_t(x(6) + bw * 0.6 - 14, y + 80, "A fork can attach inside a run.", 14, "t-2", "end", weight=400))
    b.append(_t(x(6) + bw * 0.6 - 14, y + 96, "It gets its own pointers too.", 14, "t-2", "end", weight=400))
    b.append(_t(18, H - 8, "BLACK: EACH RUN OF UP TO 2,016 HEADERS POINTS TO ITS PARENT", 12.5, "t-3", extra='letter-spacing="1"'))
    return _svg(W, H, "".join(b), "wide-art", "Header runs with parent pointers and skew-binary jump pointers", cls)


def runs_tall() -> str:
    """Phone version: runs that are only ever parents are collapsed, so every jump endpoint stays."""
    cls = "rn-t"
    n = 10
    jump = _jumps(n)
    ends = sorted({0, n} | {r for r in range(1, n + 1) if jump[r] != r - 1} | {jump[r] for r in range(1, n + 1) if jump[r] != r - 1} | {6})
    # rows: kept runs, with a collapsed marker wherever runs are skipped
    rows = []
    for k, r in enumerate(ends):
        if k and r - ends[k - 1] > 1:
            lo, hi = ends[k - 1] + 1, r - 1
            rows.append(("gap", f"RUNS {lo}\u2013{hi}" if hi > lo else f"RUN {lo}"))
        rows.append(("run", r))
    bh, gh, sp = 32, 24, 12
    W = 370
    x, bw = 118, 96
    ys, yy = {}, 0
    for kind, v in reversed(rows):
        ys[(kind, v)] = yy
        yy += (bh if kind == "run" else gh) + sp
    top = 58
    H = top + yy + 6
    Y = lambda kv: top + ys[kv]  # noqa: E731
    b = []
    landed: dict[int, int] = {}
    for r in range(1, n + 1):
        j = jump[r]
        if j != r - 1:
            k = landed.get(j, 0)
            landed[j] = k + 1
            ya, yb = Y(("run", r)) + bh / 2, Y(("run", j)) + bh / 2 - 8 + 16 * k
            w = 30 + (r - j) * 11
            b.append(f'<path d="M{x + bw + 2},{ya} C{x + bw + w},{ya} {x + bw + w},{yb} {x + bw + 4},{yb}" fill="none" stroke="{RED}" stroke-width="1.8" marker-end="url(#ar-{cls})"/>')
    order = list(reversed(rows))
    for i, (kind, v) in enumerate(order):
        yv = Y((kind, v))
        h = bh if kind == "run" else gh
        if kind == "run":
            fill = INK if v == 0 else PAPER
            b.append(f'<rect x="{x}" y="{yv}" width="{bw}" height="{bh}" fill="{fill}" stroke="{INK}"/>')
            b.append(_t(x + bw / 2, yv + 21, "START" if v == 0 else f"RUN {v}", 14, "t-ink" if v else "", "middle", extra='' if v else f'fill="{PAPER}"'))
        else:
            b.append(f'<rect x="{x + 14}" y="{yv + 2}" width="{bw - 28}" height="{gh - 4}" fill="{PAPER}"/>')
            b.append(_t(x + bw / 2, yv + 16, v, 12, "t-3", "middle"))
        if i + 1 < len(order):
            nxt = Y(order[i + 1])
            b.append(f'<line x1="{x + bw / 2}" y1="{yv + h + 1}" x2="{x + bw / 2}" y2="{nxt - 2}" stroke="{INK}" marker-end="url(#ah-{cls})"/>')
    fy = Y(("run", 6)) + bh / 2
    fb_top, fb_bot = Y(("run", 10)), Y(("run", 7)) + bh
    b.append(f'<path d="M{x - 2},{fy} L{x - 20},{fy} L{x - 20},{(fb_top + fb_bot) / 2} L{x - 30},{(fb_top + fb_bot) / 2}" fill="none" stroke="{INK}" stroke-dasharray="4 3" marker-start="url(#ah-{cls})"/>')
    b.append(f'<rect x="2" y="{fb_top}" width="{x - 34}" height="{fb_bot - fb_top}" fill="{PAPER}" stroke="{INK}" stroke-dasharray="4 3"/>')
    b.append(_t((x - 32) / 2 + 2, (fb_top + fb_bot) / 2 + 5, "A FORK", 13.5, "t-2", "middle"))
    b.append(_t(4, 20, "RED: JUMP POINTERS", 13.5, "t-red", extra='letter-spacing="1"'))
    b.append(_t(4, 40, "BLACK: PARENT POINTERS", 13.5, "t-3", extra='letter-spacing="1"'))
    return _svg(W, H, "".join(b), "tall", "Header runs with parent pointers and skew-binary jump pointers", cls)


ALL = {
    "TIMELINE": timeline_wide() + timeline_tall(),
    "RUNS": runs_wide() + runs_tall(),
}
