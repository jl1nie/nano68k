#!/usr/bin/env python3
"""check-xterm.py PICTURE.pgm TEXT X Y COLUMNS ROWS: an 80x24 or other xterm whose text area
starts at X,Y must show the lines of TEXT in 6x13 cells. The font is not needed: equal characters
must look equal, different ones different, and a space must be empty. The cell of the text cursor
(after the last line) and those within 16 pixels of the middle of the screen, where the pointer
is, are left out. The size of the screen comes from the header of the picture."""
import sys

d = open(sys.argv[1], "rb").read()
for W, H in ((1280, 720), (720, 1280)):
    header = b"P5\n%d %d\n255\n" % (W, H)
    if d.startswith(header) and len(d) == len(header) + W * H:
        break
else:
    sys.exit("not a 1280x720 or 720x1280 PGM file")
d = d[len(header):]
lines = open(sys.argv[2]).read().split("\n")
x0, y0, cols, rows = map(int, sys.argv[3:])
while lines and lines[-1] == "":
    lines.pop()
cursor = (len(lines) - 1, len(lines[-1]))
empty = bytes([d[y0 * W + x0 + (cols - 1) * 6]]) * 78
glyphs, bad = {" ": empty}, []
for r in range(rows):
    for c in range(cols):
        x, y = x0 + 6 * c, y0 + 13 * r
        if (r, c) == cursor or (abs(x + 3 - W // 2) < 20 and abs(y + 6 - H // 2) < 23):
            continue
        want = lines[r][c] if r < len(lines) and c < len(lines[r]) else " "
        cell = b"".join(d[(y + k) * W + x:(y + k) * W + x + 6] for k in range(13))
        if glyphs.setdefault(want, cell) != cell:
            bad.append((r, c, want))
if bad:
    sys.exit(f"{len(bad)} cells differ, first row {bad[0][0]} column {bad[0][1]}, want {bad[0][2]!r}")
if len(set(glyphs.values())) != len(glyphs):
    sys.exit("two characters look alike")
print(f"PASS xterm: {rows} rows agree, {len(glyphs)} characters")
