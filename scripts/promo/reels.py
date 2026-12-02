"""Vertical Instagram Reels / TikTok / Shorts (1080x1920), one idea each, built from the same
simulator recordings as reel.py.

Made for the feed: the hook is on screen from the first frame, text sits in Meta's safe zone
(below the top 14 %, above the bottom 35 %, away from the right-hand buttons), captions are burnt
in (most people watch muted), cuts land on the beat and the end is short so the reel loops.

Usage: PROMO_DIR=... BENCH=... python3 reels.py <lang> [name ...]
writes $PROMO_DIR/out/reels/<name>-<lang>.mp4 and a cover <name>-<lang>-cover.png."""
import os, subprocess, sys
from PIL import Image, ImageDraw

import reel as R
from reel import (font, clamp, ease_out, back_out, rounded_mask, Source, Writer, drift, punch, flash,
                  darken, tap, chip, rec_badge, ACCENT, WHITE, GREY, LINE, BG, FPS, RAW, ICON_IMG,
                  LIVE_PANEL)

LANG = R.LANG
W, H = 1080, 1920
SAFE_TOP, SAFE_BOTTOM, SIDE = 280, 1250, 70     # text lives between these
OUT = f"{R.ROOT}/out/reels"
os.makedirs(OUT, exist_ok=True)

T = {
 "cs": {
  "a_hook": ["Dostali jste gól.", "Hráč netuší proč."],
  "a_tap": ["Jedno klepnutí.", "Posledních 30 sekund."],
  "a_open": ["Klip běží dřív,", "než si hráč sedne."],
  "a_draw": ["Nekřičte to.", "Nakreslete to."],
  "b_hook": ["POV: už nemusíte", "křičet ze střídačky."],
  "b_spot": ["Klepnete na hráče.", "Světlo ho sleduje."],
  "b_send": ["Pošlete to trenérovi,", "který pořád křičí."],
  "c_hook": ["Klipy ze zápasu", "se nastříhají samy."],
  "c_live": ["Během zápasu", "klepnete: Gól, Šance…"],
  "c_clips": ["Po zápase:", "každá akce = hotový klip."],
  "c_rec": ["Rozbor namluvíte", "rovnou do videa."],
  "c_share": ["Hráči ho mají", "ještě ten večer."],
  "c_team": ["Celý štáb", "přes iCloud."],
  "marks": ["Gól", "Šance"],
  "clip_ready": "Klip je připravený",
  "end": ["Videorozbor pro florbal", "iPad + iPhone · brzy v App Storu"],
  "covers": {"a": ["Posledních", "30 sekund", "na střídačce"],
             "b": ["Přestaňte", "křičet.", "Nakreslete to."],
             "c": ["Zápas skončil.", "Klipy jsou", "hotové."]},
 },
 "en": {
  "a_hook": ["You just conceded.", "Your player has no idea why."],
  "a_tap": ["One tap.", "The last 30 seconds."],
  "a_open": ["The clip plays before", "they sit down."],
  "a_draw": ["Don’t shout it.", "Draw it."],
  "b_hook": ["POV: you stopped", "yelling from the bench."],
  "b_spot": ["Tap a player.", "The light follows them."],
  "b_send": ["Send this to the coach", "who still yells."],
  "c_hook": ["Your game clips", "cut themselves."],
  "c_live": ["During the game", "tap: Goal, Chance…"],
  "c_clips": ["After the game:", "every play is a clip."],
  "c_rec": ["Talk your analysis", "right into the video."],
  "c_share": ["Your players have it", "the same evening."],
  "c_team": ["Your whole staff", "via iCloud."],
  "marks": ["Goal", "Chance"],
  "clip_ready": "Clip ready",
  "end": ["Video analysis for floorball", "iPad + iPhone · coming to the App Store"],
  "covers": {"a": ["The last", "30 seconds", "on the bench"],
             "b": ["Stop", "yelling.", "Draw it."],
             "c": ["Game over.", "Clips are", "ready."]},
 },
}[LANG]

