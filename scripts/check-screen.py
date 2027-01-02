#!/usr/bin/env python3
"""Compare the picture of the text display with the serial output it copies.

check-screen.py PICTURE.pbm TIMES, or PICTURE.pgm TIMES SHOT for a picture made by "shot SHOT"
Both come from sim/tb_netbsd.sv (+fb, +times). The picture's header gives its size, 1280x720 or
720x1280 in portrait, and so the columns and rows. The font is not needed: each character must
always look the same, no two characters may look alike, and a space must be empty.
"""
import re
import sys

picture = open(sys.argv[1], "rb").read()
size = re.match(rb"P([45])\n(1280 720|720 1280)\n(?:255\n)?", picture)
if not size:
    sys.exit("not a PBM or PGM file of 1280x720 or 720x1280")
width, height = map(int, size[2].split())
COLS, ROWS, STRIDE = width // 8, height // 16, width // 8
header = b"P4\n%d %d\n" % (width, height)
if size[1] == b"5":
    dots = picture[size.end():].translate(bytes([49]) + bytes([48]) * 255)    # P4 has 1 for black
    picture = header + int(dots, 2).to_bytes(STRIDE * height, "big")
if not picture.startswith(header) or len(picture) != len(header) + STRIDE * height:
    sys.exit("the picture has the wrong length")
bits = bytes(b ^ 255 for b in picture[len(header):])    # 1 is lit

# The bench puts the time in front of each line. Text before the kernel's is not on the display.
log = open(sys.argv[2], "rb").read()
if len(sys.argv) > 3:
    log = log[:log.index(b"\n== shot " + sys.argv[3].encode() + b"\n")]
log = re.sub(rb"\n== shot \S+\n(\d+\.\d{3} )?", b"", log)
text = b"\n".join(re.sub(rb"^\d+\.\d{3} ", b"", line) for line in log.split(b"\n"))
text = text[text.index(b"starting") + 8:]
text = text[text.index(b"\n") + 1:].decode("latin-1")

screen = [[" "] * COLS for _ in range(ROWS)]
row = col = 0
wrap = False


def newline():
    global row
    if row == ROWS - 1:
        screen.append([" "] * COLS)
        del screen[0]
    else:
        row += 1


for match in re.finditer(r"\x1b\[([\d;]*)([A-Za-z])|(.)", text, re.S):
    args, final, c = match.groups()
    if final == "J" and args in ("", "0", "2"):         # erase to the end of the screen, or all
        if args == "2":
            screen = [[" "] * COLS for _ in range(ROWS)]
        else:
            screen[row][col:] = [" "] * (COLS - col)
            screen[row + 1:] = [[" "] * COLS for _ in range(ROWS - 1 - row)]
        wrap = False
    elif final:
        if final != "H":
            sys.exit(f"escape sequence {final} is not supported here")
        r, k = (args.split(";") + ["1", "1"])[:2]
        row, col, wrap = int(r or 1) - 1, int(k or 1) - 1, False
    elif c == "\r":
        col, wrap = 0, False
    elif c == "\n":
        newline()
    elif c == "\b":
        col, wrap = max(col - 1, 0), False
    elif c == "\t":
        col = min(col // 8 * 8 + 8, COLS - 1)
    elif "\x80" <= c < "\xa0":
        pass                                            # control characters, not shown
    elif c >= " ":
        if wrap:
            newline()
            col = 0
        screen[row][col] = c
        wrap = col == COLS - 1
        col += not wrap

glyphs, bad = {" ": bytes(16)}, []
for r in range(ROWS):
    for k in range(COLS):
        cell = bytes(bits[(r * 16 + y) * STRIDE + k] for y in range(16))
        if (r, k) == (row, col):                        # the cursor inverts its cell
            cell = bytes(b ^ 255 for b in cell)
        if glyphs.setdefault(screen[r][k], cell) != cell:
            bad.append((r, k))
if bad:
    r, k = bad[0]
    sys.exit(f"{len(bad)} cells differ, first row {r} column {k}, want {screen[r][k]!r} in: {''.join(screen[r]).rstrip()}")
if len(set(glyphs.values())) != len(glyphs):
    sys.exit("two characters look alike")
if len(glyphs) < 40:
    sys.exit(f"only {len(glyphs)} different characters")
print(f"PASS screen: {ROWS} lines agree, {len(glyphs)} characters, cursor at {row},{col}")
