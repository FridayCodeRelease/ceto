#!/usr/bin/env python3
"""build_decal.py — procedural bullet-hole decal sprite -> assets/fx/decal/decal.png."""
import math, os, random, struct, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "fx", "decal", "decal.png")
W = H = 96

rng = random.Random(7)
# radial cracks: (angle, length, width)
CRACKS = [(rng.uniform(0, 2 * math.pi), rng.uniform(0.35, 0.85), rng.uniform(0.035, 0.07)) for _ in range(7)]


def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def sample(u, v):
    r = math.hypot(u, v)
    if r > 1.0:
        return 0, 0, 0, 0
    # ragged hole: perturb radius with angle
    ang = math.atan2(v, u)
    hole = 0.26 + 0.05 * math.sin(ang * 7 + 0.7) + 0.03 * math.sin(ang * 13 + 2.1)
    rim = 0.40 + 0.04 * math.sin(ang * 5 + 1.3)
    # carbon/soot halo fades with radius
    soot = clamp(1 - (r - 0.15) / 0.65) ** 1.6
    # chips around the rim
    chips = clamp(1 - abs(r - rim) / 0.07) * (0.5 + 0.5 * math.sin(ang * 17 + r * 30))
    # cracks
    crack = 0.0
    for ca, clen, cw in CRACKS:
        dx, dy = math.cos(ca), math.sin(ca)
        along = u * dx + v * dy
        perp = abs(-u * dy + v * dx)
        if along > hole * 0.8 and along < hole + clen * 0.75:
            k = 1 - (along - hole) / (clen * 0.75)
            crack = max(crack, clamp(1 - perp / (cw * k + 0.004)) * k)
    if r < hole:
        # dark hole centre
        a = 1.0
        rgb = 8 + int(14 * clamp(r / hole))
    else:
        # chipped rim (light exposed material) + cracks, surrounded by soot
        chip_w = clamp(1 - (r - hole) / 0.09)
        lit = clamp(chips * chip_w * 1.3 + crack * 0.9)
        soot_a = clamp(soot * 0.8)
        a = clamp(max(soot_a, lit))
        if lit > 0.05:
            rgb = int(95 + 95 * lit)
        else:
            rgb = int(22 + 26 * soot)
    a = clamp(a)
    return rgb, rgb, rgb, int(255 * a)


def write_png(path, w, h, pixels):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(pixels[y * w * 4:(y + 1) * w * 4])

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "wb").write(png)


pix = bytearray(W * H * 4)
for y in range(H):
    v = (y + 0.5) / H * 2 - 1
    for x in range(W):
        u = (x + 0.5) / W * 2 - 1
        r, g, b, a = sample(u, v)
        i = (y * W + x) * 4
        pix[i:i + 4] = bytes((r, g, b, a))
write_png(OUT, W, H, pix)
print("wrote", OUT)
