"""Original soundtrack for the promo, synthesized from scratch (no samples, no licence).
120 BPM, A minor, Am-F-C-G. Usage: python3 music.py <out.wav> <seconds> [drop] [outro]
drop: second when the beat comes in, outro: second when it breaks down to the end."""
import sys, wave
import numpy as np

SR = 48000
BPM = 120
BEAT = 60 / BPM
OUT = sys.argv[1]
LENGTH = float(sys.argv[2]) if len(sys.argv) > 2 else 46.0
DROP = float(sys.argv[3]) if len(sys.argv) > 3 else 8.0
OUTRO = float(sys.argv[4]) if len(sys.argv) > 4 else 36.0
N = int((LENGTH + 2.5) * SR)
rng = np.random.default_rng(7)

L = np.zeros(N); R = np.zeros(N)

def midi(n): return 440.0 * 2 ** ((n - 69) / 12)

def add(sig, t, gain=1.0, pan=0.0):
    i = int(t * SR)
    if i >= N: return
    sig = sig[: N - i]
    L[i:i + len(sig)] += sig * gain * (1 - max(pan, 0))
    R[i:i + len(sig)] += sig * gain * (1 + min(pan, 0))

def env(n, a, d, s=0.0, r=0.0):
    a, d, r = int(a * SR), int(d * SR), int(r * SR)
    e = np.full(n, s)
    e[:a] = np.linspace(0, 1, a, endpoint=False) if a else e[:a]
    e[a:a + d] = np.linspace(1, s, len(e[a:a + d]))
    if r: e[-r:] *= np.linspace(1, 0, r)
    return e

def onepole_lp(x, cutoff):
    """Lowpass with a per-sample or fixed cutoff in Hz."""
    cut = np.broadcast_to(np.asarray(cutoff, float), x.shape)
    a = 1 - np.exp(-2 * np.pi * cut / SR)
    y = np.empty_like(x); acc = 0.0
    for i in range(len(x)):
        acc += a[i] * (x[i] - acc); y[i] = acc
    return y

def saw(freq, n, detune=0.0, phase=0.0):
    t = np.arange(n) / SR
    return 2 * ((t * freq * (1 + detune) + phase) % 1.0) - 1

# --- instruments --------------------------------------------------------------
def kick():
    n = int(0.45 * SR); t = np.arange(n) / SR
    f = 45 + 110 * np.exp(-t * 28)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 7)
    click = rng.standard_normal(n) * np.exp(-t * 300) * 0.3
    return np.tanh((body + click) * 1.6)

def clap():
    n = int(0.3 * SR); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    noise = noise - onepole_lp(noise, 900)
    e = np.zeros(n)
    for k, off in enumerate((0, 0.011, 0.022)):
        i = int(off * SR); e[i:] += np.exp(-(t[: n - i]) * (60 if k < 2 else 16))
    return noise * e * 0.5

def hat(open_=False):
    n = int((0.22 if open_ else 0.06) * SR); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    noise = noise - onepole_lp(noise, 7000)
    return noise * np.exp(-t * (14 if open_ else 70)) * 0.35

def bass(note, length):
    n = int(length * SR); f = midi(note)
    x = saw(f, n) * 0.6 + np.sin(2 * np.pi * f * np.arange(n) / SR)
    x = onepole_lp(x, 300 + 900 * np.exp(-np.arange(n) / SR * 18))
    return np.tanh(x * 1.4) * env(n, 0.003, length * 0.9, 0.0, 0.02)

def pad(notes, length):
    n = int(length * SR); x = np.zeros(n)
    for note in notes:
        for d in (-0.004, 0.0, 0.005):
            x += saw(midi(note), n, d, rng.random())
    x = onepole_lp(x / (len(notes) * 3), 1400)
    return x * env(n, 0.25, 0.1, 1.0, 0.4)

def pluck(note, length=0.24, bright=4000):
    n = int(length * SR); t = np.arange(n) / SR
    x = saw(midi(note), n) + saw(midi(note), n, 0.006)
    x = onepole_lp(x, 400 + bright * np.exp(-t * 20))
    return x * np.exp(-t * 9) * 0.5

def riser(length):
    n = int(length * SR); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    sweep = onepole_lp(noise, 300 + 9000 * (t / length) ** 2)
    tone = np.sin(2 * np.pi * np.cumsum(200 + 800 * (t / length) ** 2) / SR) * 0.15
    return (sweep * 0.5 + tone) * (t / length) ** 2