# --- building blocks ---------------------------------------------------------------
def headline(img, t, lines, start=0.0, size=92, y=SAFE_TOP + 20, instant=False):
    """Two centred lines, white then volt; shrinks to fit. instant: readable on the first frame."""
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    s = size
    while max(d.textlength(l, font=font(s, "Heavy")) for l in lines) > W - 2 * SIDE: s -= 4
    for k, line in enumerate(lines):
        if instant and t < 0.6:
            d.text(((W - d.textlength(line, font=font(s, "Heavy"))) / 2, y + k * (s + 14)), line,
                   font=font(s, "Heavy"), fill=(WHITE if k == 0 else ACCENT) + (255,))
        else:
            R.words(layer, 0, y + k * (s + 14), line, font(s, "Heavy"), WHITE if k == 0 else ACCENT,
                    t, start + k * 0.25, stagger=0.05, rise=26, align="center", width=W)
    # soft shadow for footage behind
    sh = layer.copy()
    sh = Image.merge("RGBA", (*Image.new("RGB", sh.size, (0, 0, 0)).split(), sh.getchannel("A").point(lambda v: v // 2)))
    from PIL import ImageFilter
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(10)), (0, 4))
    img.alpha_composite(layer)

def canvas():
    return Image.new("RGBA", (W, H), BG + (255,))

# iPad upright on the canvas
DEV_SW, DEV_SH = 900, 1200
DEV_X, DEV_Y = (W - DEV_SW) // 2, 600
_dmask = rounded_mask(DEV_SW, DEV_SH, 34)
def device(img, screen, a=1.0, dy=0):
    b = 16
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((DEV_X - b - 2, DEV_Y + dy - b - 2, DEV_X + DEV_SW + b + 2, DEV_Y + dy + DEV_SH + b + 2), radius=52, fill=LINE + (255,))
    d.rounded_rectangle((DEV_X - b, DEV_Y + dy - b, DEV_X + DEV_SW + b, DEV_Y + dy + DEV_SH + b), radius=50, fill=(30, 30, 33, 255))
    img.paste(screen, (DEV_X, DEV_Y + dy), _dmask)

def dev_point(x, y):
    return DEV_X + x * DEV_SW / 2064, DEV_Y + y * DEV_SH / 2752

def dev_source(rec, start, speed=1.0):
    return Source(f"{RAW}/{rec}", start, speed, (DEV_SW, DEV_SH))

# the video of the analysis view, cropped to a tall band
BAND_W, BAND_H = W, 1060
BAND_Y = 590
def band_source(rec, start, speed, focus_x=0.6):
    x0, y0, x1, y1 = R.PLAYER_VIDEO
    ch = y1 - y0
    cw = round(ch * BAND_W / BAND_H)
    cx = clamp(x0 + focus_x * (x1 - x0), x0 + cw / 2, x1 - cw / 2)
    return Source(f"{RAW}/{rec}", start, speed, (BAND_W, BAND_H), (int(cx - cw / 2), y0, int(cx - cw / 2) + cw, y1))

def band(img, frame, t, length, zoom=(1.0, 1.08), focus=(0.5, 0.5)):
    f = drift(frame, t, length, *zoom, focus).convert("RGBA")
    # fade the band's top and bottom into the background
    m = Image.new("L", (BAND_W, BAND_H), 255)
    md = ImageDraw.Draw(m)
    for r in range(90):
        a = int(255 * r / 90)
        md.line((0, r, BAND_W, r), fill=a); md.line((0, BAND_H - 1 - r, BAND_W, BAND_H - 1 - r), fill=a)
    img.paste(f, (0, BAND_Y), m)

# --- zoomed parts of the iPad screen (readable on a phone) ----------------------------
def crop_source(rec, start, box, width, speed=1.0):
    x0, y0, x1, y1 = box
    h = round(width * (y1 - y0) / (x1 - x0))
    return Source(f"{RAW}/{rec}", start, speed, (width, h), box)

def card(img, frame, y, radius=26):
    """A piece of the app as a rounded card, centred."""
    w, h = frame.size
    x = (W - w) // 2
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((x - 3, y - 3, x + w + 3, y + h + 3), radius=radius + 3, fill=LINE + (255,))
    img.paste(frame, (x, y), rounded_mask(w, h, radius))
    return x, y

def scale_point(box, size, pos, pt):
    x0, y0, x1, y1 = box
    return pos[0] + (pt[0] - x0) / (x1 - x0) * size[0], pos[1] + (pt[1] - y0) / (y1 - y0) * size[1]

LIVE_BUTTONS = (1419, 200, 2064, 840)       # clip button, lengths and marker buttons
CLIP_GRID = (660, 150, 2064, 1300)
TEAM_VIEW = (640, 150, 2064, 1500)

class LiveView:
    """Live picture full width, the bench buttons under it (zoomed)."""
    def __init__(self, start):
        self.video = Source(f"{RAW}/live.mov", start, 1.0, (W, 608), R.LIVE_VIDEO)
        self.panel = crop_source("live.mov", start, LIVE_BUTTONS, 720)
    def draw(self, img, t):
        img.paste(self.video.next(), (0, 560))
        R.live_badge(img, t, 30, 580, R.TEXT["period"])
        self.pos = card(img, self.panel.next(), 1200)
    def point(self, pt):
        return scale_point(LIVE_BUTTONS, self.panel.size, self.pos, pt)

def bench_bg(src, t, length):
    """The bench footage filling the vertical frame."""
    f = src.next()
    return darken(drift(f, t, length, 1.0, 1.1, (0.5, 0.55)), 0.35).convert("RGBA")

def bench_source():
    # 1920x1080 -> a 9:16 crop from the middle, slightly right (the bench)
    return Source(R.BENCH, 0.3, 0.9, (W, H), (700, 0, 700 + 608, 1080))

def end_card(img, t, cta=None):
    p = back_out(t / 0.45)
    s = max(1, int(200 * (0.5 + 0.5 * p)))
    cy = 700
    icon = ICON_IMG.resize((s, s), Image.LANCZOS)
    img.paste(icon, ((W - s) // 2, cy - s // 2), rounded_mask(s, s, int(s * 0.225)))
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    R.words(layer, 0, cy + 130, "Coachframe", font(110, "Heavy"), WHITE, t, 0.1, align="center", width=W)
    R.words(layer, 0, cy + 270, T["end"][0], font(50, "Bold"), ACCENT, t, 0.3, stagger=0.04, align="center", width=W, rise=18)
    R.words(layer, 0, cy + 340, T["end"][1], font(36, "Medium"), GREY, t, 0.5, stagger=0.03, align="center", width=W, rise=14)
    img.alpha_composite(layer)
    if cta: headline(img, t, cta, 0.0, size=70, y=SAFE_TOP)

class Reel:
    def __init__(self, name, length):
        self.name, self.length = name, length
        music = f"{R.TMP}/reel-{name}-music.wav"
        # beat from the first frame, breakdown for the end card
        subprocess.run([sys.executable, os.path.join(R.HERE, "music.py"), music, str(length), "0.0", str(length - 1.6)],
                       check=True, capture_output=True)
        self.path = f"{OUT}/{name}-{LANG}.mp4"
        self.w = Writer(self.path, (W, H), music, length, fade=0.4)
    def write(self, img): self.w.write(img)
    def close(self):
        self.w.close()
        expected = int(self.length * FPS)
        if self.w.frames != expected: print(f"{self.name}: {self.w.frames} frames, expected {expected}")
        print(self.path)

def run(reel, parts):
    """parts: (length, draw(t, length) -> img); every part starts with a punch on the cut."""
    for n, (length, fn) in enumerate(parts):
        for i in range(int(round(length * FPS))):
            t = i / FPS
            img = fn(t, length)
            reel.write(img if n == 0 else flash(punch(img, t, 0.04), t, 0.18, 0.07))

# --- reels -------------------------------------------------------------------------------
def reel_a():
    """Posledních 30 s: a goal, one tap, the clip plays on the bench, drawn on."""
    r = Reel("a-posledni-30s", 12.0)
    bench = bench_source()
    live = LiveView(33.6)
    opened = Source(f"{RAW}/live.mov", 36.4, 1.0, (W, 608), R.PLAYER)
    draw = band_source("draw.mov", 4.6, 1.85, 0.62)
    def hook(t, L):
        img = bench_bg(bench, t, L)
        headline(img, t, T["a_hook"], instant=True, size=96, y=760)
        return img
    def tapping(t, L):
        img = canvas(); live.draw(img, t)
        tap(img, t, 1.45, live.point((1739, 284)))
        headline(img, t, T["a_tap"])
        return img
    def opening(t, L):
        img = canvas(); img.paste(drift(opened.next(), t, L, 1.0, 1.05), (0, 660))
        chip(img, t, 0.2, SIDE, 1330, T["clip_ready"])
        headline(img, t, T["a_open"])
        return img
    def drawing(t, L):
        img = canvas(); band(img, draw.next(), t, L, (1.0, 1.12), (0.55, 0.55))
        headline(img, t, T["a_draw"])
        return img
    def end(t, L):
        img = canvas(); end_card(img, t); return img
    run(r, [(2.0, hook), (3.0, tapping), (2.0, opening), (3.5, drawing), (1.5, end)])
    r.close()

def reel_b():
    """POV: you stopped yelling: drawing and the spotlight, ends with a 'send it' line."""
    r = Reel("b-nekricte", 9.5)
    draw = band_source("draw.mov", 4.4, 1.7, 0.62)
    spot = band_source("spotlight.mov", 9.7, 1.3, 0.35)
    def drawing(t, L):
        img = canvas(); band(img, draw.next(), t, L, (1.0, 1.12), (0.55, 0.55))
        headline(img, t, T["b_hook"], instant=True)
        return img
    def spotting(t, L):
        img = canvas(); band(img, spot.next(), t, L, (1.0, 1.1), (0.4, 0.6))
        headline(img, t, T["b_spot"])
        return img
    def end(t, L):
        img = canvas(); end_card(img, t, cta=T["b_send"]); return img
    run(r, [(4.5, drawing), (3.0, spotting), (2.0, end)])
    r.close()

def reel_c():
    """After the game it's done: markers, clips, voice, players, staff."""
    r = Reel("c-po-zapase", 14.0)
    live = LiveView(21.4)
    clips_end = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                                      f"{RAW}/clips.mov"], capture_output=True, text=True).stdout)
    clips = crop_source("clips.mov", max(0, clips_end - 1.4), CLIP_GRID, 1000)
    rec = band_source("record.mov", 9.6, 1.6, 0.6)
    share = crop_source("record.mov", 19.9, R.SHARE, W)
    team_end = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                                     f"{RAW}/team.mov"], capture_output=True, text=True).stdout)
    team = crop_source("team.mov", max(0, team_end - 0.5), TEAM_VIEW, 1000)
    def marking(t, L):
        img = canvas(); live.draw(img, t)
        tap(img, t, 1.45, live.point((1589, 655))); tap(img, t, 3.45, live.point((1589, 790)))
        chip(img, t, 1.5, SIDE, 1110, "+ " + T["marks"][0]); chip(img, t, 3.5, SIDE + 230, 1110, "+ " + T["marks"][1])
        headline(img, t, T["c_hook"] if t < 1.6 else T["c_live"], 0.0 if t < 1.6 else 1.6, instant=t < 1.6)
        return img
    def library(t, L):
        img = canvas(); card(img, clips.next(), 600); headline(img, t, T["c_clips"]); return img
    def recording(t, L):
        img = canvas(); band(img, rec.next(), t, L, (1.0, 1.08), (0.55, 0.5))
        rec_badge(img, t, (W - 470) // 2, BAND_Y + BAND_H - 150)
        headline(img, t, T["c_rec"]); return img
    def sharing(t, L):
        img = canvas(); img.paste(drift(share.next(), t, L, 1.0, 1.05).convert("RGBA"), (0, 640)); headline(img, t, T["c_share"]); return img
    def staff(t, L):
        img = canvas(); card(img, team.next(), 600); headline(img, t, T["c_team"]); return img
    def end(t, L):
        img = canvas(); end_card(img, t); return img
    run(r, [(4.0, marking), (2.0, library), (3.0, recording), (2.0, sharing), (1.5, staff), (1.5, end)])
    r.close()

def cover(key, name):
    """A cover: the title in the middle 3:4 so the profile grid crop keeps it."""
    src = Image.open(f"{R.ROOT}/fr/draw_14.png").convert("RGB") if os.path.exists(f"{R.ROOT}/fr/draw_14.png") else None
    img = canvas()
    if src:
        x0, y0, x1, y1 = R.PLAYER_VIDEO
        ch = y1 - y0; cw = round(ch * W / H)
        cx = x0 + 0.6 * (x1 - x0)
        bg = src.crop((int(cx - cw / 2), y0, int(cx - cw / 2) + cw, y1)).resize((W, H), Image.LANCZOS)
        from PIL import ImageFilter
        img = darken(bg.filter(ImageFilter.GaussianBlur(14)), 0.5).convert("RGBA")
    d = ImageDraw.Draw(img)
    lines = T["covers"][key]
    s = 150
    while max(d.textlength(l, font=font(s, "Heavy")) for l in lines) > W - 2 * SIDE: s -= 6
    y = (H - len(lines) * (s + 10)) // 2
    for k, l in enumerate(lines):
        d.text(((W - d.textlength(l, font=font(s, "Heavy"))) / 2, y), l, font=font(s, "Heavy"),
               fill=(ACCENT if k == 1 else WHITE) + (255,))
        y += s + 10
    path = f"{OUT}/{name}-{LANG}-cover.png"
    img.convert("RGB").save(path)
    print(path)

REELS = {"a": (reel_a, "a-posledni-30s"), "b": (reel_b, "b-nekricte"), "c": (reel_c, "c-po-zapase")}
if __name__ == "__main__":
    for key in (sys.argv[2:] or REELS.keys()):
        fn, name = REELS[key]
        fn(); cover(key, name)
