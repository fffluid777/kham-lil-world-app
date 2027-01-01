"""Makes a fake band with known chords and a separate singer, for testing chords and karaoke.
Usage: make_band.py OUTPUT_FOLDER"""
import os, sys, wave
import numpy as np

RATE = 44100
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

def hz(midi): return 440 * 2 ** ((midi - 69) / 12)

def pluck(f, secs, fall=2.2, harmonics=9, seed=0):
    t = np.arange(int(secs * RATE)) / RATE
    rng = np.random.default_rng(seed)
    out = sum(np.sin(2 * np.pi * f * k * t + rng.uniform(0, 6)) * np.exp(-t * fall * (1 + .35 * k)) / k ** 1.1
              for k in range(1, harmonics + 1) if f * k < 9000)
    return out * np.minimum(1, t / .004)

def sing(f, secs, rng):
    t = np.arange(int(secs * RATE)) / RATE
    phase = 2 * np.pi * np.cumsum(f * (1 + .012 * np.sin(2 * np.pi * 5.5 * t))) / RATE
    out = np.zeros(len(t))
    for k in range(1, 22):
        # Vowel-like peaks around 700, 1200 and 2600 Hz.
        g = sum(a * np.exp(-((f * k - c) / w) ** 2) for a, c, w in ((1, 700, 220), (.6, 1200, 260), (.35, 2600, 420))) + .04
        out += g * np.sin(k * phase)
    edge = int(.03 * RATE)
    shape = np.ones(len(t)); shape[:edge] = np.linspace(0, 1, edge); shape[-edge:] = np.linspace(1, 0, edge)
    return out * shape

def band(chords, bpm=100, beats=4, tune=0.0, seed=1):
    """chords like "G#" or "Fm". Returns (instruments L/R, vocals L/R, [(start, name)])."""
    rng = np.random.default_rng(seed)
    beat = 60 / bpm; bar = beat * beats
    n = int((len(chords) * bar + 1) * RATE)
    inst, vox = np.zeros((n, 2)), np.zeros((n, 2))
    def add(to, at, s, left, right):
        a = int(at * RATE); b = min(n, a + len(s)); s = s[:b - a]
        to[a:b, 0] += s * left; to[a:b, 1] += s * right
    truth = []
    for i, name in enumerate(chords):
        root = NAMES.index(name.rstrip("m")); minor = name.endswith("m")
        tones = [root, root + (3 if minor else 4), root + 7]
        at = i * bar; truth.append((at, name))
        notes = sorted(m for m in range(40, 68) if (m - root) % 12 in [(x - root) % 12 for x in tones])[:6]
        for strum in range(beats):
            for j, m in enumerate(notes):
                s = pluck(hz(m + tune), beat * 1.6, seed=seed * 1000 + i * 50 + j)
                add(inst, at + strum * beat + j * .009, s, .062, .022)          # guitar, left
                if strum % 2 == 0: add(inst, at + strum * beat + .013, pluck(hz(m + 12 + tune), beat * 1.8, 3, 5, seed=j), .012, .04)  # keys, right
        low = 28 + (root - 28) % 12
        for b in range(0, beats, 2): add(inst, at + b * beat, pluck(hz(low + tune), beat * 1.8, 1.4, 5), .16, .16)
        for b in range(beats):
            t = np.arange(int(.22 * RATE)) / RATE
            if b % 2 == 0: add(inst, at + b * beat, np.sin(2 * np.pi * (50 * t + 4 * (1 - np.exp(-t * 35)))) * np.exp(-t * 16), .3, .3)
            else: add(inst, at + b * beat, rng.normal(size=len(t)) * np.exp(-t * 24), .07, .07)
            for e in (0, .5): add(inst, at + (b + e) * beat, rng.normal(size=1800) * np.exp(-np.arange(1800) / 350), .012, .02)
        # The singer mostly sings chord notes, with passing notes that don't belong.
        scale = [0, 2, 4, 5, 7, 9, 11] if not minor else [0, 2, 3, 5, 7, 8, 10]
        for b in range(beats):
            if rng.random() < .85:
                step = rng.choice(tones) if rng.random() < .6 else root + rng.choice(scale)
                add(vox, at + b * beat, sing(hz(57 + (step - 57) % 12 + tune), beat * .9, rng), .075, .075)
    return inst, vox, truth

def save(path, x):
    with wave.open(path, "wb") as w:
        w.setnchannels(x.shape[1]); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())

if __name__ == "__main__":
    out = sys.argv[1]; os.makedirs(out, exist_ok=True)
    inst, vox, _ = band(["G#", "D#", "Fm", "C#"] * 4)
    save(os.path.join(out, "Velvet Band.wav"), inst + vox)
