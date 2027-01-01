"""Draws the app icon: a lil planet with a vinyl record for a ring. Usage: make_icon.py OUTPUT.png"""
import struct, sys, zlib
import numpy as np

SIZE, SCALE = 1024, 2
n = SIZE * SCALE
y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n * 2 - 1
rgb = lambda h: np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255], np.float32) / 255
edge = 2.2 / n
cover = lambda d: np.clip(.5 - d / edge / 2, 0, 1)[..., None]          # 1 inside, 0 outside

def paint(img, color, mask): return img * (1 - mask) + color * mask

glow = np.exp(-((x + .1) ** 2 + (y + .15) ** 2) / .55)[..., None]
img = rgb(0x120A22) * (1 - glow) + rgb(0x4A2E8C) * glow
for sx, sy, r, c in ((-.72, -.62, .016, 0xF4F0FF), (.58, -.76, .011, 0xF4F0FF), (-.8, .5, .011, 0xC9B6FF), (.2, .82, .014, 0xF4F0FF), (-.35, -.84, .009, 0xC9B6FF), (.83, .38, .009, 0xF4F0FF)):
    img = paint(img, rgb(c), cover(np.hypot(x - sx, y - sy) - r))

t = np.deg2rad(-24)
u, v = x * np.cos(t) + y * np.sin(t), -x * np.sin(t) + y * np.cos(t)
flat = .30                                                            # how tilted the record is
r = np.hypot(u, v / flat)
slope = np.maximum(np.hypot(u, v / flat ** 2) / np.maximum(r, 1e-4), 1)
ring = np.maximum(r - .88, .53 - r) / slope
groove = .5 + .5 * np.cos((r - .53) * 2 * np.pi / .07)
shine = np.clip(np.cos(2 * np.arctan2(v / flat, u) - .9), 0, 1) ** 6
vinyl = rgb(0x0E0A17) + (rgb(0x3A2E55) - rgb(0x0E0A17)) * (groove ** 6)[..., None] + (shine * .42)[..., None] * rgb(0xA98BFF)
rim = cover(np.abs(r - .88) / slope - .008)

def record(img, mask):
    img = paint(img, vinyl, cover(ring) * mask)
    return paint(img, rgb(0xA98BFF), rim * mask)

img = record(img, (v < 0)[..., None])                                 # the far half
R = .43
d = np.hypot(x, y)
light = np.clip(1 - np.hypot(x + .17, y + .19) / .78, 0, 1)[..., None]
body = rgb(0x7A55E0) * (1 - light) + rgb(0xD9CBFF) * light
img = paint(img, body, cover(d - R))
for cx, cy, cr in ((.19, -.2, .055), (-.24, .03, .04), (.02, -.31, .03)):
    img = paint(img, body * .86, cover(np.maximum(np.hypot(x - cx, y - cy) - cr, d - R)))
img = record(img, (v >= 0)[..., None])                                # the near half, across the planet
img = paint(img, rgb(0xFFB86B), cover(np.hypot(x - .60, y + .62) - .085))  # a moon

img = img.reshape(SIZE, SCALE, SIZE, SCALE, 3).mean((1, 3))
px = (np.clip(img, 0, 1) * 255 + .5).astype(np.uint8)
raw = b"".join(b"\0" + row.tobytes() for row in px)
chunk = lambda k, b: struct.pack(">I", len(b)) + k + b + struct.pack(">I", zlib.crc32(k + b))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
