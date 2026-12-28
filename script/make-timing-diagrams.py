#!/usr/bin/env python3
"""Draws the timing diagrams in the README: python3 script/make-timing-diagrams.py"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "docs" / "images"
ZERO, PER_SECOND = 170, 200
READY, SHOWN = 0.3, 0.4  # seconds after the key is released

THEMES = {
    "light": dict(text="#1f2328", muted="#59636e", line="#878787", teal="#0F6E56", wave="#1D9E75",
                  tealbox="#D5F2E8", tealtext="#085041", purple="#534AB7", purplebox="#E6E4FC",
                  purpletext="#3C3489", check="#FAE1D8", checktext="#8A3415", shade="0.10"),
    "dark": dict(text="#f0f6fc", muted="#9da7b1", line="#7d8590", teal="#0F6E56", wave="#3CC79A",
                 tealbox="#0B4A3B", tealtext="#BDF0DE", purple="#A9A2F5", purplebox="#37307D",
                 purpletext="#E0DDFD", check="#6B2A14", checktext="#FBD3C4", shade="0.16"),
}
EXAMPLES = {
    "short": dict(title="One sentence", haiku=(0.8, 0.9), sonnet=(1.1, 1.2), talk=113),
    "long": dict(title="A full paragraph", haiku=(1.3, 1.4), sonnet=(2.0, 2.1), talk=50),
}
HEIGHTS = [16, 24, 32, 14, 26, 10, 30, 18]


def x(seconds):
    return round(ZERO + seconds * PER_SECOND)


def wave(start, end, colour):
    bars = "".join(f"M{px} {108 - HEIGHTS[i % 8] // 2}v{HEIGHTS[i % 8]}"
                   for i, px in enumerate(range(start, end, 7)))
    return f'<path d="{bars}" fill="none" stroke="{colour}" stroke-width="3" stroke-linecap="round"/>'


def draw(example, c):
    def text(px, py, words, size=12, colour=c["muted"], anchor="start", weight=400):
        return (f'<text x="{px}" y="{py}" font-size="{size}" fill="{colour}" '
                f'text-anchor="{anchor}" font-weight="{weight}">{words}</text>')

    def box(px, py, w, h, fill, words, colour):
        return (f'<rect x="{px}" y="{py}" width="{w}" height="{h}" rx="3" fill="{fill}"/>'
                + text(px + w / 2, py + h / 2 + 4, words, colour=colour, anchor="middle"))

    def dotted(x1, x2, py, colour):
        return f'<path d="M{x1} {py}H{x2}" stroke="{colour}" stroke-dasharray="2 4"/>'

    now = x(SHOWN)
    summary = (f'{example["title"]}: your words appear 0.4 seconds after you let go. The cleaned-up '
               f'text replaces them at {example["haiku"][1]} seconds with Haiku, or '
               f'{example["sonnet"][1]} seconds with Sonnet.')
    p = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 384" role="img" '
         f'font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif">',
         f'<title>{summary}</title>',
         f'<rect x="{ZERO}" y="78" width="{PER_SECOND}" height="242" fill="#1D9E75" fill-opacity="{c["shade"]}"/>',
         f'<rect x="{now - 126}" y="2" width="252" height="36" rx="4" fill="{c["teal"]}"/>',
         text(now - 112, 28, "0.4 s", 22, "#fff", weight=600),
         text(now - 46, 27, "Your words appear", 17, "#fff", weight=600),
         f'<path d="M{now} 38V164" stroke="{c["wave"]}" stroke-width="2"/>',
         f'<path d="M{ZERO} 78H660" stroke="{c["line"]}"/>']
    for s, label in ((0, "Let go: 0 s"), (0.5, "0.5 s"), (1, "1 s"), (1.5, "1.5 s"), (2, "2 s")):
        p.append(f'<path d="M{x(s)} 72v12" stroke="{c["line"]}"/>')
        p.append(text(x(s) + (6 if s == 0.5 else 0), 64, label, anchor="middle"))
    p += [text(8, 112, "You"), wave(example["talk"], 168, c["wave"]), wave(262, 308, c["line"]),
          text(382, 112, "Already free to talk again"),
          text(8, 153, "Your words", 14, c["text"], weight=600),
          box(ZERO, 134, now - ZERO - 1, 28, c["tealbox"], "As spoken", c["tealtext"])]
    for name, why, key, top in (("🌐 Haiku", "for speed", "haiku", 200),
                                ("⌘ Sonnet", "for quality", "sonnet", 264)):
        done, swapped = example[key]
        p += [text(8, top + 13, name, 14, c["text"], weight=600), text(8, top + 30, why),
              dotted(88, 660, top + 13, c["purple"]),
              box(x(READY), top, x(done) - x(READY), 26, c["purplebox"], "Clean up + style", c["purpletext"]),
              box(x(done), top, x(swapped) - x(done), 26, c["check"], "✓", c["checktext"]),
              f'<path d="M{x(swapped)} {top - 6}v36" stroke="{c["purple"]}" stroke-width="3"/>',
              text(x(swapped), top - 12, f"Cleaned up at {swapped} s", 14, c["text"], "middle", 600)]
    p += [text(x(0.5), 312, "Under 1 second", 14, c["text"], "middle", 600),
          dotted(88, 112, 342, c["line"]), text(120, 346, "Always running"),
          box(232, 333, 18, 18, c["check"], "✓", c["checktext"]),
          text(258, 346, "Checked, then swapped in for your words"),
          text(88, 372, "Styles include Concise, Professional and Developer prompt", 13, c["text"], weight=600), "</svg>"]
    return "\n".join(p) + "\n"


OUT.mkdir(parents=True, exist_ok=True)
for name, example in EXAMPLES.items():
    for theme, colours in THEMES.items():
        (OUT / f"timing-{name}-{theme}.svg").write_text(draw(example, colours), encoding="utf-8")
