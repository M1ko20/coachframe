#!/usr/bin/env python3
"""App Store screenshots with a headline: frames raw simulator screenshots.

Usage: python3 scripts/frame_screenshots.py <raw dir> <out dir>
<raw dir> holds ipad/<lang>/*.png (2752x2064, landscape) and iphone/<lang>/*.png
(1320x2868, portrait), named as in CAPTIONS. Output has the same sizes,
which are the ones App Store Connect asks for (iPad 13", iPhone 6.9").
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

BG, ACCENT, WHITE, EDGE = (11, 11, 12), (212, 255, 58), (240, 240, 240), (44, 44, 46)

CAPTIONS = {
    "cs": {
        "1-analysis": ("ROZBOR", "Kreslete přímo do videa"),
        "2-live": ("ŽIVĚ NA STŘÍDAČCE", "Posledních 30 sekund jedním klepnutím"),
        "3-spotlight": ("REFLEKTOR", "Světlo, které drží hráče"),
        "4-board": ("TAKTICKÁ TABULE", "Rozestavení, které se hýbe"),
        "5-stats": ("STATISTIKY", "Zápas v číslech ze značek"),
        "6-team": ("TÝM", "Videa pro celý realizační tým přes iCloud"),
        "7-library": ("KNIHOVNA", "Zápasy a klipy po ruce"),
        "5-camera": ("KAMERA", "iPhone na tribuně jako kamera pro iPad"),
        "4-live": ("ŽIVĚ", "Klip posledních 30 sekund"),
        "2-analysis": ("ROZBOR", "Kreslení i na telefonu"),
        "3-board": ("TABULE", "Hřiště přes celý displej"),
        "1-home": ("COACHFRAME", "Rozbor videa pro florbalové trenéry"),
    },
    "en": {
        "1-analysis": ("ANALYSIS", "Draw right on the video"),
        "2-live": ("LIVE ON THE BENCH", "The last 30 seconds in one tap"),
        "3-spotlight": ("SPOTLIGHT", "A light that stays on the player"),
        "4-board": ("TACTICS BOARD", "Plays that move"),
        "5-stats": ("STATISTICS", "The match in numbers"),
        "6-team": ("TEAM", "Share videos with your staff through iCloud"),
        "7-library": ("LIBRARY", "Every match and clip at hand"),
        "5-camera": ("CAMERA", "An iPhone in the stands as the iPad's camera"),
        "4-live": ("LIVE", "Clip the last 30 seconds"),
        "2-analysis": ("ANALYSIS", "Draw on your phone too"),
        "3-board": ("BOARD", "The rink across the whole screen"),
        "1-home": ("COACHFRAME", "Video analysis for floorball coaches"),
    },
}

# Order on the App Store: the first two matter most.
ORDER = {
    "ipad": ["1-analysis", "2-live", "3-spotlight", "6-team", "4-board", "5-stats"],
    "iphone": ["5-camera", "4-live", "2-analysis", "3-board", "1-home"],
}


def font(size, weight):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    values = []
    for axis in f.get_variation_axes():
        name = axis["name"] if isinstance(axis["name"], str) else axis["name"].decode()
        if name.lower().startswith("weight"):
            values.append(weight)
        elif name.lower().startswith("width"):
            values.append(100)
        else:
            values.append(axis["default"])
    f.set_variation_by_axes(values)
    return f


def wrap(draw, text, f, width):
    lines, line = [], ""
    for word in text.split():
        test = (line + " " + word).strip()
        if draw.textlength(test, font=f) <= width:
            line = test
        else:
            lines.append(line)
            line = word
    if line:
        lines.append(line)
    return lines


def frame(raw, kicker, title, kind):
    shot = Image.open(raw).convert("RGB")
    W, H = shot.size
    canvas = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(canvas)
    if kind == "ipad":
        fk, ft, top, gap, radius, margin_x = font(46, 590), font(110, 700), 120, 70, 44, 200
    else:
        fk, ft, top, gap, radius, margin_x = font(46, 590), font(96, 700), 170, 80, 64, 90
    y = top
    d.text(((W - d.textlength(kicker, font=fk)) / 2, y), kicker, font=fk, fill=ACCENT)
    y += int(fk.size * 1.6)
    for line in wrap(d, title, ft, W - 2 * margin_x):
        d.text(((W - d.textlength(line, font=ft)) / 2, y), line, font=ft, fill=WHITE)
        y += int(ft.size * 1.15)
    y += gap
    # The screen below the headline, as large as fits.
    room_h = H - y - (90 if kind == "ipad" else 110)
    scale = min(room_h / H, (W - 2 * (100 if kind == "ipad" else 120)) / W)
    sw, sh = int(W * scale), int(H * scale)
    screen = shot.resize((sw, sh), Image.LANCZOS)
    x = (W - sw) // 2
    d.rounded_rectangle((x - 4, y - 4, x + sw + 3, y + sh + 3), radius=radius + 4, fill=EDGE)
    mask = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius=radius, fill=255)
    canvas.paste(screen, (x, y), mask)
    return canvas


def main(raw_dir, out_dir):
    for kind, names in ORDER.items():
        for lang, captions in CAPTIONS.items():
            source = os.path.join(raw_dir, kind, lang)
            if not os.path.isdir(source):
                continue
            target = os.path.join(out_dir, kind, lang)
            os.makedirs(target, exist_ok=True)
            for index, name in enumerate(names, start=1):
                path = os.path.join(source, f"{name}.png")
                if not os.path.exists(path):
                    print(f"missing {path}")
                    continue
                kicker, title = captions[name]
                out = os.path.join(target, f"{index:02d}-{name.split('-', 1)[1]}.png")
                frame(path, kicker, title, kind).save(out, optimize=True)
                print(out)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
