#!/usr/bin/env python3
"""check-xpicture.py PICTURE.pgm DEPTH: compare every pixel with the picture that
os/netbsd/xnano/xpicture.c asks for, computed here from the meaning of the X requests.
The size, 1280x720 or 720x1280, comes from the header of the picture."""
import sys

data = open(sys.argv[1], "rb").read()
for W, H in ((1280, 720), (720, 1280)):
    header = b"P5\n%d %d\n255\n" % (W, H)
    if data.startswith(header) and len(data) == len(header) + W * H:
        break
else:
    sys.exit("not a 1280x720 or 720x1280 PGM file")
m = (1 << int(sys.argv[2])) - 1
s = [[0] * W for _ in range(H)]
state = 1


def rnd():
    global state
    state = (state * 1103515245 + 12345) & 0xFFFFFFFF
    return state >> 16 & 0x7FFF


def fill(x0, y0, w, h, f):
    for y in range(max(y0, 0), min(y0 + h, H)):
        for x in range(max(x0, 0), min(x0 + w, W)):
            v = f(x, y, s[y][x])
            if v is not None:
                s[y][x] = v


def copy(x0, y0, w, h, x1, y1):
    part = [s[y][x0:x0 + w] for y in range(y0, y0 + h)]
    for y in range(h):
        s[y1 + y][x1:x1 + w] = part[y]


for i in range(60):
    p = i & m
    fill(i * 97 % (W - 180) + i % 7, i * 61 % (H - 160), 30 + i * 5, 20 + i * 3,
         (lambda x, y, old: old ^ p) if i % 3 == 2 else (lambda x, y, old: p))
image = [[rnd() & m for _ in range(203)] for _ in range(101)]
fill(37, H - 140, 203, 101, lambda x, y, old: image[y - (H - 140)][x - 37])
copy(30, H - 150, 300, 110, 47, H - 137)
copy(100, 100, 501, 303, 93, 90)
fill(W - 579, H - 120, 333, 77, lambda x, y, old: ((x - 3) % 8 * ((y - 5) % 8) + (x - 3) % 8) & m)
dot = lambda x, y: (((x - 3) % 8) ** 2 + 3 * ((y - 5) % 8)) % 5 < 2
fill(W - 230, H - 130, 201, 99, lambda x, y, old: m if dot(x, y) else 0)
fill(5, 7, 333, 55, lambda x, y, old: m if dot(x, y) else None)
for i in range(40):
    p = (i + 1) & m
    fill(11 + i, 400 + i * 3, 890 + i * 6, 1, lambda x, y, old: p)
    fill(500 + i * 5, 20 + i, 1, H - 39 - 2 * i, lambda x, y, old: p)
    for k in range(301):
        s[50 + k][W - 480 + i * 4 + k] = p
for i in range(500):
    p = rnd() & m
    x = rnd() % W
    s[rnd() % H][x] = p

got = data[len(header):]
bad = [(x, y) for y in range(H) for x in range(W) if got[y * W + x] != s[y][x] * 255 // m]
if bad:
    x, y = bad[0]
    xs, ys = [b[0] for b in bad], [b[1] for b in bad]
    sys.exit(f"{len(bad)} pixels differ, x {min(xs)} to {max(xs)}, y {min(ys)} to {max(ys)}; "
             f"first {x},{y}: got {got[y * W + x]}, want {s[y][x] * 255 // m}")
print(f"PASS picture: {W * H} pixels agree, {len(set(got))} gray levels")
