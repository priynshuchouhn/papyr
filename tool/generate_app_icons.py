#!/usr/bin/env python3
"""Draws the Papyr app icon and writes every size the platforms need.

The icon is the in-app mark (lib/shared/widgets/papyr_logo.dart) made
richer: a sheet of ruled paper with a folded corner and one ink stroke,
on the indigo accent.

  macOS   macos/Runner/Assets.xcassets/AppIcon.appiconset  (rounded tile with shadow, transparent margin)
  iPad    ios/Runner/Assets.xcassets/AppIcon.appiconset    (full-bleed square, no alpha: iOS masks it)
  Windows windows/runner/resources/app_icon.ico           (rounded tile, 16-256 px)

Run from the repository root (needs Pillow):

    python3 tool/generate_app_icons.py
"""

import json
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 4096  # master size; everything is drawn at 4x and scaled down
ACCENT_TOP = (112, 120, 228)
ACCENT_BOTTOM = (58, 64, 170)
PAPER = (251, 249, 245)
PAPER_SHADE = (226, 222, 214)
RULE = (214, 217, 240)
MARGIN_RULE = (240, 190, 190)
INK = (63, 70, 190)


def gradient(size, top, bottom):
    g = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        g.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return g.resize((size, size), Image.BICUBIC)


def squircle_mask(size, inset, n=5.0):
    """Superellipse tile like Apple's icon grid (824/1024 of the canvas)."""
    m = Image.new("L", (size, size), 0)
    px = m.load()
    half = (size - 2 * inset) / 2
    c = size / 2
    for y in range(size):
        dy = abs((y + 0.5 - c) / half)
        if dy >= 1:
            continue
        w = half * (1 - dy**n) ** (1 / n)
        x0, x1 = int(round(c - w)), int(round(c + w))
        for x in range(max(x0, 0), min(x1, size)):
            px[x, y] = 255
    return m


def cubic(p0, p1, p2, p3, steps=200):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        pts.append(
            (
                u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
            )
        )
    return pts


def stroke(draw, pts, width, color):
    r = width / 2
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        draw.line([(x0, y0), (x1, y1)], fill=color, width=int(width))
    for x, y in pts[:: max(1, len(pts) // 400)] + [pts[-1]]:
        draw.ellipse([x - r, y - r, x + r, y + r], fill=color)


def artwork(size):
    """The tile's content, edge to edge, on a square canvas."""
    img = gradient(size, ACCENT_TOP, ACCENT_BOTTOM).convert("RGBA")
    s = size
    # Sheet geometry (relative to the tile).
    left, top, right, bottom = 0.25 * s, 0.17 * s, 0.75 * s, 0.83 * s
    fold = 0.15 * s
    sheet = [(left, top), (right - fold, top), (right, top + fold), (right, bottom), (left, bottom)]

    # Soft shadow under the sheet.
    shadow = Image.new("L", (s, s), 0)
    ImageDraw.Draw(shadow).polygon([(x, y + 0.022 * s) for x, y in sheet], fill=110)
    shadow = shadow.filter(ImageFilter.GaussianBlur(0.03 * s))
    img.paste((20, 22, 70, 255), (0, 0), shadow)

    paper = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(paper)
    d.polygon(sheet, fill=PAPER + (255,))
    # Ruled lines and the margin line, clipped to the sheet.
    rules = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rules)
    y = top + 0.13 * s
    while y < bottom - 0.04 * s:
        rd.line([(left, y), (right, y)], fill=RULE + (255,), width=max(1, int(0.006 * s)))
        y += 0.075 * s
    mx = left + 0.085 * s
    rd.line([(mx, top), (mx, bottom)], fill=MARGIN_RULE + (255,), width=max(1, int(0.006 * s)))
    sheet_mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(sheet_mask).polygon(sheet, fill=255)
    paper.alpha_composite(Image.composite(rules, Image.new("RGBA", (s, s), (0, 0, 0, 0)), sheet_mask))
    # Folded corner.
    d = ImageDraw.Draw(paper)
    d.polygon([(right - fold, top), (right - fold, top + fold), (right, top + fold)], fill=PAPER_SHADE + (255,))
    img.alpha_composite(paper)

    # The ink stroke, from the in-app logo, written across the sheet.
    def P(x, y):
        return (left + x * (right - left), top + y * (bottom - top))

    pts = cubic(P(0.16, 0.66), P(0.33, 0.36), P(0.45, 0.88), P(0.60, 0.58)) + cubic(
        P(0.60, 0.58), P(0.68, 0.43), P(0.76, 0.58), P(0.86, 0.46)
    )
    ink = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    stroke(ImageDraw.Draw(ink), pts, 0.042 * s, INK + (255,))
    img.alpha_composite(ink)
    return img


def mac_tile(size_master):
    """Apple's macOS grid: 824 px tile centred in 1024, with a drop shadow."""
    s = size_master
    inset = round(s * 100 / 1024)
    art = artwork(s - 2 * inset)
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    mask = squircle_mask(s, inset)
    shadow = mask.filter(ImageFilter.GaussianBlur(s * 0.012))
    shadow = ImageChops.offset(shadow, 0, round(s * 0.01)).point(lambda v: v * 0.35)
    canvas.paste((0, 0, 0, 255), (0, 0), shadow)
    tile = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    tile.paste(art, (inset, inset))
    canvas.paste(tile, (0, 0), mask)
    return canvas


def save(img, size, path):
    img.resize((size, size), Image.LANCZOS).save(path, optimize=True)


def main():
    root = os.getcwd()
    mac = mac_tile(S)
    ios = artwork(S).convert("RGB")  # iOS icons must be opaque

    mac_dir = os.path.join(root, "macos/Runner/Assets.xcassets/AppIcon.appiconset")
    for px in (16, 32, 64, 128, 256, 512, 1024):
        save(mac, px, os.path.join(mac_dir, f"app_icon_{px}.png"))

    ios_dir = os.path.join(root, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    with open(os.path.join(ios_dir, "Contents.json")) as f:
        contents = json.load(f)
    for image in contents["images"]:
        name = image.get("filename")
        if not name:
            continue
        points = float(image["size"].split("x")[0])
        scale = int(image["scale"].rstrip("x"))
        save(ios, round(points * scale), os.path.join(ios_dir, name))

    mac.resize((256, 256), Image.LANCZOS).save(
        os.path.join(root, "windows/runner/resources/app_icon.ico"),
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    os.makedirs(os.path.join(root, "assets/icon"), exist_ok=True)
    save(mac, 1024, os.path.join(root, "assets/icon/papyr_icon_macos.png"))
    save(ios, 1024, os.path.join(root, "assets/icon/papyr_icon_square.png"))


if __name__ == "__main__":
    main()
