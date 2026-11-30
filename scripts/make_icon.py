"""Renders the app icon (1024x1024, opaque, square corners as App Store requires).

A replay arrow around a play triangle: the app's core action, in the app's
single accent colour on the dark chrome colour. Run: python3 scripts/make_icon.py
"""
import math
import sys
from PIL import Image, ImageDraw

SIZE = 1024
SS = 4  # supersampling for smooth edges
BG = (11, 11, 12)
ACCENT = (212, 255, 58)

def render(path):
    s = SIZE * SS
    img = Image.new("RGB", (s, s), BG)
    d = ImageDraw.Draw(img)
    cx, cy = s / 2, s / 2
    r = 300 * SS
    width = 88 * SS

    # Replay arc: counter-clockwise from the top, leaving a gap where the arrow head sits.
    start, end = -90, 196  # degrees, PIL measures clockwise from 3 o'clock
    box = [cx - r, cy - r, cx + r, cy + r]
    d.arc(box, start=start, end=end, fill=ACCENT, width=width)
    # Round the tail of the arc.
    tail = math.radians(end)
    tr = r - width / 2
    tx, ty = cx + tr * math.cos(tail), cy + tr * math.sin(tail)
    d.ellipse([tx - width / 2, ty - width / 2, tx + width / 2, ty + width / 2], fill=ACCENT)

    # Arrow head at the start of the arc, pointing along the counter-clockwise direction.
    a = math.radians(start)
    hx, hy = cx + tr * math.cos(a), cy + tr * math.sin(a)
    # Tangent for counter-clockwise travel (decreasing angle in PIL's clockwise system).
    tx_, ty_ = math.sin(a), -math.cos(a)
    nx, ny = math.cos(a), math.sin(a)  # outward normal
    head_len, head_half = 170 * SS, 112 * SS
    tip = (hx + tx_ * head_len * 0.75, hy + ty_ * head_len * 0.75)
    base = (hx - tx_ * head_len * 0.25, hy - ty_ * head_len * 0.25)
    p1 = (base[0] + nx * head_half, base[1] + ny * head_half)
    p2 = (base[0] - nx * head_half, base[1] - ny * head_half)
    d.polygon([tip, p1, p2], fill=ACCENT)

    # Play triangle, optically centred (nudged right).
    t = 150 * SS
    ox = cx + 26 * SS
    d.polygon([(ox - t * 0.62, cy - t), (ox - t * 0.62, cy + t), (ox + t * 0.95, cy)], fill=ACCENT)

    img = img.resize((SIZE, SIZE), Image.LANCZOS)
    img.save(path, "PNG")

if __name__ == "__main__":
    render(sys.argv[1] if len(sys.argv) > 1 else "Coachframe/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
