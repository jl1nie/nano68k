#!/usr/bin/env python3
"""Make a card for the 138K: disk label, boot image and root file system (docs/system/m138k-devices.md, Boot ROM).

make-card138.py KERNEL.elf ROOT.ffs OUT [SWAP_MIB [FILE]]
Partition a holds ROOT.ffs from sector 16384, b is for swap and starts with FILE, c is the whole card.
"""
import os
import struct
import subprocess
import sys

kernel, root, out = sys.argv[1:4]
swap = int(sys.argv[4]) * 2048 if len(sys.argv) > 4 else 0
extra = open(sys.argv[5], "rb").read() if len(sys.argv) > 5 else b""
if len(extra) > swap * 512:
    sys.exit("the file does not fit into the swap partition")
FIRST = 16384
size = os.path.getsize(root)
if size % 512:
    sys.exit("the file system is no multiple of 512 bytes")
first_swap = FIRST + size // 512
total = (first_swap + swap + 1023) // 1024 * 1024    # cards come in units of 512 KiB
tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "make-boot-image.py")
subprocess.run([sys.executable, tool, "--m138k", kernel, out], check=True)
image = open(out, "rb").read()
if 8 * 512 + len(image) > FIRST * 512:
    sys.exit("the kernel does not fit in front of the file system")

heads, per_track = 64, 32
label = struct.pack(">IHH16s16s", 0x82564557, 4, 0, b"SD", b"nano68k")
label += struct.pack(">6I", 512, per_track, heads, total // (heads * per_track), heads * per_track, total)
label += struct.pack(">HHI4H3I", 0, 0, 0, 3600, 1, 0, 0, 0, 0, 0) + bytes(40)
partitions = [(size // 512, FIRST, 2048, 7, 8, 0), (swap, first_swap if swap else 0, 0, 1 if swap else 0, 0, 0), (total, 0, 0, 0, 0, 0)]    # 7: FFS, 1: swap
rest = struct.pack(">HII", len(partitions), 8192, 8192) + b"".join(struct.pack(">3I2BH", *p) for p in partitions)
label += struct.pack(">I", 0x82564557)
checksum = 0
for (word,) in struct.iter_unpack(">H", label + rest):
    checksum ^= word
label += struct.pack(">H", checksum) + rest
assert len(label) == 148 + 16 * len(partitions)

with open(out, "wb") as f:
    f.write(bytes(64) + label)
    f.seek(8 * 512)
    f.write(image)
    with open(root, "rb") as r:
        at = FIRST * 512
        while block := r.read(1 << 20):
            if block.count(0) != len(block):
                f.seek(at)
                f.write(block)
            at += len(block)
    f.truncate(total * 512)
    f.seek(first_swap * 512)
    f.write(extra)
