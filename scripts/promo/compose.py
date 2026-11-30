"""Builds the Coachframe promo (1920x1080) and the App Store app preview (1600x1200)
from simulator recordings in raw/. Usage: python3 compose.py <lang>"""
import json, subprocess, sys, os
from PIL import Image, ImageDraw, ImageFont

LANG = sys.argv[1] if len(sys.argv) > 1 else "cs"
ROOT = os.environ["PROMO_DIR"]
RAW, TMP, OUT = f"{ROOT}/raw", f"{ROOT}/tmp-{LANG}", f"{ROOT}/out"
os.makedirs(TMP, exist_ok=True); os.makedirs(OUT, exist_ok=True)
W, H = 1920, 1080
BG, ACCENT, WHITE, GREY = (11, 11, 12), (212, 255, 58), (240, 240, 240), (158, 158, 160)
ICON = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Coachframe/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

def font(size, weight="Regular"):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    axes = f.get_variation_axes()
    values = []
    for axis in axes:
        name = axis["name"] if isinstance(axis["name"], str) else axis["name"].decode()
        if name.lower().startswith("weight"):
            values.append({"Regular": 400, "Medium": 510, "Semibold": 590, "Bold": 700, "Heavy": 860}[weight])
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
        if draw.textlength(test, font=f) <= width: line = test
        else: lines.append(line); line = word
    if line: lines.append(line)
    return lines

TEXT = {
 "cs": {
  "tagline": "Rozbor videa pro florbalové trenéry",
  "live": ("ŽIVĚ NA STŘÍDAČCE", "Posledních 30 sekund jedním klepnutím", "Zápas se nahrává dál a klip máte hned v rozboru."),
  "camera": ("KAMERA", "iPhone na tribuně jako kamera", "Bezdrátově přímo do iPadu. Bez internetu, bez routeru."),
  "draw": ("ROZBOR", "Kreslete přímo do videa", "Krokování po snímcích, zpomalení, prst i Apple Pencil."),
  "spotlight": ("REFLEKTOR", "Světlo, které drží hráče", "Klepnete na hráče a appka ho sama sleduje."),
  "stats": ("STATISTIKY", "Zápas v číslech ze značek", "Skóre, šance, chyby a kdy se co stalo."),
  "board": ("TAKTICKÁ TABULE", "Rozestavení, které se hýbe", "Žetony hráčů, kroky a plynulé přehrání pohybu."),
  "present": ("PORADA", "Playlist na poradu s týmem", "Klipy jeden po druhém přes celou obrazovku."),
  "outro": ("Pro iPad a iPhone · Brzy v App Storu", "Sdílení s trenéry přes iCloud · Export pro hráče · Bez registrace"),
  "credit": "Záběry: Jiří Zelenka, CC BY-SA 4.0, Wikimedia Commons",
 },
 "en": {
  "tagline": "Video analysis for floorball coaches",
  "live": ("LIVE ON THE BENCH", "The last 30 seconds in one tap", "Recording carries on, and the clip opens ready to analyse."),
  "camera": ("CAMERA", "An iPhone in the stands as your camera", "Wireless, straight to the iPad. No internet, no router."),
  "draw": ("ANALYSIS", "Draw right on the video", "Frame by frame, slow motion, finger or Apple Pencil."),
  "spotlight": ("SPOTLIGHT", "A light that stays on the player", "Tap a player and the app follows them."),
  "stats": ("STATISTICS", "The match in numbers", "Score, chances, mistakes and when they happened."),
  "board": ("TACTICS BOARD", "Plays that move", "Player tokens, steps and smooth playback."),
  "present": ("TEAM MEETING", "Playlists for the team meeting", "Clips one after another, full screen."),
  "outro": ("For iPad and iPhone · Coming to the App Store", "Share with coaches via iCloud · Export for players · No sign-up"),
  "credit": "Footage: Jiří Zelenka, CC BY-SA 4.0, Wikimedia Commons",
 },
}[LANG]

