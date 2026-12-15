#!/usr/bin/env python3
"""Draws the Windows installer's images (Inno Setup wizard).

  wizard-large-*.bmp  the tall panel on the Welcome and Finished pages:
                      the Papyr icon, name and a line about it, on the
                      indigo of the app icon with faint ruled lines
  wizard-small-*.bmp  the icon at the top right of the other pages

One file per Windows display scale (100% to 250%), at the sizes Inno Setup
asks for, so the installer is sharp on high-DPI screens. Uses the icon
drawing from generate_app_icons.py. Run from the repository root:

    python3 tool/generate_installer_images.py
"""

import os
import sys

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(__file__))
import generate_app_icons as icons  # noqa: E402

OUT = "windows/installer"
# (scale %, large w x h, small w x h) from the Inno Setup documentation.
SIZES = [
    (100, (164, 314), (55, 55)),
    (125, (192, 386), (64, 68)),
    (150, (246, 459), (83, 80)),
    (175, (273, 556), (92, 97)),
    (200, (328, 628), (110, 106)),
    (225, (355, 707), (119, 123)),
    (250, (410, 797), (138, 140)),
]
FONT = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight):
    f = ImageFont.truetype(FONT, max(8, round(size)))
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def tile(px):
    """The macOS-style icon tile (with its soft shadow), px square."""
    return MASTER_TILE.resize((px, px), Image.LANCZOS)


def large(w, h):
    k = w / 164  # 1 at 100%
    img = icons.gradient(max(w, h), icons.ACCENT_TOP, icons.ACCENT_BOTTOM).resize((w, h)).convert("RGBA")

    # Faint ruled lines, like the notebook paper.
    lines = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(lines)
    y = 18 * k
    while y < h:
        d.line([(0, y), (w, y)], fill=(255, 255, 255, 22), width=max(1, round(k)))
        y += 22 * k
    d.line([(22 * k, 0), (22 * k, h)], fill=(255, 190, 200, 40), width=max(1, round(k)))
    img.alpha_composite(lines)

    # The icon, a little above the middle.
    t = tile(round(120 * k))
    img.alpha_composite(t, (round((w - t.width) / 2), round(h * 0.40 - t.height / 2)))

    d = ImageDraw.Draw(img)
    cx = w / 2
    d.text((cx, h * 0.40 + 70 * k), "Papyr", font=font(24 * k, "Semibold"), fill=(255, 255, 255), anchor="mm")
    small = font(10.5 * k, "Regular")
    for i, line in enumerate(["Handwriting, PDFs", "and notes, on your", "own computer."]):
        d.text((cx, h * 0.40 + (96 + i * 14) * k), line, font=small, fill=(222, 224, 250), anchor="mm")
    return img.convert("RGB")


def small(w, h):
    img = Image.new("RGBA", (w, h), (255, 255, 255, 255))
    t = tile(min(w, h))
    img.alpha_composite(t, ((w - t.width) // 2, (h - t.height) // 2))
    return img.convert("RGB")


def main():
    global MASTER_TILE
    MASTER_TILE = icons.mac_tile(1024)
    os.makedirs(OUT, exist_ok=True)
    for scale, (lw, lh), (sw, sh) in SIZES:
        large(lw, lh).save(os.path.join(OUT, f"wizard-large-{scale}.bmp"))
        small(sw, sh).save(os.path.join(OUT, f"wizard-small-{scale}.bmp"))


MASTER_TILE = None

if __name__ == "__main__":
    main()
