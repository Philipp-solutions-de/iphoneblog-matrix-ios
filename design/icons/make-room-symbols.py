"""SF Symbols templates for our own room symbols, made from the web chat's Lucide icons
(design/icons/room-*.svg): their strokes turned into outlines at every weight and scale. Needs
skia-python (pip install skia-python). Writes every symbolset under the asset catalog:

    python design/icons/make-room-symbols.py App/Resources/Assets.xcassets
"""
import os
import sys
import skia

# Lucide's strokes in its 24-unit box (round caps and joins), and the box each drawing spans.
# "O cx cy r" is a circle; the rest is SVG path data.
ICONS = {
    # Lucide "save", a floppy disk: #releases (SF Symbols has no floppy).
    "room.releases": ("save", (3, 21), [
        "M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z",
        "M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7",
        "M7 3v4a1 1 0 0 0 1 1h7",
    ]),
    # Lucide "smile", outlined: #entertainment (the system's face.smiling showed filled in dark
    # mode, #305).
    "room.entertainment": ("smile", (2, 22), [
        "O 12 12 10",
        "M8 14C8 14 9.5 16 12 16C14.5 16 16 14 16 14",
        "M9 9h.01",
        "M15 9h.01",
    ]),
}
CAP = 70.459          # cap height in the template's rows
UNIT = 3.3            # template units per Lucide unit at Small scale: as tall as the SF Symbols beside it
SB = 3.0              # side bearing
# Every weight at every scale drawn as its own glyph (#355). Three weights only (Ultralight,
# Regular, Black, and Regular-M) did not work: outlines made at different stroke widths do not
# share their points, so SF Symbols cannot interpolate between them and drew every weight between
# as Regular, and at Medium scale every weight as Regular-M. The pills' semibold room symbols came
# out at Regular, two thirds of the stroke of the system symbols beside them.
# The stroke widths (template units) are the system's "circle" at 100 pt, measured with NSImage.
WEIGHTS = ["Ultralight", "Thin", "Light", "Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"]
STROKES = {
    "S": [2.2, 3.4, 5.8, 7.5, 8.7, 9.7, 10.9, 12.6, 14.2],
    "M": [2.4, 3.7, 6.3, 8.3, 9.9, 11.2, 12.9, 15.2, 17.4],
    "L": [2.4, 3.9, 6.9, 9.1, 11.1, 12.8, 14.8, 17.9, 20.2],
}
# Template units per Lucide unit at each scale (Small is 0.783 of Medium, Large 1.28 of Medium)
# and each row's baseline in the template.
UNITS = {"S": UNIT, "M": UNIT / 0.783, "L": UNIT / 0.783 * 1.28}
BASES = {"S": 696.0, "M": 1126.0, "L": 1556.0}
cols = {w: 300.0 + 300.0 * i for i, w in enumerate(WEIGHTS)}


def parse(d):
    """The few SVG path commands these icons use (M l a h v H V C z), or "O cx cy r", as a skia
    path."""
    import re
    path, x, y = skia.Path(), 0.0, 0.0
    if d.startswith("O "):
        cx, cy, r = (float(v) for v in d[2:].split())
        path.addCircle(cx, cy, r)
        return path
    toks = re.findall(r"[MmLlHhVvAaCcZz]|-?(?:\d+\.?\d*|\.\d+)", d)
    i, cmd = 0, None
    def num():
        nonlocal i
        i += 1
        return float(toks[i - 1])
    while i < len(toks):
        if toks[i].isalpha():
            cmd = toks[i]; i += 1
        if cmd in "Mm":
            dx, dy = num(), num()
            x, y = (x + dx, y + dy) if cmd == "m" else (dx, dy)
            path.moveTo(x, y); cmd = "l" if cmd == "m" else "L"
        elif cmd in "Ll":
            dx, dy = num(), num()
            x, y = (x + dx, y + dy) if cmd == "l" else (dx, dy)
            path.lineTo(x, y)
        elif cmd in "Hh":
            v = num(); x = x + v if cmd == "h" else v; path.lineTo(x, y)
        elif cmd in "Vv":
            v = num(); y = y + v if cmd == "v" else v; path.lineTo(x, y)
        elif cmd in "Aa":
            rx, ry, rot, large, sweep, ex, ey = (num() for _ in range(7))
            if cmd == "A":
                ex, ey = ex - x, ey - y
            path.rArcTo(rx, ry, rot, skia.Path.ArcSize.kLarge_ArcSize if large else skia.Path.ArcSize.kSmall_ArcSize,
                        skia.PathDirection.kCW if sweep else skia.PathDirection.kCCW, ex, ey)
            x, y = x + ex, y + ey
        elif cmd == "C":
            x1, y1, x2, y2, x, y = (num() for _ in range(6))
            path.cubicTo(x1, y1, x2, y2, x, y)
        elif cmd in "Zz":
            path.close()
    return path


