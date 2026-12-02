"""Short, punchy promo (1920x1080, ~37 s): a live match, one tap marks a goal, one tap
shows the last 30 s on the bench, then the drawing, the clips waiting in the library,
the analysis recorded with voice and shared with the players and the staff.

Unlike compose.py (one coach's day, device frames and side text) this one is cut hard
on the beat with full-bleed crops of the app and big captions.

Usage: PROMO_DIR=... BENCH=... [MUSIC=...] python3 reel.py <lang>
Recordings in $PROMO_DIR/raw (simulator, iPad upright 2064x2752, see README):
live, draw, spotlight, record, clips, team, stats, board, present (.mov)."""
import math, os, subprocess, sys
from PIL import Image, ImageDraw, ImageFont

LANG = sys.argv[1] if len(sys.argv) > 1 else "cs"
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ["PROMO_DIR"]
BENCH = os.environ.get("BENCH", "")
RAW, TMP, OUT = f"{ROOT}/raw", f"{ROOT}/tmp-reel-{LANG}", f"{ROOT}/out"
os.makedirs(TMP, exist_ok=True); os.makedirs(OUT, exist_ok=True)
FPS = 30
W, H = 1920, 1080
BG, ACCENT, WHITE, GREY = (11, 11, 12), (212, 255, 58), (244, 244, 244), (165, 165, 170)
LINE, RED = (52, 52, 56), (255, 59, 48)
ICON = os.path.join(HERE, "../../Coachframe/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

TEXT = {
 "cs": {
  "hook": ["Zápas běží.", "Dostanete gól.", "Hráč netuší proč.", "Ukažte mu to. Hned."],
  "live": "ŽIVĚ",
  "period": "2. třetina",
  "mark": ("Gól? Šance?", "Jedno klepnutí."),
  "mark_tags": ["Gól", "Šance"],
  "clip": ("Posledních 30 sekund.", "Hned na iPadu."),
  "clip_tag": "Klip je připravený",
  "draw": ("Nekřičte to.", "Nakreslete to."),
  "spot": ("Reflektor na hráče.", "Sám ho sleduje."),
  "after": "Po zápase",
  "clips": ("Každá značka", "= hotový klip."),
  "record": ("Nahrajte rozbor.", "I s hlasem."),
  "rec": "Nahrávání",
  "share": ("Hráčům do mobilu.", "Ještě ten večer."),
  "team": ("Celý štáb to má.", "Přes iCloud, bez serveru."),
  "montage": ["Statistiky", "Taktická tabule", "Porada"],
  "end_line": "Klip ze zápasu jedním klepnutím.",
  "end": "Pro iPad a iPhone · Brzy v App Storu",
  "credit": "Záběry: Jiří Zelenka a Pohled 111, CC BY-SA 4.0, Wikimedia Commons · Hudba: vlastní",
 },
 "en": {
  "hook": ["The game is on.", "You concede.", "Your player has no idea why.", "Show them. Right now."],
  "live": "LIVE",
  "period": "2nd period",
  "mark": ("Goal? Chance?", "One tap."),
  "mark_tags": ["Goal", "Chance"],
  "clip": ("The last 30 seconds.", "On your iPad. Now."),
  "clip_tag": "Clip ready",
  "draw": ("Don’t shout it.", "Draw it."),
  "spot": ("Spotlight a player.", "It follows them."),
  "after": "After the game",
  "clips": ("Every marker", "is a clip, ready."),
  "record": ("Record your analysis.", "Voice included."),
  "rec": "Recording",
  "share": ("On your players’ phones.", "The same evening."),
  "team": ("Your whole staff has it.", "Through iCloud, no server."),
  "montage": ["Stats", "Tactics board", "Team meeting"],
  "end_line": "Game clips in one tap.",
  "end": "For iPad and iPhone · Coming to the App Store",
  "credit": "Footage: Jiří Zelenka and Pohled 111, CC BY-SA 4.0, Wikimedia Commons · Music: original",
 },
}[LANG]

BEAT = 0.5
BAR = 2.0

# --- helpers -------------------------------------------------------------------
_fonts = {}
def font(size, weight="Regular"):
    key = (size, weight)
    if key in _fonts: return _fonts[key]
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    values = []
    for axis in f.get_variation_axes():
        name = axis["name"] if isinstance(axis["name"], str) else axis["name"].decode()
        if name.lower().startswith("weight"):
            values.append({"Regular": 400, "Medium": 510, "Semibold": 590, "Bold": 700, "Heavy": 860, "Black": 1000}[weight])
        elif name.lower().startswith("width"): values.append(100)
        else: values.append(axis["default"])
    f.set_variation_by_axes(values)
    _fonts[key] = f
    return f

def clamp(x, a=0.0, b=1.0): return max(a, min(b, x))
def ease_out(x): x = clamp(x); return 1 - (1 - x) ** 3
def ease_in_out(x): x = clamp(x); return 3 * x * x - 2 * x * x * x
def back_out(x):
    x = clamp(x); c = 1.7
    return 1 + (c + 1) * (x - 1) ** 3 + c * (x - 1) ** 2

def rounded_mask(w, h, r):
    m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
    return m

class Source:
    """Frames of a recording as RGB images: crop box (in source pixels), speed, holds the last frame."""
    def __init__(self, path, start, speed, size, crop=None):
        w, h = size
        pre = f"crop={crop[2] - crop[0]}:{crop[3] - crop[1]}:{crop[0]}:{crop[1]}," if crop else ""
        # fps first: simulator recordings have a variable frame rate.
        vf = f"fps={FPS},{pre}scale={w}:{h}:flags=lanczos,setpts=(PTS-STARTPTS)/{speed},fps={FPS},tpad=stop_mode=clone:stop_duration=30"
        self.size, self.n = size, w * h * 3
        self.p = subprocess.Popen(["ffmpeg", "-v", "error", "-ss", str(start), "-i", path, "-vf", vf,
                                   "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE)
        self.last = None
    def next(self):
        buf = self.p.stdout.read(self.n)
        if len(buf) == self.n: self.last = Image.frombuffer("RGB", self.size, buf, "raw", "RGB", 0, 1).copy()
        return self.last
    def close(self):
        self.p.kill(); self.p.wait()

def punch(img, t, amount=0.06, length=0.35):
    """A zoom punch on the cut: starts slightly bigger and settles."""
    z = 1 + amount * (1 - ease_out(t / length))
    if z <= 1.0005: return img
    w, h = img.size; cw, ch = w / z, h / z
    return img.resize((w, h), Image.BILINEAR, box=((w - cw) / 2, (h - ch) / 2, (w + cw) / 2, (h + ch) / 2))

def drift(img, t, length, z0=1.0, z1=1.06, focus=(0.5, 0.5)):
    z = z0 + (z1 - z0) * ease_in_out(t / length)
    if z <= 1.0005: return img
    w, h = img.size; cw, ch = w / z, h / z
    cx = clamp(focus[0] * w, cw / 2, w - cw / 2); cy = clamp(focus[1] * h, ch / 2, h - ch / 2)
    return img.resize((w, h), Image.BICUBIC, box=(cx - cw / 2, cy - ch / 2, cx + cw / 2, cy + ch / 2))

def flash(img, t, strength=0.35, length=0.12):
    if t < length:
        return Image.blend(img, Image.new(img.mode, img.size, (255,) * len(img.mode)), strength * (1 - t / length))
    return img

def darken(img, amount):
    return Image.blend(img, Image.new(img.mode, img.size, (0,) * len(img.mode)), amount)

_shade = {}
def bottom_shade(img, height=520, strength=225):
    """A dark gradient at the bottom so the caption reads over any footage."""
    key = (img.size, height, strength)
    if key not in _shade:
        band = Image.new("RGBA", (img.size[0], height), (0, 0, 0, 0))
        d = ImageDraw.Draw(band)
        for row in range(height):
            d.line((0, row, img.size[0], row), fill=(0, 0, 0, int(strength * (row / height) ** 1.6)))
        _shade[key] = band
    img.alpha_composite(_shade[key], (0, img.size[1] - height))

def words(layer, x, y, text, f, fill, t, start, stagger=0.06, rise=40, align="left", width=0, pop=False):
    """Words come in one after another (rise and fade, or a scale pop)."""
    d = ImageDraw.Draw(layer)
    if align == "center":
        x = x + (width - d.textlength(text, font=f)) / 2
    for k, w in enumerate(text.split(" ")):
        p = ease_out((t - start - k * stagger) / 0.3)
        if p > 0:
            if pop:
                s = back_out((t - start - k * stagger) / 0.32)
                fw = int(f.size * (0.7 + 0.3 * s))
                ff = font(fw, "Heavy")
                d.text((x, y + (f.size - fw) * 0.8), w, font=ff, fill=fill + (int(255 * p),))
            else:
                d.text((x, y + rise * (1 - p)), w, font=f, fill=fill + (int(255 * p),))
        x += d.textlength(w + " ", font=f)

def top_shade(img, height=440, strength=215):
    key = ("top", img.size, height, strength)
    if key not in _shade:
        band = Image.new("RGBA", (img.size[0], height), (0, 0, 0, 0))
        d = ImageDraw.Draw(band)
        for row in range(height):
            d.line((0, row, img.size[0], row), fill=(0, 0, 0, int(strength * (1 - row / height) ** 1.6)))
        _shade[key] = band
    img.alpha_composite(_shade[key], (0, 0))

def caption(img, t, lines, start=0.05, size=104, top=False):
    """The two-line caption, bottom left (or top left): white line, then the accent line."""
    if top: top_shade(img)
    else: bottom_shade(img)
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    f = font(size, "Heavy")
    y = 70 if top else H - 110 - size * 2 - 14
    words(layer, 96, y, lines[0], f, WHITE, t, start)
    words(layer, 96, y + size + 14, lines[1], f, ACCENT, t, start + 0.35)
    img.alpha_composite(layer)

def tap(img, t, at, pos):
    """A finger tap: a dot and an expanding ring at pos (output pixels)."""
    u = t - at
    if not (-0.12 <= u < 0.75): return
    d = ImageDraw.Draw(img, "RGBA")
    cx, cy = pos
    if u < 0:
        a = int(200 * (1 + u / 0.12))
        d.ellipse((cx - 34, cy - 34, cx + 34, cy + 34), fill=(255, 255, 255, a // 2))
        return
    r = 34 + 90 * ease_out(u / 0.75)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(255, 255, 255, int(235 * (1 - u / 0.75))), width=6)
    if u < 0.3:
        d.ellipse((cx - 26, cy - 26, cx + 26, cy + 26), fill=(255, 255, 255, int(120 * (1 - u / 0.3))))

def live_badge(img, t, x, y, clock):
    d = ImageDraw.Draw(img, "RGBA")
    f = font(34, "Bold")
    label = f"{TEXT['live']}   {clock}"
    w = 74 + d.textlength(label, font=f)
    d.rounded_rectangle((x, y, x + w, y + 64), radius=14, fill=(0, 0, 0, 170))
    on = 1 if (t * 1.6) % 1 < 0.65 else 0.35
    d.ellipse((x + 24, y + 20, x + 48, y + 44), fill=RED + (int(255 * on),))
    d.text((x + 62, y + 12), label, font=f, fill=WHITE + (255,))

def rec_badge(img, t, x, y):
    """Recording with voice: red dot, time and a moving voice level."""
    d = ImageDraw.Draw(img, "RGBA")
    w, h = 470, 84
    d.rounded_rectangle((x, y, x + w, y + h), radius=20, fill=(14, 14, 16, 225), outline=LINE + (255,), width=2)
    on = 1 if (t * 2) % 1 < 0.6 else 0.4
    d.ellipse((x + 26, y + 29, x + 52, y + 55), fill=RED + (int(255 * on),))
    d.text((x + 70, y + 20), f"{TEXT['rec']}  0:{int(4 + t * 1.6):02d}", font=font(32, "Semibold"), fill=WHITE + (255,))
    for k in range(9):
        lvl = 0.25 + 0.75 * abs(math.sin(t * 7.3 + k * 1.7) * math.sin(t * 2.1 + k * 0.6))
        bh = int(10 + 40 * lvl)
        bx = x + w - 34 - (8 - k) * 14
        d.rounded_rectangle((bx, y + h // 2 - bh // 2, bx + 7, y + h // 2 + bh // 2), radius=3, fill=WHITE + (230,))

def chip(img, t, at, x, y, text, color=ACCENT):
    """A small label that pops in (a marker that was just added)."""
    u = t - at
    if u < 0: return
    s = back_out(u / 0.35)
    a = clamp(u / 0.15)
    f = font(int(40 * (0.6 + 0.4 * s)), "Bold")
    d = ImageDraw.Draw(img, "RGBA")
    w = d.textlength(text, font=f) + 44
    h = int(f.size * 1.6)
    d.rounded_rectangle((x, y - h // 2, x + w, y + h // 2), radius=h // 2, fill=color + (int(240 * a),))
    d.text((x + 22, y - f.size * 0.62), text, font=f, fill=(0, 0, 0, int(255 * a)))

ICON_IMG = Image.open(ICON).convert("RGBA")

# --- writer --------------------------------------------------------------------
class Writer:
    def __init__(self, path, size, audio, audio_len, fade=1.2):
        self.p = subprocess.Popen([
            "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{size[0]}x{size[1]}",
            "-r", str(FPS), "-i", "-", "-i", audio, "-map", "0:v", "-map", "1:a",
            "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-profile:v", "high", "-level", "4.1",
            "-pix_fmt", "yuv420p", "-r", str(FPS), "-c:a", "aac", "-b:a", "256k", "-ar", "48000",
            "-af", f"afade=t=out:st={audio_len - fade:.2f}:d={fade}", "-t", f"{audio_len:.3f}",
            "-movflags", "+faststart", path], stdin=subprocess.PIPE)
        self.frames = 0
    def write(self, img):
        self.p.stdin.write(img.convert("RGB").tobytes()); self.frames += 1
    def close(self):
        self.p.stdin.close(); self.p.wait()

# --- source geometry (iPad upright, 2064x2752) -----------------------------------
LIVE_VIDEO = (0, 1037, 1419, 1837)           # live picture (16:9) under the bench panel
LIVE_PANEL = (1419, 210, 2064, 1290)         # clip button, lengths, markers, clips list
PLAYER = (0, 712, 2064, 1873)                # tool rail + video of the analysis view (16:9)
PLAYER_VIDEO = (119, 758, 2064, 1852)
SHARE = (480, 0, 2064, 891)                  # share popover after recording
LIBRARY = (0, 0, 2064, 1161)                 # sidebar and grid

def p_in(box, pt, out_rect):
    """A source point (pixels) inside crop box mapped to an output rect (x, y, w, h)."""
    x0, y0, x1, y1 = box; ox, oy, ow, oh = out_rect
    return (ox + (pt[0] - x0) / (x1 - x0) * ow, oy + (pt[1] - y0) / (y1 - y0) * oh)

# --- scenes ----------------------------------------------------------------------
HOOK = 2 * BAR

def scene_hook(w):
    src = Source(BENCH, 0.0, 0.9, (W, H))
    for i in range(int(HOOK * FPS)):
        t = i / FPS
        k = min(int(t // 1.0), 3)
        u = t - k
        img = darken(drift(src.next(), t, HOOK, 1.02, 1.12, (0.5, 0.6)), 0.45).convert("RGBA")
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        size = 150 if k < 3 else 128
        d = ImageDraw.Draw(layer)
        while d.textlength(TEXT["hook"][k], font=font(size, "Heavy")) > W - 160: size -= 6
        words(layer, 0, (H - size) // 2 - 20, TEXT["hook"][k], font(size, "Heavy"),
              ACCENT if k == 3 else WHITE, u, 0.0, stagger=0.07, align="center", width=W, pop=True)
        img.alpha_composite(layer)
        w.write(flash(punch(img, u, 0.05), u, 0.22, 0.08))
    src.close()

def scene_live(w):
    """Live: the picture full-bleed, the real bench panel floating on the right; two marker taps, then the clip."""
    panel_h = 900
    panel_w = round(panel_h * (LIVE_PANEL[2] - LIVE_PANEL[0]) / (LIVE_PANEL[3] - LIVE_PANEL[1]))
    px, py = W - panel_w - 70, 70
    prect = (px, py, panel_w, panel_h)
    goal = p_in(LIVE_PANEL, (1589, 655), prect)
    chance = p_in(LIVE_PANEL, (1589, 790), prect)
    again = p_in(LIVE_PANEL, (1739, 284), prect)
    parts = [  # (start in live.mov, length, caption, taps [(t, pos)], chips [(t, text)])
        (21.4, 2 * BAR, TEXT["mark"], [(1.45, goal), (3.45, chance)], [(1.5, TEXT["mark_tags"][0]), (3.5, TEXT["mark_tags"][1])]),
        (33.6, BAR + 1.0, TEXT["clip"], [(1.45, again)], []),
    ]
    for n, (start, length, cap, taps, chips) in enumerate(parts):
        video = Source(f"{RAW}/live.mov", start, 1.0, (W, H), LIVE_VIDEO)
        panel = Source(f"{RAW}/live.mov", start, 1.0, (panel_w, panel_h), LIVE_PANEL)
        pmask = rounded_mask(panel_w, panel_h, 28)
        for i in range(int(length * FPS)):
            t = i / FPS
            img = drift(video.next(), t, length, 1.0, 1.05, (0.4, 0.5)).convert("RGBA")
            bottom_shade(img)
            sp = ease_out((t - 0.1) / 0.45) if n == 0 else 1.0
            x = int(px + (panel_w + 120) * (1 - sp))
            d = ImageDraw.Draw(img, "RGBA")
            d.rounded_rectangle((x - 3, py - 3, x + panel_w + 3, py + panel_h + 3), radius=31, fill=LINE + (255,))
            img.paste(panel.next(), (x, py), pmask)
            secs = 12 + int(t) + n * 34
            live_badge(img, t, 60, 56, f"{TEXT['period']}  {14 + secs // 60}:{secs % 60:02d}")
            for at, pos in taps: tap(img, t, at, (pos[0] + x - px, pos[1]))
            for k, (at, text) in enumerate(chips): chip(img, t, at, 60, 190 + k * 86, "+ " + text)
            caption(img, t, cap)
            w.write(flash(punch(img, t, 0.04), t, 0.2, 0.08))
        video.close(); panel.close()

def scene_clip_opens(w):
    """The clip opens on the iPad: player chrome, the playhead runs, 'clip ready'."""
    length = BAR
    src = Source(f"{RAW}/live.mov", 36.5, 1.0, (W, H), PLAYER)
    for i in range(int(length * FPS)):
        t = i / FPS
        img = drift(src.next(), t, length, 1.0, 1.04).convert("RGBA")
        chip(img, t, 0.15, 150, 90, TEXT["clip_tag"])
        w.write(flash(punch(img, t, 0.05), t, 0.3, 0.1))
    src.close()

def scene_player(w, rec, start, speed, length, cap, zoom=(1.0, 1.08), focus=(0.6, 0.5), badge=False, top=True):
    src = Source(f"{RAW}/{rec}", start, speed, (W, H), PLAYER)
    for i in range(int(length * FPS)):
        t = i / FPS
        img = drift(src.next(), t, length, *zoom, focus).convert("RGBA")
        caption(img, t, cap, top=top)
        if badge: rec_badge(img, t, W - 470 - 70, H - 84 - 70)
        w.write(flash(punch(img, t, 0.05), t, 0.22, 0.08))
    src.close()

def scene_card(w, text, length=BAR / 2):
    for i in range(int(length * FPS)):
        t = i / FPS
        img = Image.new("RGBA", (W, H), BG + (255,))
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        words(layer, 0, H // 2 - 90, text, font(170, "Heavy"), ACCENT, t, 0.0, align="center", width=W, pop=True)
        img.alpha_composite(layer)
        w.write(img)

def scene_screen(w, rec, start, speed, length, box, cap, zoom=(1.0, 1.06), focus=(0.6, 0.4), from_end=False, top=False):
    """A cropped part of the app full-bleed (box is 16:9 in source pixels)."""
    if from_end:  # static screens: the recording is short, take its end
        dur = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                                    f"{RAW}/{rec}"], capture_output=True, text=True).stdout)
        start = max(0, dur - start)
    src = Source(f"{RAW}/{rec}", start, speed, (W, H), box)
    for i in range(int(length * FPS)):
        t = i / FPS
        img = drift(src.next(), t, length, *zoom, focus).convert("RGBA")
        if cap: caption(img, t, cap, top=top)
        w.write(flash(punch(img, t, 0.05), t, 0.22, 0.08))
    src.close()

def scene_montage(w):
    items = [("stats.mov", 4.2, (0, 1300, 2064, 2461), (1060, 1200, 2064, 1765)),
             ("board.mov", 4.8, (0, 0, 2064, 1161), (240, 100, 1720, 932)),
             ("present.mov", 4.0, None, None)]
    item_len = BAR / 2
    for k, (rec, start, _, _) in enumerate(items):
        box = {"stats.mov": (220, 790, 1843, 1703), "board.mov": (230, 1350, 1830, 2250),
               "present.mov": (0, 795, 2064, 1956)}[rec]
        src = Source(f"{RAW}/{rec}", start, 1.0, (W, H), box)
        for i in range(int(item_len * FPS)):
            t = i / FPS
            img = drift(src.next(), t, item_len, 1.0, 1.06).convert("RGBA")
            bottom_shade(img, 360)
            layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            words(layer, 96, H - 200, TEXT["montage"][k], font(96, "Heavy"), WHITE, t, 0.0, pop=True)
            img.alpha_composite(layer)
            w.write(flash(punch(img, t, 0.06), t, 0.3, 0.08))
        src.close()

END = 5.0
def scene_end(w):
    for i in range(int(END * FPS)):
        t = i / FPS
        img = Image.new("RGBA", (W, H), BG + (255,))
        p = back_out(t / 0.5)
        s = max(1, int(220 * (0.5 + 0.5 * p)))
        cy = 330
        if t > 0:
            icon = ICON_IMG.resize((s, s), Image.LANCZOS)
            m = rounded_mask(s, s, int(s * 0.225))
            if t < 0.15: m = Image.eval(m, lambda v: int(v * t / 0.15))
            img.paste(icon, ((W - s) // 2, cy - s // 2), m)
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        words(layer, 0, cy + 140, "Coachframe", font(120, "Heavy"), WHITE, t, 0.15, align="center", width=W)
        words(layer, 0, cy + 300, TEXT["end_line"], font(56, "Bold"), ACCENT, t, 0.45, stagger=0.05, align="center", width=W, rise=20)
        words(layer, 0, cy + 390, TEXT["end"], font(34, "Medium"), GREY, t, 0.9, stagger=0.03, align="center", width=W, rise=14)
        words(layer, 0, cy + 450, "m1ko20.github.io/coachframe", font(34, "Semibold"), WHITE, t, 1.2, align="center", width=W, rise=14)
        d = ImageDraw.Draw(layer)
        fc = font(22)
        cp = ease_out((t - 1.5) / 0.6)
        d.text(((W - d.textlength(TEXT["credit"], font=fc)) / 2, H - 60), TEXT["credit"], font=fc, fill=(120, 120, 124, int(255 * cp)))
        img.alpha_composite(layer)
        if t > END - 0.7:
            img = Image.blend(img, Image.new("RGBA", img.size, (0, 0, 0, 255)), ease_in_out((t - (END - 0.7)) / 0.7))
        w.write(flash(img, t, 0.25, 0.1))

# --- timeline ----------------------------------------------------------------------
SCENES = [
    ("hook", HOOK, scene_hook),
    ("live", 3 * BAR + 1.0, scene_live),
    ("clip", BAR, scene_clip_opens),
    ("draw", 2 * BAR, lambda w: scene_player(w, "draw.mov", 4.6, 1.85, 2 * BAR, TEXT["draw"], (1.0, 1.1), (0.62, 0.55))),
    ("spot", BAR + 1.0, lambda w: scene_player(w, "spotlight.mov", 9.7, 1.3, BAR + 1.0, TEXT["spot"], (1.02, 1.12), (0.3, 0.6))),
    ("after", BAR / 2, lambda w: scene_card(w, TEXT["after"])),
    ("clips", BAR, lambda w: scene_screen(w, "clips.mov", 1.0, 1.0, BAR, LIBRARY, TEXT["clips"], (1.0, 1.07), (0.6, 0.35), from_end=True, top=False)),
    ("record", 2 * BAR, lambda w: scene_player(w, "record.mov", 9.6, 1.6, 2 * BAR, TEXT["record"], (1.0, 1.06), (0.6, 0.5), badge=True)),
    ("share", BAR, lambda w: scene_screen(w, "record.mov", 19.9, 1.0, BAR, SHARE, TEXT["share"], (1.0, 1.05), (0.7, 0.3), top=False)),
    ("team", BAR, lambda w: scene_screen(w, "team.mov", 0.6, 1.0, BAR, LIBRARY, TEXT["team"], (1.0, 1.06), (0.5, 0.3), from_end=True)),
    ("montage", 3 * BAR / 2, scene_montage),
    ("end", END, scene_end),
]
if __name__ == "__main__":
    total = sum(s[1] for s in SCENES)
    drop = HOOK
    outro = total - END

    ONLY = os.environ.get("ONLY")
    def music_track():
        own = os.environ.get("MUSIC")
        if own: return own
        path = f"{TMP}/music.wav"
        subprocess.run([sys.executable, os.path.join(HERE, "music.py"), path, str(total), str(drop), str(outro)], check=True)
        return path

    if ONLY:
        spec = next(s for s in SCENES if s[0] == ONLY)
        wr = Writer(f"{TMP}/{ONLY}.mp4", (W, H), music_track(), spec[1])
        spec[2](wr); wr.close()
        print(f"{TMP}/{ONLY}.mp4")
    else:
        out = f"{OUT}/coachframe-reel-{LANG}.mp4"
        wr = Writer(out, (W, H), music_track(), total)
        t = 0.0
        for name, length, fn in SCENES:
            before = wr.frames
            fn(wr)
            made = wr.frames - before
            if made != int(length * FPS): print(f"{name}: {made} frames, expected {int(length * FPS)}")
            t += length
        wr.close()
        print(out, f"{total:.1f} s")
