#!/usr/bin/env python3
"""build_impact_sound.py — synthesize short terrain/bullet impact takes -> assets/audio/impact/."""
import math, os, random, struct, wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "audio", "impact")
SR = 44100


def take(seed, dur, thud_freq, nz_amt, bright):
    rng = random.Random(seed)
    n = int(SR * dur)
    out = []
    lp = 0.0
    for i in range(n):
        t = i / SR
        env = math.exp(-t * (28 + 12 * bright))            # fast decay
        thud = math.sin(2 * math.pi * thud_freq * t) * math.exp(-t * 40)
        nz = rng.uniform(-1, 1)
        lp += (nz - lp) * (0.35 + 0.5 * bright)             # one-pole lowpass to shape the crunch
        body = (lp * nz_amt + thud * 1.2) * env
        out.append(max(-1.0, min(1.0, body * 0.7)))
    return out


def write_wav(path, samples):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(s * 32767)) for s in samples))


for i in range(3):
    write_wav(os.path.join(OUT, "dirt_%02d.wav" % (i + 1)),
              take(11 + i, 0.20, 95 + i * 12, 1.0, 0.35 + i * 0.05))
for i in range(2):
    write_wav(os.path.join(OUT, "grass_%02d.wav" % (i + 1)),
              take(31 + i, 0.16, 120 + i * 10, 1.3, 0.65 + i * 0.1))
print("wrote impact takes")
