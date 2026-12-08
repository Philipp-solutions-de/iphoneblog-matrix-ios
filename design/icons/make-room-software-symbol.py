"""SF Symbols variable template: Feather's "instagram" rounded square, inner parts removed."""
import sys
K = 0.5522847498

def rrect(x0, y0, x1, y1, r, cw=True):
    # y grows downward in SVG; returns a closed path of 4 lines + 4 cubic corners
    pts = []
    c = r * K
    # start top edge left after corner, go clockwise
    d = [f"M{x0+r:.3f} {y0:.3f}",
         f"L{x1-r:.3f} {y0:.3f}",
         f"C{x1-r+c:.3f} {y0:.3f} {x1:.3f} {y0+r-c:.3f} {x1:.3f} {y0+r:.3f}",
         f"L{x1:.3f} {y1-r:.3f}",
         f"C{x1:.3f} {y1-r+c:.3f} {x1-r+c:.3f} {y1:.3f} {x1-r:.3f} {y1:.3f}",
         f"L{x0+r:.3f} {y1:.3f}",
         f"C{x0+r-c:.3f} {y1:.3f} {x0:.3f} {y1-r+c:.3f} {x0:.3f} {y1-r:.3f}",
         f"L{x0:.3f} {y0+r:.3f}",
         f"C{x0:.3f} {y0+r-c:.3f} {x0+r-c:.3f} {y0:.3f} {x0+r:.3f} {y0:.3f}", "Z"]
    if cw:
        return "".join(d)
    # counter-clockwise: same shape traversed backwards
    d = [f"M{x0+r:.3f} {y0:.3f}",
         f"C{x0+r-c:.3f} {y0:.3f} {x0:.3f} {y0+r-c:.3f} {x0:.3f} {y0+r:.3f}",
         f"L{x0:.3f} {y1-r:.3f}",
         f"C{x0:.3f} {y1-r+c:.3f} {x0+r-c:.3f} {y1:.3f} {x0+r:.3f} {y1:.3f}",
         f"L{x1-r:.3f} {y1:.3f}",
         f"C{x1-r+c:.3f} {y1:.3f} {x1:.3f} {y1-r+c:.3f} {x1:.3f} {y1-r:.3f}",
         f"L{x1:.3f} {y0+r:.3f}",
         f"C{x1:.3f} {y0+r-c:.3f} {x1-r+c:.3f} {y0:.3f} {x1-r:.3f} {y0:.3f}", "Z"]
    return "".join(d)

CAP = 70.459          # cap height in the template's rows
SIDE = 55.0           # stroke centreline, Small scale (Feather: 20 of 24)
RAD = SIDE * 0.25     # Feather: rx 5 on 20
SB = 3.0              # side bearing
weights = {"Ultralight": 1.8, "Regular": 6.0, "Black": 11.5}
cols = {"Ultralight": 559.0, "Regular": 1391.5, "Black": 2224.0}
BASE_S = 696.0

def glyph(t, side=SIDE):
    rad = side * 0.25
    o = side + t
    # in glyph coords: x from SB, y above baseline negative (SVG), centred on cap/2
    cy = -CAP / 2
    x0, x1 = SB, SB + o
    y0, y1 = cy - o / 2, cy + o / 2
    outer = rrect(x0, y0, x1, y1, rad + t / 2, True)
    inner = rrect(x0 + t, y0 + t, x1 - t, y1 - t, rad - t / 2, False)
    return outer + inner, o + 2 * SB

out = ['<?xml version="1.0" encoding="UTF-8"?>',
       '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">',
       '<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">',
       '<!--glyph: "room.software", point size: 100.0, template writer version: "138.0.0"-->',
       '<!--Derived from Feather icons "instagram" (MIT, Cole Bemis): only the rounded square.-->',
       ' <g id="Notes"><text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 322)">Small</text></g>',
       ' <g id="Guides">']
for row, base in (("S", 696.0), ("M", 1126.0), ("L", 1556.0)):
    out.append(f'  <line id="Baseline-{row}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{base}" y2="{base}"/>')
    out.append(f'  <line id="Capline-{row}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{base-CAP:.3f}" y2="{base-CAP:.3f}"/>')
syms = []
for w, t in weights.items():
    d, width = glyph(t)
    x = cols[w]
    out.append(f'  <line id="left-margin-{w}-S" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x}" x2="{x}" y1="600.785" y2="720.121"/>')
    out.append(f'  <line id="right-margin-{w}-S" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x+width:.3f}" x2="{x+width:.3f}" y1="600.785" y2="720.121"/>')
    syms.append(f'  <g id="{w}-S" transform="matrix(1 0 0 1 {x} {BASE_S})">\n   <path d="{d}"/>\n  </g>')
# Regular-M, which Xcode requires: the Small glyph at Medium scale (Small is 0.783 of Medium).
d, width = glyph(7.0, SIDE / 0.783)
x = cols["Regular"]
out.append(f'  <line id="left-margin-Regular-M" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x}" x2="{x}" y1="1030.79" y2="1150.12"/>')
out.append(f'  <line id="right-margin-Regular-M" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{x+width:.3f}" x2="{x+width:.3f}" y1="1030.79" y2="1150.12"/>')
syms.append(f'  <g id="Regular-M" transform="matrix(1 0 0 1 {x} 1126)">\n   <path d="{d}"/>\n  </g>')
out.append(' </g>')
out.append(' <g id="Symbols">')
out += syms
out.append(' </g>')
out.append('</svg>')
open(sys.argv[1], "w").write("\n".join(out) + "\n")
