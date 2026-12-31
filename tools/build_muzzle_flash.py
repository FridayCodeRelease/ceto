#!/usr/bin/env python3
"""build_muzzle_flash.py — procedural muzzle-flash sprite -> assets/fx/muzzle_flash/."""
import math, os, struct, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "fx", "muzzle_flash", "muzzle_flash.png")
W = H = 128

# (angle in degrees, length fraction, width fraction, weight) — a forward spray + side jets
RAYS = [
    (0, 1.00, 0.10, 1.3), (45, 0.62, 0.08, 0.8), (90, 0.80, 0.09, 1.0),
    (135, 0.58, 0.08, 0.75), (180, 0.62, 0.09, 0.8), (225, 0.55, 0.08, 0.7),
    (270, 0.78, 0.09, 0.95), (315, 0.60, 0.08, 0.75),
    (22, 0.50, 0.06, 0.5), (202, 0.48, 0.06, 0.5), (112, 0.44, 0.06, 0.45), (292, 0.46, 0.06, 0.45),
]


def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def sample(u, v):
    """u,v in [-1,1], forward = +u."""
    core = math.exp(-((u * u + v * v) / 0.030)) * 1.5
    glow = math.exp(-((u * u + v * v) / 0.16)) * 0.12
    inten = core + glow
    for deg, length, width, weight in RAYS:
        a = math.radians(deg)
        ax, ay = math.cos(a), math.sin(a)
        along = u * ax + v * ay
        perp = abs(-u * ay + v * ax)
        if along <= 0:
            continue
        k = 1 - along / length
        if k <= 0:
            continue
        w = width * (0.35 + 0.65 * k)
        inten += math.exp(-(perp * perp) / (w * w)) * k * k * weight
    inten = clamp(inten)
    # white-hot core -> yellow -> orange edge
    hot = clamp(inten * 1.5)
    r = 255
    g = int(255 * clamp(0.45 + 0.55 * hot))
    b = int(255 * clamp(max(0.0, hot * 1.6 - 0.75)))
    a = int(255 * clamp(inten ** 0.85 * 1.15))
    return r, g, b, a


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
