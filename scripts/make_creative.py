#!/usr/bin/env python3
"""App Store creative assets: product page header and search results.

Usage: python3 scripts/make_creative.py <footage.mp4> <out dir> [time in s]

A full-bleed match frame with the app's own drawings on it (spotlight, pass line,
arrow), rendered like AnnotationRenderer does. Writes:
- header.png (21:9, 3840x1646): App Store Connect › Asset Library › Upload Creative Assets,
  used as "Product Page Header";
- search.png (3:2, 3240x2160): "Search Results".
Both carry no text, so one file serves every language. The drawings sit inside Apple's
art safe areas (header 1646x661 at 1097,493; search scaled from 2168x1030 at 836,765
of 3840x2560), which is all an iPhone shows.

The drawing positions are for the bundled footage ("Florbal T.J.Sklo Bohemia Světlá n
Sázavou 01", Jiří Zelenka, CC BY-SA 4.0) at 9 s; other footage needs new points.
"""
import math
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFilter

S = 2  # source 1920x1080 -> 3840x2160 canvas
BG = (11, 11, 12)
RED = (255, 59, 48)
YELLOW = (255, 214, 10)
WHITE = (255, 255, 255)

# Drawings in source pixels (1920x1080).
SPOTLIGHT = ((1045, 625), 118)          # player 12
PASS = ((640, 612), (1000, 640))        # from player 5's stick to 12, dashed
RUN = ((1095, 700), (1255, 590))        # 12 carries it towards the goal
WIDTH = 7                               # stroke, source pixels


def footage_frame(path, at):
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "f.png")
        subprocess.run(["ffmpeg", "-v", "error", "-ss", str(at), "-i", path, "-frames:v", "1", out], check=True)
        return Image.open(out).convert("RGB")


def p(xy):
    return (xy[0] * S, xy[1] * S)


def dashed_line(d, a, b, width, color):
    dash, gap = width * 3, width * 2
    length = math.dist(a, b)
    ux, uy = (b[0] - a[0]) / length, (b[1] - a[1]) / length
    t = 0.0
    while t < length:
        e = min(t + dash, length)
        d.line((a[0] + ux * t, a[1] + uy * t, a[0] + ux * e, a[1] + uy * e), fill=color, width=width)
        t += dash + gap


def arrow(d, a, b, width, color):
    angle = math.atan2(b[1] - a[1], b[0] - a[0])
    head = max(width * 4, 12)
    shaft_end = (b[0] - math.cos(angle) * head * 0.6, b[1] - math.sin(angle) * head * 0.6)
    d.line((a, shaft_end), fill=color, width=width)
    spread = math.pi / 7
    d.polygon([b,
               (b[0] - math.cos(angle - spread) * head, b[1] - math.sin(angle - spread) * head),
               (b[0] - math.cos(angle + spread) * head, b[1] - math.sin(angle + spread) * head)], fill=color)


def render(frame):
    big = frame.resize((frame.width * S, frame.height * S), Image.LANCZOS)
    big = big.filter(ImageFilter.UnsharpMask(radius=3, percent=60, threshold=2))
    W, H = big.size
    # Spotlight: dim everything outside the circle (as the app does, 38 %).
    (cx, cy), r = p(SPOTLIGHT[0]), SPOTLIGHT[1] * S
    hole = Image.new("L", (W * 2, H * 2), 255)  # supersampled for a smooth edge
    ImageDraw.Draw(hole).ellipse((2 * (cx - r), 2 * (cy - r), 2 * (cx + r), 2 * (cy + r)), fill=0)
    hole = hole.resize((W, H), Image.LANCZOS)
    dim = Image.blend(big, Image.new("RGB", (W, H), (0, 0, 0)), 0.38)
    img = Image.composite(dim, big, hole)

    # Vector drawings on a 2x layer, then downsampled (antialiasing).
    layer = Image.new("RGBA", (W * 2, H * 2), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (W * 2, H * 2), (0, 0, 0, 0))
    w = WIDTH * S * 2
    for target in (shadow, layer):
        d = ImageDraw.Draw(target)
        col = (lambda c: (0, 0, 0, 150)) if target is shadow else (lambda c: c + (255,))
        d.ellipse((2 * (cx - r), 2 * (cy - r), 2 * (cx + r), 2 * (cy + r)), outline=col(YELLOW), width=w)
        a, b = p(PASS[0]), p(PASS[1])
        dashed_line(d, (a[0] * 2, a[1] * 2), (b[0] * 2, b[1] * 2), w, col(WHITE))
        a, b = p(RUN[0]), p(RUN[1])
        arrow(d, (a[0] * 2, a[1] * 2), (b[0] * 2, b[1] * 2), w, col(RED))
    shadow = shadow.resize((W, H), Image.LANCZOS).filter(ImageFilter.GaussianBlur(10))
    layer = layer.resize((W, H), Image.LANCZOS)
    img = img.convert("RGBA")
    img.alpha_composite(shadow)
    img.alpha_composite(layer)
    return img.convert("RGB")


def bottom_fade(img, start, strength):
    """Darken the bottom towards the app's near-black, where App Store puts its own text."""
    W, H = img.size
    mask = Image.new("L", (1, H), 0)
    for y in range(H):
        t = max(0.0, (y / H - start) / (1 - start))
        mask.putpixel((0, y), int(255 * strength * t ** 1.6))
    return Image.composite(Image.new("RGB", (W, H), BG), img, mask.resize((W, H)))


def main(footage, out_dir, at=9.0):
    os.makedirs(out_dir, exist_ok=True)
    img = render(footage_frame(footage, at))
    # Header 21:9: the full width, rows 180..1003 of the source.
    header = img.crop((0, 180 * S, 3840, 180 * S + 1646))
    bottom_fade(header, 0.7, 0.55).save(os.path.join(out_dir, "header.png"), optimize=True)
    # Search results 3:2: columns 150..1770 of the source.
    search = img.crop((150 * S, 0, 150 * S + 3240, 2160))
    bottom_fade(search, 0.75, 0.5).save(os.path.join(out_dir, "search.png"), optimize=True)
    print(os.path.join(out_dir, "header.png"))
    print(os.path.join(out_dir, "search.png"))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], float(sys.argv[3]) if len(sys.argv) > 3 else 9.0)