# Scenes: name, source, start, length, transpose, layout
SCENES = [
    ("live", "live.mov", 3.5, 5.0),
    ("camera", "peer.mov", 10.0, 5.5),
    ("draw", "draw.mov", 6.0, 6.5),
    ("spotlight", "spotlight.mov", 9.6, 6.4),
    ("stats", "stats.mov", 4.6, 4.0),
    ("board", "board.mov", 4.5, 5.0),
    ("present", "present.mov", 4.0, 5.0),
]
FADE = 0.45
SCREEN_H = 860
SCREEN_W = round(SCREEN_H * 2752 / 2064)
SX, SY = W - SCREEN_W - 70, (H - SCREEN_H) // 2

def rounded_mask(w, h, r):
    m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
    return m

def scene_card(name):
    kicker, title, sub = TEXT[name]
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((SX - 3, SY - 3, SX + SCREEN_W + 2, SY + SCREEN_H + 2), radius=30, fill=(38, 38, 40))
    x, width = 90, SX - 90 - 70
    fk, ft, fs = font(26, "Semibold"), font(62, "Bold"), font(30)
    y = 250 if name != "camera" else 150
    d.text((x, y), kicker, font=fk, fill=ACCENT)
    y += 56
    for line in wrap(d, title, ft, width):
        d.text((x, y), line, font=ft, fill=WHITE); y += 74
    y += 24
    for line in wrap(d, sub, fs, width):
        d.text((x, y), line, font=fs, fill=GREY); y += 42
    path = f"{TMP}/{name}-card.png"; img.save(path); return path

def title_card(path, outro=False):
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    icon = Image.open(ICON).convert("RGBA").resize((220, 220), Image.LANCZOS)
    mask = rounded_mask(220, 220, 50)
    cy = 300 if outro else 330
    img.paste(icon, ((W - 220) // 2, cy - 110), mask)
    ft, fs, fc = font(96, "Bold"), font(36), font(22)
    def center(text, f, y, fill):
        d.text(((W - d.textlength(text, font=f)) / 2, y), text, font=f, fill=fill)
    center("Coachframe", ft, cy + 150, WHITE)
    if outro:
        center(TEXT["outro"][0], fs, cy + 290, ACCENT)
        center(TEXT["outro"][1], font(28), cy + 350, GREY)
        center("m1ko20.github.io/coachframe", font(28, "Medium"), cy + 410, WHITE)
        center(TEXT["credit"], fc, H - 70, (110, 110, 112))
    else:
        center(TEXT["tagline"], fs, cy + 290, GREY)
    img.save(path)

def run(args):
    subprocess.run(args, check=True)

mask_path = f"{TMP}/mask.png"
rounded_mask(SCREEN_W, SCREEN_H, 28).save(mask_path)
phone_w = 520; phone_h = round(phone_w * 1320 / 2868)
rounded_mask(phone_w, phone_h, 30).save(f"{TMP}/phone-mask.png")

parts = []
title_card(f"{TMP}/intro.png"); title_card(f"{TMP}/outro.png", outro=True)
for name, dur in [("intro", 3.2), ("outro", 4.5)]:
    run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-t", str(dur), "-i", f"{TMP}/{name}.png",
         "-vf", "fps=30,format=yuv420p", "-c:v", "libx264", "-crf", "16", f"{TMP}/{name}.mp4"])