def svg(path):
    """Path data for a skia path, conics as quadratic curves."""
    out = []
    f = lambda pt: f"{pt.x():.3f} {pt.y():.3f}"
    it = skia.Path.Iter(path, False)
    while True:
        verb, pts = it.next()
        if verb == skia.Path.Verb.kDone_Verb:
            break
        if verb == skia.Path.Verb.kMove_Verb:
            out.append("M" + f(pts[0]))
        elif verb == skia.Path.Verb.kLine_Verb:
            out.append("L" + f(pts[1]))
        elif verb == skia.Path.Verb.kQuad_Verb:
            out.append("Q" + f(pts[1]) + " " + f(pts[2]))
        elif verb == skia.Path.Verb.kCubic_Verb:
            out.append("C" + f(pts[1]) + " " + f(pts[2]) + " " + f(pts[3]))
        elif verb == skia.Path.Verb.kConic_Verb:
            q = skia.Path.ConvertConicToQuads(pts[0], pts[1], pts[2], it.conicWeight(), 2)
            for k in range(1, len(q), 2):
                out.append("Q" + f(q[k]) + " " + f(q[k + 1]))
        elif verb == skia.Path.Verb.kClose_Verb:
            out.append("Z")
    return "".join(out)


def glyph(strokes, box, t, unit=UNIT):
    """The outlined glyph for stroke width t (template units): path data and advance width."""
    out = skia.Path()
    for d in strokes:
        src = parse(d)
        paint = skia.Paint(Style=skia.Paint.kStroke_Style, StrokeWidth=t / unit,
                           StrokeCap=skia.Paint.kRound_Cap, StrokeJoin=skia.Paint.kRound_Join)
        filled = skia.Path()
        paint.getFillPath(src, filled)
        out = skia.Op(out, filled, skia.PathOp.kUnion_PathOp)
    # The union comes out even-odd; SF Symbols fills nonzero, which filled in the floppy's holes
    # from Regular up once those weights had their own glyphs. Turn the holes around.
    out = skia.AsWinding(out)
    # The drawing spans box (Lucide units): its left edge at the side bearing, centred on the cap.
    lo, hi = box
    half = t / unit / 2
    m = skia.Matrix()
    m.setScaleTranslate(unit, unit, SB - (lo - half) * unit, -CAP / 2 - 12 * unit)
    out.transform(m)
    return svg(out), (hi - lo + 2 * half) * unit + 2 * SB


def template(name, lucide, box, strokes):
    out = ['<?xml version="1.0" encoding="UTF-8"?>',
           '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">',
           '<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">',
           f'<!--glyph: "{name}", point size: 100.0, template writer version: "138.0.0"-->',
           f'<!--Derived from Lucide "{lucide}" (ISC, Lucide Contributors; Feather portions MIT, Cole Bemis).-->',
           ' <g id="Notes"><text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 322)">Small</text></g>',
           ' <g id="Guides">']
    for row, base in BASES.items():
        out.append(f'  <line id="Baseline-{row}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{base}" y2="{base}"/>')
        out.append(f'  <line id="Capline-{row}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{base-CAP:.3f}" y2="{base-CAP:.3f}"/>')
    syms = []
    for row, base in BASES.items():
        for w, t in zip(WEIGHTS, STROKES[row]):
            d, width = glyph(strokes, box, t, UNITS[row])
            x = cols[w]
            out.append(f'  <line id="left-margin-{w}-{row}" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x}" x2="{x}" y1="{base-95.215:.3f}" y2="{base+24.121:.3f}"/>')
            out.append(f'  <line id="right-margin-{w}-{row}" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x+width:.3f}" x2="{x+width:.3f}" y1="{base-95.215:.3f}" y2="{base+24.121:.3f}"/>')
            syms.append(f'  <g id="{w}-{row}" transform="matrix(1 0 0 1 {x} {base})">\n   <path d="{d}"/>\n  </g>')
    out.append(' </g>')
    out.append(' <g id="Symbols">')
    out += syms
    out.append(' </g>')
    out.append('</svg>')
    return "\n".join(out) + "\n"


CONTENTS = """{
  "info" : {
    "author" : "xcode",
    "version" : 1
  },
  "symbols" : [
    {
      "filename" : "%s.svg",
      "idiom" : "universal"
    }
  ]
}
"""

for name, (lucide, box, strokes) in ICONS.items():
    folder = os.path.join(sys.argv[1], name + ".symbolset")
    os.makedirs(folder, exist_ok=True)
    open(os.path.join(folder, name + ".svg"), "w").write(template(name, lucide, box, strokes))
    open(os.path.join(folder, "Contents.json"), "w").write(CONTENTS % name)
