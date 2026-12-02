"""Builds the Coachframe promo (1920x1080) and the App Store app preview (1600x1200).

The promo tells one coach's day: the iPhone in the stands becomes the camera, one tap
shows the last 30 s on the bench, the coaching staff gets the video through iCloud,
the coach records an analysis with voice and the players have it on their phones
the same evening. Frames are composited in Python and cut on the beat (120 BPM, a bar = 2 s).

Usage: PROMO_DIR=... FOOTAGE=... [BENCH=...] [HANDSHAKE=...] python3 compose.py <lang>
  FOOTAGE    match footage (gameplay), also the clip in the sharing scene
  BENCH      footage with the bench and a goal (hook), defaults to FOOTAGE
  HANDSHAKE  footage for the closing line, defaults to FOOTAGE
  MUSIC      own track instead of music.py (120 BPM, drop at 8 s)
Recordings in $PROMO_DIR/raw: live, peer, phone, draw, spotlight, record, stats, board,
present (.mov from the simulator) and analysis.mp4 (the exported analysis)."""
import os, subprocess, sys
from PIL import Image, ImageDraw, ImageFont

LANG = sys.argv[1] if len(sys.argv) > 1 else "cs"
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ["PROMO_DIR"]
FOOTAGE = os.environ["FOOTAGE"]
BENCH = os.environ.get("BENCH", FOOTAGE)
HANDSHAKE = os.environ.get("HANDSHAKE", FOOTAGE)
RAW, TMP, OUT = f"{ROOT}/raw", f"{ROOT}/tmp-{LANG}", f"{ROOT}/out"
os.makedirs(TMP, exist_ok=True); os.makedirs(OUT, exist_ok=True)
FPS = 30
BG, ACCENT, WHITE, GREY = (11, 11, 12), (212, 255, 58), (244, 244, 244), (165, 165, 170)
DIM, PANEL, LINE, RED = (110, 110, 116), (26, 26, 29), (52, 52, 56), (255, 59, 48)
ICON = os.path.join(HERE, "../../Coachframe/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

# --- copy ------------------------------------------------------------------------
# Scenes: (time, chapter, headline, line below)
TEXT = {
 "cs": {
  "hook": ["Gól, který jste nemuseli dostat.", "Hráč netuší, co udělal špatně.", "Ukažte mu to. Hned teď."],
  "tagline": "Videorozbor od střídačky po poradu",
  "camera": ("18:40", "Před zápasem", "iPhone na tribuně. iPad na střídačce.", "Natáčí rodič, kamarád nebo stativ. Bez kabelů a bez internetu."),
  "live": ("19:27", "2. třetina", "Jedno klepnutí. Posledních 30 sekund.", "Klip běží na iPadu dřív, než hráč dojede na střídačku. Zápas se nahrává dál."),
  "draw": ("19:28", "Střídačka", "Neříkejte to. Ukažte to.", "Šipka, kruh, zpomalení. Hráč to pochopí za deset sekund."),
  "spotlight": ("19:29", "Střídačka", "Všichni hned vědí, o kom je řeč.", "Klepnete na hráče a světlo ho samo sleduje."),
  "share": ("21:10", "Po zápase", "Celý trenérský štáb má video hned.", "Zápas, klipy i kresby přes iCloud týmu. Žádný server, žádné nahrávání na web."),
  "record": ("22:00", "Rozbor", "Rozbor nahrajete i s hlasem.", "Pustíte, zastavíte, nakreslíte a mluvíte. Vznikne video jako od analytika."),
  "players": ("22:15", "Hráči", "Hráči ho mají v mobilu. Ještě ten večer.", "Běžné MP4 do WhatsAppu, Messengeru nebo přes AirDrop. Appku nepotřebují."),
  "monday": ("Pondělí", "Trénink"),
  "montage": ["Statistiky ze značek", "Taktická tabule", "Porada na celé obrazovce"],
  "coaches": ["Asistent", "Trenér brankářů", "Kondiční trenér"],
  "your_ipad": "Váš iPad",
  "clip_title": "Klip 19:27 · Finále",
  "received": "Přijato",
  "chat": {"group": "Áčko · hráči", "members": "18 členů", "coach": "Trenér",
           "caption": "Rozbor 2. třetiny. Mrkněte na to před tréninkem.",
           "replies": [("Kuba #12", "Jasně, už to vidím. Příště to pošlu do běhu."), ("Ondra #8", "Díky, trenére!")],
           "seen": "Zobrazeno · 18"},
  "rec": "Nahrávání",
  "outro": ["Ze střídačky až k hráčům.", "Ještě ten večer."],
  "end": ("Pro iPad a iPhone · Brzy v App Storu", "Živé klipy · Kreslení · Rozbor s hlasem · Sdílení přes iCloud · Bez registrace"),
  "credit": "Záběry: Jiří Zelenka a Pohled 111, CC BY-SA 4.0, Wikimedia Commons · Hudba: vlastní",
 },
 "en": {
  "hook": ["A goal you didn’t have to concede.", "Your player has no idea what went wrong.", "Show them. Right now."],
  "tagline": "Video analysis from the bench to the meeting",
  "camera": ("6:40 PM", "Before the game", "iPhone in the stands. iPad on the bench.", "A parent, a friend or a tripod films. No cables, no internet."),
  "live": ("7:27 PM", "2nd period", "One tap. The last 30 seconds.", "The clip plays on the iPad before the player is back on the bench. The match keeps recording."),
  "draw": ("7:28 PM", "The bench", "Don’t say it. Show it.", "An arrow, a circle, slow motion. Ten seconds and they get it."),
  "spotlight": ("7:29 PM", "The bench", "Everyone knows who you mean.", "Tap a player and the light follows them."),
  "share": ("9:10 PM", "After the game", "Your whole staff has the video. Now.", "Match, clips and drawings through the team’s iCloud. No server, no uploading to the web."),
  "record": ("10:00 PM", "Analysis", "Record your analysis, voice included.", "Play, pause, draw and talk. You get a video like an analyst’s."),
  "players": ("10:15 PM", "Players", "On your players’ phones. Tonight.", "A plain MP4 for WhatsApp, Messenger or AirDrop. They don’t need the app."),
  "monday": ("Monday", "Practice"),
  "montage": ["Stats from your markers", "Tactics board", "Full-screen team meeting"],
  "coaches": ["Assistant", "Goalie coach", "Fitness coach"],
  "your_ipad": "Your iPad",
  "clip_title": "Clip 7:27 PM · Final",
  "received": "Received",
  "chat": {"group": "First team · players", "members": "18 members", "coach": "Coach",
           "caption": "2nd period breakdown. Watch it before practice.",
           "replies": [("Jake #12", "Got it. Next time I’ll pass into the run."), ("Ollie #8", "Thanks, coach!")],
           "seen": "Seen by 18"},
  "rec": "Recording",
  "outro": ["From the bench to your players.", "The same evening."],
  "end": ("For iPad and iPhone · Coming to the App Store", "Live clips · Drawing · Voice analysis · Sharing via iCloud · No sign-up"),
  "credit": "Footage: Jiří Zelenka and Pohled 111, CC BY-SA 4.0, Wikimedia Commons · Music: original",
 },
}[LANG]

BAR = 2.0
HOOK = 4 * BAR

# Story scenes: name, length, kind, recording, start (s), speed, zoom target, focus (x, y), tap (s, x, y)
STORY = [
    ("camera", 2 * BAR, "camera", "peer.mov", 10.0, 1.0, 1.06, (0.45, 0.45), None),
    ("live", 2 * BAR, "screen", "live.mov", 10.4, 1.0, 1.12, (0.62, 0.40), (2.3, 0.883, 0.139)),
    ("draw", 2 * BAR, "screen", "draw.mov", 4.4, 1.2, 1.25, (0.55, 0.55), None),
    ("spotlight", 2 * BAR, "screen", "spotlight.mov", 9.6, 1.25, 1.18, (0.45, 0.55), None),
    ("share", 2 * BAR, "share", None, 0, 1.0, 1.0, None, None),
    ("record", 2 * BAR, "record", "record.mov", 4.6, 1.6, 1.08, (0.5, 0.4), None),
    ("players", 3 * BAR, "players", "analysis.mp4", 2.0, 1.0, 1.0, None, None),
]
# Monday: a card and quick cuts of one beat pair each, full-screen app
MONTAGE = [("stats.mov", 2.8, (0.5, 0.42)), ("board.mov", 4.6, (0.6, 0.48)),
           ("present.mov", 4.2, (0.5, 0.45))]
MONTAGE_ITEM = BAR / 2
MONDAY_CARD = BAR / 2
OUTRO_TEXT = 2 * BAR
END = 3 * BAR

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
            values.append({"Regular": 400, "Medium": 510, "Semibold": 590, "Bold": 700, "Heavy": 860}[weight])
        elif name.lower().startswith("width"): values.append(100)
        else: values.append(axis["default"])
    f.set_variation_by_axes(values)
    _fonts[key] = f
    return f

def clamp(x, a=0.0, b=1.0): return max(a, min(b, x))
def ease_out(x): x = clamp(x); return 1 - (1 - x) ** 3
def ease_in_out(x): x = clamp(x); return 3 * x * x - 2 * x * x * x
def back_out(x):
    x = clamp(x); c = 1.6
    return 1 + (c + 1) * (x - 1) ** 3 + c * (x - 1) ** 2
def lerp(a, b, t): return a + (b - a) * t

def wrap(text, f, width):
    d = ImageDraw.Draw(Image.new("L", (1, 1)))
    lines, line = [], ""
    words = text.split()
    # Czech typography: a one-letter preposition never ends a line.
    merged = []
    for word in words:
        if merged and len(merged[-1]) == 1 and merged[-1].lower() in "vkszouai":
            merged[-1] += "\u00a0" + word
        else:
            merged.append(word)
    for word in merged:
        test = (line + " " + word).strip()
        if d.textlength(test, font=f) <= width: line = test
        else: lines.append(line); line = word
    if line: lines.append(line)
    return lines

def rounded_mask(w, h, r):
    m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
    return m

def faded(mask, a):
    return mask if a >= 1 else Image.eval(mask, lambda v: int(v * a))

def text_layer(size):
    return Image.new("RGBA", size, (0, 0, 0, 0))

def draw_words(layer, x, y, lines, f, fill, t, start, stagger=0.05, rise=34, line_h=None, align="left", width=0):
    """Words fade and rise in one after another."""
    d = ImageDraw.Draw(layer)
    line_h = line_h or int(f.size * 1.16)
    k = 0
    for line in lines:
        words = line.split(" ")
        lx = x if align == "left" else x + (width - d.textlength(line, font=f)) / 2
        for w in words:
            p = ease_out((t - start - k * stagger) / 0.38)
            if p > 0:
                d.text((lx, y + rise * (1 - p)), w, font=f, fill=fill + (int(255 * p),))
            lx += d.textlength(w + " ", font=f)
            k += 1
        y += line_h
    return y

class Source:
    """Streams frames of a recording as RGB images, at a given speed, holding the last frame."""
    def __init__(self, path, start, speed, size, vf_pre=""):
        w, h = size
        vf = f"{vf_pre}scale={w}:{h}:flags=lanczos,setpts=(PTS-STARTPTS)/{speed},fps={FPS},tpad=stop_mode=clone:stop_duration=30"
        self.size, self.n = size, w * h * 3
        self.p = subprocess.Popen(["ffmpeg", "-v", "error", "-ss", str(start), "-i", path, "-vf", vf,
                                   "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE)
    def next(self):
        buf = self.p.stdout.read(self.n)
        return Image.frombuffer("RGB", self.size, buf, "raw", "RGB", 0, 1)
    def close(self):
        self.p.kill(); self.p.wait()

PORTRAIT = {"record.mov"}   # recorded with the app upright (iPad held in portrait)

def screen_source(name, start, speed, size):
    """Simulator recordings are portrait; the app runs in landscape unless listed in PORTRAIT."""
    path = f"{RAW}/{name}"
    turn = name.endswith(".mov") and name not in PORTRAIT
    return Source(path, start, speed, size, "transpose=1," if turn else "")

def zoom_crop(img, z, focus, out_size):
    """Crops the frame z× around focus and scales it to out_size (a slow camera move)."""
    w, h = img.size
    cw, ch = w / z, h / z
    cx = clamp(focus[0] * w, cw / 2, w - cw / 2); cy = clamp(focus[1] * h, ch / 2, h - ch / 2)
    box = (cx - cw / 2, cy - ch / 2, cx + cw / 2, cy + ch / 2)
    return img.resize(out_size, Image.LANCZOS, box=box)

def zoomed_point(p, z, focus, size):
    w, h = size; cw, ch = w / z, h / z
    cx = clamp(focus[0] * w, cw / 2, w - cw / 2); cy = clamp(focus[1] * h, ch / 2, h - ch / 2)
    return ((p[0] * w - (cx - cw / 2)) / cw, (p[1] * h - (cy - ch / 2)) / ch)

def tap_ripple(img, t, at, pos, rect):
    """A finger tap marker: a filled dot and an expanding ring."""
    u = t - at
    if not (0 <= u < 0.7): return
    x0, y0, w, h = rect
    cx, cy = x0 + pos[0] * w, y0 + pos[1] * h
    d = ImageDraw.Draw(img, "RGBA")
    r = 26 + 70 * ease_out(u / 0.7)
    a = int(220 * (1 - u / 0.7))
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(255, 255, 255, a), width=5)
    if u < 0.35:
        d.ellipse((cx - 24, cy - 24, cx + 24, cy + 24), fill=(255, 255, 255, int(150 * (1 - u / 0.35))))

def darken(img, amount):
    return Image.blend(img, Image.new("RGB", img.size, (0, 0, 0)), amount)

def flash(img, t, strength=0.18, length=0.1):
    """A short flash on the cut, on the beat."""
    if t < length:
        return Image.blend(img, Image.new("RGBA", img.size, (255, 255, 255, 255)), strength * (1 - t / length))
    return img

# --- writer --------------------------------------------------------------------
class Writer:
    def __init__(self, path, size, audio, audio_len, crf=17):
        self.size = size
        self.p = subprocess.Popen([
            "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{size[0]}x{size[1]}",
            "-r", str(FPS), "-i", "-", "-i", audio, "-map", "0:v", "-map", "1:a",
            "-c:v", "libx264", "-preset", "slow", "-crf", str(crf), "-profile:v", "high", "-level", "4.0",
            "-pix_fmt", "yuv420p", "-r", str(FPS), "-c:a", "aac", "-b:a", "256k", "-ar", "48000",
            "-af", f"afade=t=out:st={audio_len - 1.2:.2f}:d=1.2", "-t", f"{audio_len:.3f}",
            "-movflags", "+faststart", path], stdin=subprocess.PIPE)
        self.frames = 0
    def write(self, img):
        self.p.stdin.write(img.convert("RGB").tobytes()); self.frames += 1
    def close(self):
        self.p.stdin.close(); self.p.wait()

def music(path, length, drop, outro):
    own = os.environ.get("MUSIC")
    if own: return own
    subprocess.run([sys.executable, os.path.join(HERE, "music.py"), path, str(length), str(drop), str(outro)], check=True)
    return path

# --- promo layout 1920x1080 ----------------------------------------------------
W, H = 1920, 1080
SCREEN_W, SCREEN_H = 1120, 840          # the iPad screen, 4:3
BEZEL = 20
DEV_W, DEV_H = SCREEN_W + 2 * BEZEL, SCREEN_H + 2 * BEZEL
MARGIN, GAP = 92, 72
DEV_Y = (H - DEV_H) // 2
COL_W = W - DEV_W - 2 * MARGIN - GAP + 24
ICON_IMG = Image.open(ICON).convert("RGBA")
_masks = {}
def mask(w, h, r):
    key = (w, h, r)
    if key not in _masks: _masks[key] = rounded_mask(w, h, r)
    return _masks[key]

def layout(side):
    """Device on the right (side=1) or the left (side=-1); returns device x and text x."""
    if side > 0:
        return W - MARGIN - DEV_W + 24, MARGIN
    return MARGIN - 24, MARGIN - 24 + DEV_W + GAP

def ipad(img, screen, x, y, a=1.0, size=None):
    """An iPad: dark body with a thin bezel and the screen inside."""
    sw, sh = size or (SCREEN_W, SCREEN_H)
    b = max(8, int(BEZEL * max(sw, sh) / SCREEN_W))
    body = Image.new("RGBA", (sw + 2 * b, sh + 2 * b), (30, 30, 33, 255))
    img.paste(Image.new("RGBA", (sw + 2 * b + 4, sh + 2 * b + 4), LINE + (255,)), (x - 2, y - 2),
              faded(mask(sw + 2 * b + 4, sh + 2 * b + 4, b + 34), a))
    img.paste(body, (x, y), faded(mask(sw + 2 * b, sh + 2 * b, b + 32), a))
    if screen is not None:
        img.paste(screen, (x + b, y + b), faded(mask(sw, sh, 30), a))
    return x + b, y + b

def iphone(img, screen, x, y, a=1.0):
    """An iPhone in portrait or landscape depending on the screen."""
    sw, sh = screen.size
    b = 14
    img.paste(Image.new("RGBA", (sw + 2 * b + 4, sh + 2 * b + 4), LINE + (255,)), (x - 2, y - 2),
              faded(mask(sw + 2 * b + 4, sh + 2 * b + 4, 64), a))
    img.paste(Image.new("RGBA", (sw + 2 * b, sh + 2 * b), (30, 30, 33, 255)), (x, y), faded(mask(sw + 2 * b, sh + 2 * b, 62), a))
    img.paste(screen, (x + b, y + b), faded(mask(sw, sh, 50), a))

def chapter_text(layer, x, y, t, name, width):
    """Time of day, chapter, headline and the line below."""
    time, chapter, title, sub = TEXT[name]
    d = ImageDraw.Draw(layer)
    kp = ease_out((t - 0.05) / 0.4)
    ftime = font(64, "Heavy")
    d.text((x, y + 24 * (1 - kp)), time, font=ftime, fill=ACCENT + (int(255 * kp),))
    tw = d.textlength(time, font=ftime)
    fch = font(26, "Semibold")
    cp = ease_out((t - 0.18) / 0.4)
    d.text((x + tw + 22, y + 32 + 14 * (1 - cp)), chapter.upper(), font=fch, fill=GREY + (int(255 * cp),))
    y += 112
    ft = font(70, "Bold")
    y = draw_words(layer, x, y, wrap(title, ft, width), ft, WHITE, t, 0.2, stagger=0.055, line_h=82)
    y += 28
    fs = font(31)
    sp = ease_out((t - 0.8) / 0.5)
    for line in wrap(sub, fs, width):
        d.text((x, y + 14 * (1 - sp)), line, font=fs, fill=GREY + (int(255 * sp),)); y += 44
    return y

def timeline(layer, t_global, total):
    """A thin day timeline at the bottom: how far the story is."""
    d = ImageDraw.Draw(layer)
    y = H - 46
    d.rectangle((MARGIN, y, W - MARGIN, y + 2), fill=(44, 44, 48, 255))
    p = clamp((t_global - HOOK) / (total - HOOK))
    d.rectangle((MARGIN, y, MARGIN + int((W - 2 * MARGIN) * p), y + 2), fill=ACCENT + (255,))

def base(t, side, name, extra_y=0):
    img = Image.new("RGBA", (W, H), BG + (255,))
    dev_x, text_x = layout(side)
    p = ease_out(t / 0.45)
    dx = int(side * 110 * (1 - p))
    return img, dev_x + dx, text_x, p

def text_y(name, width):
    """Centres the text block vertically."""
    _, _, title, sub = TEXT[name]
    lines = len(wrap(title, font(70, "Bold"), width)) * 82 + 28 + len(wrap(sub, font(31), width)) * 44
    return (H - (112 + lines)) // 2 - 10

# --- scenes --------------------------------------------------------------------
def render_hook(writer):
    src = Source(BENCH, 0.0, 0.85, (W, H))
    for i in range(int(HOOK * FPS)):
        t = i / FPS
        frame = zoom_crop(src.next(), 1.04 + 0.08 * t / HOOK, (0.5, 0.6), (W, H))
        line = min(int(t // BAR), 3)
        u = t - line * BAR
        if line < 3:
            img = darken(frame, 0.5 + 0.08 * line).convert("RGBA")
            layer = text_layer((W, H))
            f = font(112, "Bold")
            lines = wrap(TEXT["hook"][line], f, W - 300)
            y = (H - len(lines) * 130) // 2
            draw_words(layer, 0, y, lines, f, ACCENT if line == 2 else WHITE, u, 0.0, stagger=0.07, align="center", width=W, line_h=130)
            img.alpha_composite(layer)
        else:
            img = darken(frame, 0.66 + 0.3 * ease_out(u / 0.4)).convert("RGBA")
            logo(img, u, 400, tagline=TEXT["tagline"])
        writer.write(img)
    src.close()

def logo(img, t, cy, size=200, tagline=None):
    p = back_out(t / 0.55)
    s = max(1, int(size * (0.6 + 0.4 * p)))
    if t > 0:
        icon = ICON_IMG.resize((s, s), Image.LANCZOS)
        img.paste(icon, ((W - s) // 2, cy - s // 2), faded(rounded_mask(s, s, int(s * 0.225)), clamp(t / 0.2)))
    layer = text_layer(img.size)
    draw_words(layer, 0, cy + size // 2 + 34, ["Coachframe"], font(104, "Bold"), WHITE, t, 0.18, align="center", width=W, rise=24)
    if tagline:
        draw_words(layer, 0, cy + size // 2 + 168, [tagline], font(40, "Medium"), ACCENT, t, 0.35, stagger=0.04, align="center", width=W, rise=18)
    img.alpha_composite(layer)

def render_screen_scene(writer, spec, side, t0, total):
    """A recording of the app in an iPad next to the chapter text."""
    name, length, kind, rec, start, speed, zmax, focus, tap = spec
    upright = rec in PORTRAIT
    big = (1200, 1600) if upright else (1600, 1200)
    scr_size = (705, 940) if upright else (SCREEN_W, SCREEN_H)
    src = screen_source(rec, start, speed, big)
    phone_src = None
    if kind == "camera":
        pw = 520; ph = round(pw * 1320 / 2868)
        phone_src = Source(f"{RAW}/phone.mov", start, speed, (pw, ph), "transpose=2,")
    dev_x0, text_x = layout(side)
    ty = text_y(name, COL_W) - (150 if kind == "camera" else 0)
    for i in range(int(length * FPS)):
        t = i / FPS
        frame = src.next()
        z = 1 + (zmax - 1) * ease_in_out((t - 0.4) / (length - 0.4))
        screen = zoom_crop(frame, z, focus, scr_size)
        img, dev_x, _, p = base(t, side, name)
        dx_off = (DEV_W - scr_size[0] - 2 * BEZEL) // 2 if upright else 0
        dev_y = (H - scr_size[1]) // 2 - BEZEL - 10 if upright else DEV_Y
        sx, sy = ipad(img, screen, dev_x + dx_off, dev_y, p, size=scr_size)
        if tap:
            tx, ty_ = zoomed_point(tap[1:], z, focus, big)
            tap_ripple(img, t, tap[0], (tx, ty_), (sx, sy, *scr_size))
        if kind == "record":
            rec_badge(img, t, sx + (scr_size[0] - 430) // 2 - 28, sy + scr_size[1] - SCREEN_H - 40)
        layer = text_layer((W, H))
        chapter_text(layer, text_x, ty, t, name, COL_W)
        if phone_src is not None:
            phone = phone_src.next()
            pp = ease_out((t - 0.5) / 0.45)
            if pp > 0:
                iphone(img, phone, text_x - 4, H - phone.size[1] - 150 + int(60 * (1 - pp)), pp)
                signal(layer, t, (text_x + phone.size[0] + 40, H - phone.size[1] // 2 - 130), (sx + 60, sy + SCREEN_H * 0.62))
        timeline(layer, t0 + t, total)
        img.alpha_composite(layer)
        writer.write(flash(img, t))
    src.close()
    if phone_src: phone_src.close()

def signal(layer, t, a, b):
    """Dots travelling from the phone to the iPad: the picture going over the air."""
    d = ImageDraw.Draw(layer)
    if t < 0.9: return
    for k in range(7):
        u = ((t * 0.9 + k / 7) % 1.0)
        x, y = lerp(a[0], b[0], u), lerp(a[1], b[1], u) - 70 * (4 * u * (1 - u))
        al = int(255 * min(1, (t - 0.9) / 0.4) * (1 - abs(u - 0.5) * 1.2))
        d.ellipse((x - 6, y - 6, x + 6, y + 6), fill=ACCENT + (max(0, al),))

def rec_badge(img, t, sx, sy):
    """Recording state over the screen: red dot, time and the coach's voice level."""
    p = ease_out((t - 0.3) / 0.4)
    if p <= 0: return
    d = ImageDraw.Draw(img, "RGBA")
    x, y = sx + 28, sy + SCREEN_H - 110 + int(20 * (1 - p))
    w, h = 430, 74
    d.rounded_rectangle((x, y, x + w, y + h), radius=18, fill=(14, 14, 16, int(235 * p)), outline=LINE + (int(255 * p),), width=2)
    blink = 0.55 + 0.45 * (1 if (t * 2) % 1 < 0.6 else 0)
    d.ellipse((x + 24, y + 25, x + 48, y + 49), fill=RED + (int(255 * p * blink),))
    secs = int(3 + t * 1.5)
    d.text((x + 64, y + 18), f"{TEXT['rec']}  0:{secs:02d}", font=font(28, "Semibold"), fill=WHITE + (int(255 * p),))
    # voice level: bars that move like speech
    import math
    for k in range(9):
        lvl = 0.25 + 0.75 * abs(math.sin(t * 7.3 + k * 1.7) * math.sin(t * 2.1 + k * 0.6))
        bh = int(8 + 34 * lvl)
        bx = x + w - 30 - (8 - k) * 12
        d.rounded_rectangle((bx, y + h // 2 - bh // 2, bx + 6, y + h // 2 + bh // 2), radius=3, fill=WHITE + (int(220 * p),))

def frame_cover(img, size):
    """Fills size with img (crop, keep aspect)."""
    w, h = img.size; tw, th = size
    s = max(tw / w, th / h)
    nw, nh = int(w * s + 0.5), int(h * s + 0.5)
    r = img.resize((nw, nh), Image.LANCZOS)
    return r.crop(((nw - tw) // 2, (nh - th) // 2, (nw - tw) // 2 + tw, (nh - th) // 2 + th))

def video_tile(frame, w, h, title, sub, a=1.0):
    """A library tile like in the app: video, then title and subtitle under it."""
    tile = Image.new("RGBA", (w, h + 74), (0, 0, 0, 0))
    vid = frame_cover(frame, (w, h)).convert("RGBA")
    tile.paste(vid, (0, 0), rounded_mask(w, h, 14))
    d = ImageDraw.Draw(tile)
    d.text((2, h + 12), title, font=font(24, "Semibold"), fill=WHITE + (255,))
    d.text((2, h + 44), sub, font=font(20), fill=GREY + (255,))
    if a < 1: tile.putalpha(Image.eval(tile.getchannel("A"), lambda v: int(v * a)))
    return tile

def cloud(d, cx, cy, s, fill):
    for ox, oy, r in ((-0.42, 0.12, 0.34), (0.0, -0.12, 0.46), (0.42, 0.1, 0.36)):
        d.ellipse((cx + (ox - r) * s, cy + (oy - r) * s, cx + (ox + r) * s, cy + (oy + r) * s), fill=fill)
    d.rounded_rectangle((cx - 0.76 * s, cy, cx + 0.78 * s, cy + 0.46 * s), radius=int(0.23 * s), fill=fill)

def render_share(writer, spec, side, t0, total):
    """The clip leaves the coach's iPad and lands on the staff's devices through iCloud."""
    name, length = spec[0], spec[1]
    src = Source(FOOTAGE, 6.0, 1.0, (960, 540))
    dev_x0, text_x = layout(side)
    ty = text_y(name, COL_W)
    region_x = dev_x0
    big_w, big_h = 600, 450
    bx, by = region_x + 10, DEV_Y + (DEV_H - big_h) // 2 - 30
    small = (300, 225)
    tx = region_x + DEV_W - small[0] - 40
    targets = [(tx, DEV_Y + 10 + k * (small[1] + 80)) for k in range(3)]
    cx, cy = (bx + big_w + tx) // 2 + 30, DEV_Y + DEV_H // 2 - 30
    for i in range(int(length * FPS)):
        t = i / FPS
        frame = src.next()
        img, dev_x, _, p = base(t, side, name)
        shift = dev_x - dev_x0
        d = ImageDraw.Draw(img, "RGBA")
        # the coach's iPad with the library tile
        screen = Image.new("RGBA", (big_w, big_h), (16, 16, 18, 255))
        tile = video_tile(frame, big_w - 80, int((big_w - 80) * 9 / 16), TEXT["clip_title"], TEXT["your_ipad"])
        screen.alpha_composite(tile, (40, 40))
        sx, sy = ipad(img, screen, bx + shift, by, p, size=(big_w, big_h))
        d.text((bx + shift + 12, by + big_h + 46), TEXT["your_ipad"], font=font(26, "Semibold"), fill=GREY + (int(255 * p),))
        # iCloud in the middle
        cp = back_out((t - 0.35) / 0.4)
        if cp > 0:
            cloud(d, cx + shift, cy, 70 * cp, (58, 58, 62, 255))
            cloud(d, cx + shift, cy, 62 * cp, (32, 32, 36, 255))
            fl = font(22, "Semibold")
            d.text((cx + shift - d.textlength("iCloud", font=fl) / 2, cy + 52), "iCloud", font=fl, fill=GREY + (int(255 * clamp(cp)),))
        # packets: iPad -> cloud -> each coach, along faint paths
        start_pt = (bx + shift + big_w + 30, by + big_h * 0.45)
        lp = int(90 * ease_out((t - 0.4) / 0.5))
        if lp > 0:
            d.line([start_pt, (cx + shift - 60, cy)], fill=(70, 70, 76, lp), width=2)
            for gx, gy in targets:
                d.line([(cx + shift + 60, cy), (gx + shift - 10, gy + small[1] / 2)], fill=(70, 70, 76, lp), width=2)
        for k in range(5):
            u = (t - 0.6 - k * 0.08) / 0.5
            if 0 < u < 1:
                x = lerp(start_pt[0], cx + shift - 60, ease_in_out(u)); y = lerp(start_pt[1], cy, ease_in_out(u))
                d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=ACCENT + (230,))
        for j, (gx, gy) in enumerate(targets):
            arrive = 1.35 + j * 0.22
            for k in range(4):
                u = (t - 1.0 - j * 0.22 - k * 0.07) / 0.45
                if 0 < u < 1:
                    x = lerp(cx + shift + 60, gx + shift - 10, ease_in_out(u)); y = lerp(cy, gy + small[1] / 2, ease_in_out(u))
                    d.ellipse((x - 6, y - 6, x + 6, y + 6), fill=ACCENT + (230,))
            gp = ease_out((t - 0.2 - j * 0.1) / 0.4)
            scr = Image.new("RGBA", small, (16, 16, 18, 255))
            got = ease_out((t - arrive) / 0.35)
            if got > 0:
                v = frame_cover(frame, (small[0] - 32, int((small[0] - 32) * 9 / 16))).convert("RGBA")
                v.putalpha(int(255 * got))
                scr.alpha_composite(v, (16, 16))
                sd = ImageDraw.Draw(scr)
                sd.text((18, 16 + v.size[1] + 12), TEXT["clip_title"], font=font(17, "Semibold"), fill=WHITE + (int(255 * got),))
            else:
                sd = ImageDraw.Draw(scr)
                for row in range(2):
                    sd.rounded_rectangle((16, 16 + row * 90, small[0] - 16, 90 + row * 90), radius=8, fill=(34, 34, 38, 255))
            ix, iy = ipad(img, scr, gx + shift, gy, gp, size=small)
            if got > 0:
                bp = back_out((t - arrive - 0.15) / 0.35)
                if bp > 0:
                    r = 20 * bp
                    ccx, ccy = ix + small[0] - 6, iy + 6
                    d.ellipse((ccx - r, ccy - r, ccx + r, ccy + r), fill=ACCENT + (255,))
                    if bp > 0.6:
                        d.line([(ccx - 9, ccy), (ccx - 2, ccy + 7), (ccx + 10, ccy - 7)], fill=(0, 0, 0, 255), width=4)
            d.text((gx + shift + 6, gy + small[1] + 26), TEXT["coaches"][j], font=font(22, "Semibold"), fill=GREY + (int(255 * gp),))
        layer = text_layer((W, H))
        chapter_text(layer, text_x, ty, t, name, COL_W)
        timeline(layer, t0 + t, total)
        img.alpha_composite(layer)
        writer.write(flash(img, t))
    src.close()

def render_players(writer, spec, side, t0, total):
    """A players' group chat on an iPhone: the analysis arrives and plays, the players reply."""
    name, length, kind, rec, start = spec[:5]
    chat = TEXT["chat"]
    PW, PH = 500, 980
    vw = 440; vh = vw * 9 // 16
    src = Source(f"{RAW}/{rec}", start, 1.0, (vw * 2, vh * 2))
    dev_x0, text_x = layout(side)
    ty = text_y(name, COL_W)
    px0 = dev_x0 + (DEV_W - PW) // 2 - 14
    py = (H - PH) // 2 - 14
    fname, fbody, fsmall = font(21, "Semibold"), font(26), font(20)
    for i in range(int(length * FPS)):
        t = i / FPS
        frame = src.next() if t > 0.6 else None
        img, dev_x, _, p = base(t, side, name)
        px = px0 + (dev_x - dev_x0)
        scr = Image.new("RGBA", (PW, PH), (0, 0, 0, 255))
        d = ImageDraw.Draw(scr)
        # header
        d.rectangle((0, 0, PW, 150), fill=(20, 20, 22, 255))
        d.text((24, 22), "22:15", font=font(20, "Semibold"), fill=WHITE + (255,))
        d.ellipse((24, 76, 76, 128), fill=(48, 48, 52, 255))
        d.text((50 - d.textlength("A", font=font(26, "Bold")) / 2, 86), "A" if LANG == "cs" else "F", font=font(26, "Bold"), fill=WHITE + (255,))
        d.text((92, 78), chat["group"], font=font(24, "Semibold"), fill=WHITE + (255,))
        d.text((92, 110), chat["members"], font=fsmall, fill=GREY + (255,))
        d.line((0, 150, PW, 150), fill=LINE + (255,), width=1)
        y = 250
        # the coach's message with the video
        mp = ease_out((t - 0.35) / 0.4)
        if mp > 0:
            bw = vw + 24
            cap = wrap(chat["caption"], fbody, bw - 28)
            bh = 38 + vh + 18 + len(cap) * 34 + 16
            bx, by = PW - bw - 18, y + int(40 * (1 - mp))
            bubble = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
            bd = ImageDraw.Draw(bubble)
            bd.rounded_rectangle((0, 0, bw - 1, bh - 1), radius=22, fill=(44, 46, 50, 255))
            bd.text((14, 8), chat["coach"], font=fname, fill=ACCENT + (255,))
            if frame is not None:
                v = frame.resize((vw, vh), Image.LANCZOS).convert("RGBA")
                bubble.paste(v, (12, 36), rounded_mask(vw, vh, 14))
                pr = clamp((t - 0.6) / 15.3)
                bd.rectangle((24, 36 + vh - 14, 24 + int((vw - 24) * pr), 36 + vh - 10), fill=WHITE + (230,))
            else:
                bd.rounded_rectangle((12, 36, 12 + vw, 36 + vh), radius=14, fill=(20, 20, 22, 255))
            cy = 36 + vh + 14
            for line in cap:
                bd.text((14, cy), line, font=fbody, fill=WHITE + (255,)); cy += 34
            bubble.putalpha(Image.eval(bubble.getchannel("A"), lambda v_: int(v_ * mp)))
            scr.alpha_composite(bubble, (bx, by))
            y += bh + 22
        # replies
        for k, (who, msg) in enumerate(chat["replies"]):
            rp = ease_out((t - 2.2 - k * 1.1) / 0.4)
            if rp <= 0: continue
            lines = wrap(msg, fbody, 340)
            bw = max(d.textlength(l, font=fbody) for l in lines) + 30
            bw = max(bw, d.textlength(who, font=fname) + 30)
            bh = 42 + len(lines) * 34 + 12
            bubble = Image.new("RGBA", (int(bw), bh), (0, 0, 0, 0))
            bd = ImageDraw.Draw(bubble)
            bd.rounded_rectangle((0, 0, int(bw) - 1, bh - 1), radius=22, fill=(30, 30, 34, 255))
            bd.text((15, 9), who, font=fname, fill=GREY + (255,))
            cy = 40
            for line in lines:
                bd.text((15, cy), line, font=fbody, fill=WHITE + (255,)); cy += 34
            bubble.putalpha(Image.eval(bubble.getchannel("A"), lambda v_: int(v_ * rp)))
            scr.alpha_composite(bubble, (18, y + int(30 * (1 - rp))))
            y += bh + 16
        sp = ease_out((t - 4.6) / 0.4)
        if sp > 0:
            d.text((PW - 20 - d.textlength(chat["seen"], font=fsmall), y + 4), chat["seen"], font=fsmall, fill=GREY + (int(255 * sp),))
        iphone(img, scr, px, py, p)
        layer = text_layer((W, H))
        chapter_text(layer, text_x, ty, t, name, COL_W)
        timeline(layer, t0 + t, total)
        img.alpha_composite(layer)
        writer.write(flash(img, t))
    src.close()

def render_monday(writer, t0, total):
    """'Monday · Practice' card, then quick full-screen cuts of the rest of the app."""
    time, chapter = TEXT["monday"]
    for i in range(int(MONDAY_CARD * FPS)):
        t = i / FPS
        img = Image.new("RGBA", (W, H), BG + (255,))
        layer = text_layer((W, H))
        draw_words(layer, 0, 400, [time], font(130, "Heavy"), ACCENT, t, 0.0, align="center", width=W, rise=30)
        draw_words(layer, 0, 560, [chapter.upper()], font(34, "Semibold"), GREY, t, 0.15, align="center", width=W, rise=16)
        timeline(layer, t0 + t, total)
        img.alpha_composite(layer)
        writer.write(flash(img, t))
    t0 += MONDAY_CARD
    for k, (rec, start, focus) in enumerate(MONTAGE):
        src = screen_source(rec, start, 1.0, (1600, 1200))
        for i in range(int(MONTAGE_ITEM * FPS)):
            t = i / FPS
            frame = src.next()
            screen = zoom_crop(frame, 1.02 + 0.06 * t / MONTAGE_ITEM, focus, (1440, 1080))
            img = Image.new("RGBA", (W, H), BG + (255,))
            img.paste(screen, (240, 0))
            # a dark band for the label
            band = Image.new("RGBA", (W, 200), (0, 0, 0, 0))
            bd = ImageDraw.Draw(band)
            for row in range(200):
                bd.line((0, row, W, row), fill=(0, 0, 0, int(210 * row / 200)))
            img.alpha_composite(band, (0, H - 200))
            layer = text_layer((W, H))
            draw_words(layer, 0, H - 150, [TEXT["montage"][k]], font(64, "Bold"), WHITE, t, 0.0, stagger=0.04, align="center", width=W, rise=20)
            timeline(layer, t0 + k * MONTAGE_ITEM + t, total)
            img.alpha_composite(layer)
            writer.write(flash(img, t, 0.25, 0.08))
        src.close()

def render_outro(writer):
    src = Source(HANDSHAKE, 34.0, 1.0, (W, H))
    n = int((OUTRO_TEXT + END) * FPS)
    for i in range(n):
        t = i / FPS
        frame = src.next()
        if t < OUTRO_TEXT:
            img = darken(zoom_crop(frame, 1.06 + 0.05 * t / OUTRO_TEXT, (0.5, 0.55), (W, H)), 0.58).convert("RGBA")
            layer = text_layer((W, H))
            f = font(112, "Bold")
            y = draw_words(layer, 0, 370, [TEXT["outro"][0]], f, WHITE, t, 0.0, stagger=0.07, align="center", width=W)
            draw_words(layer, 0, y + 10, [TEXT["outro"][1]], f, ACCENT, t, 1.0, stagger=0.1, align="center", width=W)
            img.alpha_composite(layer)
            img = flash(img, t)
        else:
            u = t - OUTRO_TEXT
            img = Image.new("RGBA", (W, H), BG + (255,))
            logo(img, u, 330, size=210)
            layer = text_layer((W, H))
            d = ImageDraw.Draw(layer)
            y = 330 + 105 + 170
            draw_words(layer, 0, y, [TEXT["end"][0]], font(40, "Semibold"), ACCENT, u, 0.5, stagger=0.03, align="center", width=W, rise=16)
            draw_words(layer, 0, y + 64, [TEXT["end"][1]], font(30), GREY, u, 0.9, stagger=0.02, align="center", width=W, rise=12)
            draw_words(layer, 0, y + 128, ["m1ko20.github.io/coachframe"], font(30, "Medium"), WHITE, u, 1.3, align="center", width=W, rise=12)
            fc = font(22)
            cp = ease_out((u - 1.5) / 0.6)
            d.text(((W - d.textlength(TEXT["credit"], font=fc)) / 2, H - 64), TEXT["credit"], font=fc, fill=(120, 120, 124, int(255 * cp)))
            img.alpha_composite(layer)
            end = OUTRO_TEXT + END
            if t > end - 0.8:
                img = Image.blend(img, Image.new("RGBA", img.size, (0, 0, 0, 255)), ease_in_out((t - (end - 0.8)) / 0.8))
        writer.write(img)
    src.close()

# --- promo ---------------------------------------------------------------------
story_len = sum(s[1] for s in STORY)
monday_len = MONDAY_CARD + len(MONTAGE) * MONTAGE_ITEM
total = HOOK + story_len + monday_len + OUTRO_TEXT + END
outro_at = HOOK + story_len + monday_len
ONLY = os.environ.get("ONLY")  # render one scene for checking: ONLY=share
if ONLY:
    spec = next(s for s in STORY if s[0] == ONLY)
    w = Writer(f"{TMP}/only-{ONLY}.mp4", (W, H), music(f"{TMP}/music-only.wav", spec[1], 0, spec[1]), spec[1])
    {"share": render_share, "players": render_players}.get(spec[2], render_screen_scene)(w, spec, 1, HOOK, total)
    w.close(); print(f"{TMP}/only-{ONLY}.mp4"); sys.exit()

track = music(f"{TMP}/music-promo.wav", total, HOOK, outro_at)
writer = Writer(f"{OUT}/coachframe-promo-{LANG}.mp4", (W, H), track, total)
render_hook(writer)
t0 = HOOK
for k, spec in enumerate(STORY):
    side = 1 if k % 2 == 0 else -1
    {"share": render_share, "players": render_players}.get(spec[2], render_screen_scene)(writer, spec, side, t0, total)
    t0 += spec[1]
    print(f"  {spec[0]}", flush=True)
render_monday(writer, t0, total)
render_outro(writer)
writer.close()
print(f"promo {total:.1f} s, {writer.frames} frames")

# --- App Store app preview: 1600x1200, 15-30 s, app screen only, same music -------
if LANG == "cs":
    PW_, PH_ = 1600, 1200
    PREVIEW = [s for s in STORY if s[2] == "screen"] + \
              [("stats", 2 * BAR, "screen", "stats.mov", 2.8, 1.0, 1.45, (0.5, 0.42), None),
               ("board", 2 * BAR, "screen", "board.mov", 4.6, 1.0, 1.22, (0.72, 0.48), None),
               ("present", 2 * BAR, "screen", "present.mov", 4.2, 1.0, 1.10, (0.5, 0.45), None)]
    plen = sum(s[1] for s in PREVIEW)
    ptrack = music(f"{TMP}/music-preview.wav", plen, 0.0, plen - 2 * BAR)
    pw = Writer(f"{OUT}/app-preview-ipad-13.mp4", (PW_, PH_), ptrack, plen, crf=15)
    for k, (name, length, kind, rec, start, speed, zmax, focus, tap) in enumerate(PREVIEW):
        src = screen_source(rec, start, speed, (PW_, PH_))
        for i in range(int(length * FPS)):
            t = i / FPS
            z = 1 + (zmax - 1) * 0.6 * ease_in_out((t - 0.4) / (length - 0.4))
            img = zoom_crop(src.next(), z, focus, (PW_, PH_)).convert("RGBA")
            if tap:
                tap_ripple(img, t, tap[0], zoomed_point(tap[1:], z, focus, (PW_, PH_)), (0, 0, PW_, PH_))
            if t < 0.12 and k > 0:
                img = Image.blend(img, Image.new("RGBA", img.size, (0, 0, 0, 255)), 0.5 * (1 - t / 0.12))
            pw.write(img)
        src.close()
    pw.close()
    print(f"preview {plen:.1f} s")
