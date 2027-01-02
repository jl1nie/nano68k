#!/usr/bin/env python3
"""Make a card image a boot ROM can start (docs/system/nano.md, Boot, and docs/system/m138k-devices.md, Boot ROM).

make-boot-image.py PROGRAM.bin OUT LOAD MEMORY_SIZE ENTRY          for the Nano
make-boot-image.py --m138k PROGRAM.bin OUT LOAD MEMORY_SIZE ENTRY  for the 138K
make-boot-image.py --m138k KERNEL.elf OUT                          the same from an ELF file
OUT starts at card sector 8: write it there with dd seek=8.
"""
import struct
import sys

args = sys.argv[1:]
big = args[:1] == ["--m138k"]
if big:
    args.pop(0)
magic, lowest, align = (0x4E383438, 0x400, 16) if big else (0x4E36384B, 0xC000, 4)
limit = (1 << 27) - 0x10000 - 1024 if big else 0x7C0000    # the 138K's ROM checks the real size of RAM
program, out = args[:2]
data = open(program, "rb").read()
if big and len(args) == 2:
    if data[:4] != b"\x7fELF":
        sys.exit("not an ELF file")
    entry, phoff = struct.unpack(">II", data[24:32])
    size, count = struct.unpack(">HH", data[42:46])
    parts = [struct.unpack(">6I", data[phoff + i * size:phoff + i * size + 24]) for i in range(count)]
    parts = [p for p in parts if p[0] == 1 and p[5]]
    load = min(p[3] for p in parts)
    memory = max(p[3] + p[5] for p in parts) - load
    image = bytearray(max(p[3] + p[4] for p in parts) - load)
    for _, off, _, pa, length, _ in parts:
        image[pa - load:pa - load + length] = data[off:off + length]
    data = bytes(image)
    if memory % 4:
        sys.exit("the kernel must end on a multiple of 4: the boot record follows it")
else:
    load, memory, entry = (int(x, 0) for x in args[2:])
data += bytes(-len(data) % 4)
memory = max(memory + -memory % 4, len(data))
if load % align or not lowest <= load <= load + memory <= limit:
    sys.exit("load address or size out of range")
if entry % 2 or not load <= entry < load + len(data):
    sys.exit("entry outside the program")
total = sum(struct.unpack(f">{len(data) // 4}I", data)) & 0xFFFFFFFF
header = struct.pack(">7I", magic, 1, load, len(data), memory, entry, total)
with open(out, "wb") as f:
    f.write(header.ljust(512, b"\0") + data + bytes(-len(data) % 512))
