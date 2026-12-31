#!/usr/bin/env python3
"""bootmem.py KERNEL MEGABYTES OUT [COMMAND LINE]: the memory image QEMU's virt machine would start with, plus reset vectors."""
import struct, sys
k = open(sys.argv[1], "rb").read()
entry, phoff = struct.unpack(">II", k[24:32]); size, count = struct.unpack(">HH", k[42:46])
m, high = bytearray(6 << 20), 0
for i in range(count):
    t, off, va, pa, fs, ms = struct.unpack(">6I", k[phoff + i * size:phoff + i * size + 24])
    if t == 1:
        m[pa:pa + fs] = k[off:off + fs]; high = max(high, pa + ms)
def rec(tag, data): return struct.pack(">HH", tag, 4 + len(data)) + data
L = lambda *v: struct.pack(">%dI" % len(v), *v)
line = (sys.argv[4] if len(sys.argv) > 4 else "root=ld0a").encode() + b"\0"
line += b"\0" * (-len(line) % 4)
b = rec(1, L(14)) + rec(3, L(4)) + rec(4, L(4)) + rec(2, L(4)) + rec(5, L(0, int(sys.argv[2]) << 20)) + rec(0x8000, L(0x0A000D00))
for tag, base, irq in ((1, 0, 1), (2, 0x6000, 0xA8), (3, 0x8000, 0x27), (5, 0x9000, 8), (4, 0x10000, 0x28)):
    b += rec(0x8000 + tag, L(0xFF000000 + base, irq))
b += rec(7, line) + struct.pack(">HH", 0, 0)
at = high + 1 & ~1
m[at:at + len(b)] = b
m[0:8] = L(0x2000, entry)
open(sys.argv[3], "wb").write(m)