def whoosh(length=0.5):
    n = int(length * SR); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    x = onepole_lp(noise, 600 + 6000 * np.sin(np.pi * t / length))
    return x * np.sin(np.pi * t / length) ** 2 * 0.5

def impact():
    n = int(2.5 * SR); t = np.arange(n) / SR
    boom = np.sin(2 * np.pi * np.cumsum(35 + 80 * np.exp(-t * 10)) / SR) * np.exp(-t * 2.2)
    noise = onepole_lp(rng.standard_normal(n), 2500) * np.exp(-t * 3) * 0.6
    return np.tanh((boom + noise) * 1.3)

# --- arrangement ---------------------------------------------------------------
CHORDS = [  # root for bass, pad voicing, arp notes
    (45, [57, 60, 64, 69], [69, 72, 76, 72]),   # Am
    (41, [57, 60, 65, 69], [69, 72, 77, 72]),   # F
    (48, [55, 60, 64, 67], [67, 72, 76, 72]),   # C
    (43, [55, 59, 62, 67], [67, 71, 74, 79]),   # G
]
BAR = 4 * BEAT
sidechain = np.ones(N)

bar = 0
t = 0.0
while t < LENGTH - 0.01:
    root, voicing, arp = CHORDS[bar % 4]
    main = DROP <= t < OUTRO
    add(pad(voicing, BAR + 0.4), t, 0.32 if main else 0.42)
    # Arp in 16ths; filtered before the drop, open in the main part.
    for s in range(16):
        st = t + s * BEAT / 4
        if st >= LENGTH: break
        note = arp[s % 4] + (12 if (s // 4) % 2 and main else 0)
        bright = 1200 if st < DROP else (5000 if main else 2500)
        add(pluck(note, bright=bright), st, 0.22 if main else 0.18, pan=0.35 if s % 2 else -0.35)
    if main:
        for b in range(4):
            bt = t + b * BEAT
            add(kick(), bt, 0.95)
            i = int(bt * SR); k = int(0.28 * SR)
            sidechain[i:i + k] = np.minimum(sidechain[i:i + k], 0.35 + 0.65 * np.linspace(0, 1, len(sidechain[i:i + k])) ** 0.7)
            add(hat(open_=True), bt + BEAT / 2, 0.45, pan=0.2)
            add(hat(), bt + BEAT / 4, 0.3, pan=-0.3)
            add(hat(), bt + 3 * BEAT / 4, 0.3, pan=-0.3)
            if b in (1, 3): add(clap(), bt, 0.8)
            add(bass(root, BEAT / 2 * 0.9), bt + BEAT / 2, 0.55)
            add(bass(root + 12, BEAT / 4 * 0.9), bt + 3 * BEAT / 4, 0.3)
    t += BAR; bar += 1

# Build into the drop, transitions on every 2-bar cut, impact at the outro.
if DROP >= BAR:
    add(riser(min(DROP, 2 * BAR)), DROP - min(DROP, 2 * BAR), 0.55)
    for k in range(8):
        add(clap(), DROP - BEAT + k * BEAT / 8, 0.25 + k * 0.06)
add(impact(), DROP, 0.8)
cut = DROP + 2 * BAR
while cut < OUTRO - 0.01:
    add(whoosh(), cut - 0.35, 0.5); cut += 2 * BAR
add(riser(BAR), OUTRO - BAR, 0.4)
add(impact(), OUTRO, 0.9)
add(impact(), OUTRO + 3, 0.6)
add(pad(CHORDS[0][1] + [76], 6.0), LENGTH - 6.0, 0.4)

# Pads and arp duck under the kick (sidechain), then a gentle master chain.
L *= sidechain; R *= sidechain
fade = np.ones(N); f0 = int((LENGTH - 2.0) * SR)
fade[f0:] = np.linspace(1, 0, N - f0) ** 2
mix = np.stack([L, R], 1) * fade[:, None]
mix = mix[: int(LENGTH * SR)]
mix = np.tanh(mix * 0.9)
mix *= 0.89 / np.max(np.abs(mix))
pcm = (mix * 32767).astype("<i2")
with wave.open(OUT, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
print(f"music {LENGTH:.1f} s -> {OUT}")
