#!/usr/bin/env python3
"""Render the asset catalog from brand/source and brand.env: both app icons (AppIcon for the live
app, AppIconBeta for the beta app; each profile's APP_ICON picks one), the logo and the colours.

Run it after changing the logo or a colour, then commit App/Resources/Assets.xcassets.
Needs Pillow (pip install pillow).

  scripts/make-assets.py
"""

import json
import pathlib
import shlex

from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "brand/source/logo-512.png"
CAT = ROOT / "App/Resources/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}
# A bold face for the beta band. macOS ships these; the catalog is rendered on a Mac and committed.
FONTS = ["/System/Library/Fonts/Supplemental/Arial Bold.ttf", "/System/Library/Fonts/Helvetica.ttc"]


def env():
    out = {}
    for line in (ROOT / "brand.env").read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            k, _, v = line.partition("=")
            out[k] = shlex.split(v)[0]
    return out


def write(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2) + "\n")


def logo(size):
    return Image.open(SRC).convert("RGBA").resize((size, size), Image.LANCZOS)


def components(hex_color):
    c = hex_color.lstrip("#")
    return {"red": f"0x{c[0:2]}", "green": f"0x{c[2:4]}", "blue": f"0x{c[4:6]}", "alpha": "1.000"}


def color(name, light, dark=None):
    colors = [{"color": {"color-space": "srgb", "components": components(light)}, "idiom": "universal"}]
    if dark:
        colors.append({"appearances": [{"appearance": "luminosity", "value": "dark"}],
                       "color": {"color-space": "srgb", "components": components(dark)}, "idiom": "universal"})
    write(CAT / f"{name}.colorset/Contents.json", {"colors": colors, "info": INFO})


def hex_rgb(hex_color):
    c = hex_color.lstrip("#")
    return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4))


def bold(size):
    for path in FONTS:
        if pathlib.Path(path).exists():
            return ImageFont.truetype(path, size, index=1 if path.endswith(".ttc") else 0)
    raise SystemExit("make-assets.py: no bold font found (FONTS)")


def app_icon(name, image):
    d = CAT / f"{name}.appiconset"
    d.mkdir(parents=True, exist_ok=True)
    image.convert("RGB").save(d / f"{name}.png", optimize=True)
    write(d / "Contents.json", {"images": [{"filename": f"{name}.png", "idiom": "universal",
                                            "platform": "ios", "size": "1024x1024"}], "info": INFO})


def beta_icon(coral):
    """The beta app's icon: the logo smaller and higher, over a full-width coral band that says
    BETA in white. The band spans the width, so iOS's rounded corners never cut the word, and it
    reads at home-screen size."""
    icon = Image.new("RGBA", (1024, 1024), (255, 255, 255, 255))
    icon.alpha_composite(logo(600), (212, 90))
    band_top = 724
    draw = ImageDraw.Draw(icon)
    draw.rectangle((0, band_top, 1024, 1024), fill=hex_rgb(coral) + (255,))
    font = bold(230)
    left, top, right, bottom = draw.textbbox((0, 0), "BETA", font=font)
    x = (1024 - (right - left)) // 2 - left
    y = band_top + (1024 - band_top - (bottom - top)) // 2 - top
    draw.text((x, y), "BETA", font=font, fill=(255, 255, 255, 255))
    return icon


def main():
    e = env()
    write(CAT / "Contents.json", {"info": INFO})

    # App icon: white square, logo at 78 %, as on the blog's touch icon. iOS rounds the corners.
    icon = Image.new("RGBA", (1024, 1024), (255, 255, 255, 255))
    icon.alpha_composite(logo(800), (112, 112))
    app_icon("AppIcon", icon)
    app_icon("AppIconBeta", beta_icon(e["BRAND_CORAL"]))

    # The logo on the sign-in screen, drawn at 112 pt.
    d = CAT / "Logo.imageset"
    images = []
    for scale in (1, 2, 3):
        name = f"logo@{scale}x.png"
        d.mkdir(parents=True, exist_ok=True)
        logo(112 * scale).save(d / name, optimize=True)
        images.append({"filename": name, "idiom": "universal", "scale": f"{scale}x"})
    write(d / "Contents.json", {"images": images, "info": INFO})

    # Colours: teal dark enough for white text in light mode, light enough for black text in dark mode.
    color("AccentColor", e["BRAND_TEAL_TEXT"], e["BRAND_TEAL_ON_DARK"])
    color("BrandTeal", e["BRAND_TEAL_TEXT"], e["BRAND_TEAL_ON_DARK"])
    color("BrandCoral", e["BRAND_CORAL"], e["BRAND_CORAL_ON_DARK"])
    color("Background", "#FFFFFF", "#111111")
    color("LaunchBackground", "#FFFFFF", "#111111")
    print("make-assets.py: done")


if __name__ == "__main__":
    main()