for name, src, start, dur in SCENES:
    card = scene_card(name)
    inputs = ["-ss", str(start), "-i", f"{RAW}/{src}", "-loop", "1", "-i", card, "-loop", "1", "-i", mask_path]
    graph = (f"[0:v]transpose=1,tpad=stop_mode=clone:stop_duration=8,fps=30,scale={SCREEN_W}:{SCREEN_H},format=rgba[v];"
             f"[2:v]format=gray[m];[v][m]alphamerge[s];[1:v][s]overlay={SX}:{SY}:shortest=1")
    if name == "camera":
        inputs += ["-ss", str(start), "-i", f"{RAW}/phone.mov", "-loop", "1", "-i", f"{TMP}/phone-mask.png"]
        graph += (f"[base];[3:v]transpose=2,tpad=stop_mode=clone:stop_duration=8,fps=30,scale={phone_w}:{phone_h},format=rgba[p];"
                  f"[4:v]format=gray[pm];[p][pm]alphamerge[ps];[base][ps]overlay=90:{H - phone_h - 150}")
    graph += ",format=yuv420p[out]"
    run(["ffmpeg", "-v", "error", "-y", *inputs, "-filter_complex", graph, "-map", "[out]", "-t", str(dur),
         "-r", "30", "-c:v", "libx264", "-crf", "16", f"{TMP}/{name}.mp4"])

order = ["intro"] + [s[0] for s in SCENES] + ["outro"]
lengths = {"intro": 3.2, "outro": 4.5, **{s[0]: s[3] for s in SCENES}}
args = ["ffmpeg", "-v", "error", "-y"]
for n in order: args += ["-i", f"{TMP}/{n}.mp4"]
chain, offset, last = [], 0.0, "0:v"
for i, n in enumerate(order[1:], start=1):
    offset += lengths[order[i - 1]] - FADE
    label = f"x{i}"
    chain.append(f"[{last}][{i}:v]xfade=transition=fade:duration={FADE}:offset={offset:.3f}[{label}]")
    last = label
total = offset + lengths[order[-1]]
# Silent stereo audio so every player and upload accepts it.
args += ["-f", "lavfi", "-t", f"{total:.3f}", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
         "-filter_complex", ";".join(chain), "-map", f"[{last}]", "-map", f"{len(order)}:a",
         "-c:v", "libx264", "-crf", "18", "-preset", "slow", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
         "-c:a", "aac", "-b:a", "128k", "-shortest", f"{OUT}/coachframe-promo-{LANG}.mp4"]
run(args)
print(f"promo {total:.1f} s")

# App Store app preview: screen only, 1600x1200, 15-30 s, 30 fps, with an audio track.
if LANG == "cs":
    PREVIEW = [("live.mov", 3.5, 4.0), ("draw.mov", 6.5, 6.0), ("spotlight.mov", 10.0, 5.5),
               ("board.mov", 5.0, 4.0), ("stats.mov", 4.6, 3.0), ("present.mov", 4.0, 4.5)]
    pargs, chain, offset, last = ["ffmpeg", "-v", "error", "-y"], [], 0.0, "0:v"
    for i, (src, start, dur) in enumerate(PREVIEW):
        pargs += ["-ss", str(start), "-t", str(dur + 0.5), "-i", f"{RAW}/{src}"]
    for i, (src, start, dur) in enumerate(PREVIEW):
        chain.append(f"[{i}:v]transpose=1,tpad=stop_mode=clone:stop_duration=8,fps=30,scale=1600:1200,setsar=1,trim=duration={dur},setpts=PTS-STARTPTS[p{i}]")
    last, offset = "p0", 0.0
    for i in range(1, len(PREVIEW)):
        offset += PREVIEW[i - 1][2] - 0.3
        chain.append(f"[{last}][p{i}]xfade=transition=fade:duration=0.3:offset={offset:.3f}[q{i}]")
        last = f"q{i}"
    ptotal = offset + PREVIEW[-1][2]
    pargs += ["-f", "lavfi", "-t", f"{ptotal:.3f}", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
              "-filter_complex", ";".join(chain), "-map", f"[{last}]", "-map", f"{len(PREVIEW)}:a",
              "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-crf", "16", "-pix_fmt", "yuv420p", "-r", "30",
              "-c:a", "aac", "-b:a", "256k", "-shortest", f"{OUT}/app-preview-ipad-13.mp4"]
    run(pargs)
    print(f"preview {ptotal:.1f} s")
