#!/usr/bin/env python3
"""Draws the background of the macOS installer window (the .dmg).

A sheet of warm paper, like the app, with an ink arrow from the Papyr icon
to the Applications folder and one line of instruction. Writes 1x and 2x
PNGs and combines them into assets/dmg/background.tiff (Retina-aware), which
tool/ci/dmg_settings.py uses. Run on a Mac from the repository root:

    python3 tool/generate_dmg_background.py

Keep the icon positions here in step with ICONS in tool/ci/dmg_settings.py.
"""

import math
import os
import subprocess

from PIL import Image, ImageDraw, ImageFont

W, H = 660, 420  # window content size in points
APP_AT = (170, 190)  # icon centres (points), same as dmg_settings.py
APPS_AT = (490, 190)

PAPER = (250, 248, 244)
RULE = (234, 232, 244)
MARGIN = (244, 214, 214)
INK = (79, 87, 201)
TEXT = (102, 98, 91)
TITLE = (29, 28, 26)
FONT = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight):
    f = ImageFont.truetype(FONT, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def cubic(p0, p1, p2, p3, steps=240):
    out = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        out.append(
            (
                u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
            )
        )
    return out


def pen(draw, pts, width, color, taper=True):
    """A pen stroke: round joins, thinner at the start like real ink."""
    n = len(pts)
    for i, (x, y) in enumerate(pts):
        w = width * (0.55 + 0.45 * min(1, i / (n * 0.25))) if taper else width
        r = w / 2
        draw.ellipse([x - r, y - r, x + r, y + r], fill=color)


def render(scale):
    s = scale
    img = Image.new("RGB", (W * s, H * s), PAPER)
    d = ImageDraw.Draw(img)

    # Ruled paper, faint, with the margin line: the notebook the app makes.
    y = 46
    while y < H:
        d.line([(0, y * s), (W * s, y * s)], fill=RULE, width=max(1, s))
        y += 30
    d.line([(56 * s, 0), (56 * s, H * s)], fill=MARGIN, width=max(1, s))

    # Title.
    d.text((W * s / 2, 52 * s), "Install Papyr", font=font(22 * s, "Semibold"), fill=TITLE, anchor="mm")

    # Ink arrow between the icons, a little hand-drawn.
    x0, x1 = APP_AT[0] + 86, APPS_AT[0] - 86
    yc = APP_AT[1] - 6
    pts = cubic((x0, yc + 6), (x0 + 50, yc - 22), (x1 - 70, yc + 20), (x1, yc - 2))
    pts = [(x * s, y * s) for x, y in pts]
    pen(d, pts, 5.5 * s, INK)
    # Arrow head along the end direction.
    (ax, ay), (bx, by) = pts[-8], pts[-1]
    ang = math.atan2(by - ay, bx - ax)
    for side in (-1, 1):
        a = ang + math.pi + side * 0.55
        tip = [(bx + math.cos(a) * 18 * s * t, by + math.sin(a) * 18 * s * t) for t in [i / 40 for i in range(41)]]
        pen(d, tip, 5.5 * s, INK, taper=False)

    # Instruction.
    d.text(
        (W * s / 2, 330 * s),
        "Drag Papyr onto the Applications folder",
        font=font(15 * s, "Medium"),
        fill=TEXT,
        anchor="mm",
    )
    d.text(
        (W * s / 2, 356 * s),
        "Then open it from Applications or Launchpad.",
        font=font(13 * s, "Regular"),
        fill=(155, 150, 141),
        anchor="mm",
    )
    return img


def main():
    out = os.path.join(os.getcwd(), "assets/dmg")
    os.makedirs(out, exist_ok=True)
    one, two = os.path.join(out, "background.png"), os.path.join(out, "background@2x.png")
    render(1).save(one, dpi=(72, 72))
    render(2).save(two, dpi=(144, 144))
    subprocess.run(
        ["tiffutil", "-cathidpicheck", one, two, "-out", os.path.join(out, "background.tiff")],
        check=True,
    )


if __name__ == "__main__":
    main()
