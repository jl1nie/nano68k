#!/usr/bin/env python3
"""Make a card image the boot ROM can start (docs/system/nano.md, Boot).

make-boot-image.py PROGRAM.bin OUT LOAD MEMORY_SIZE ENTRY
OUT starts at card sector 8: write it there with dd seek=8.
"""
import struct
import sys

program, out = sys.argv[1:3]
load, memory, entry = (int(x, 0) for x in sys.argv[3:])
data = open(program, "rb").read()
data += bytes(-len(data) % 4)
memory = max(memory + -memory % 4, len(data))
if load % 4 or not 0xC000 <= load <= load + memory <= 0x7C0000:
    sys.exit("load address or size out of range")
if entry % 2 or not load <= entry < load + len(data):
    sys.exit("entry outside the program")
total = sum(struct.unpack(f">{len(data) // 4}I", data)) & 0xFFFFFFFF
header = struct.pack(">7I", 0x4E36384B, 1, load, len(data), memory, entry, total)
with open(out, "wb") as f:
    f.write(header.ljust(512, b"\0") + data + bytes(-len(data) % 512))
