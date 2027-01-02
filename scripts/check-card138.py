#!/usr/bin/env python3
"""check-card138.py CARD.img KERNEL.elf [ROOT.ffs]: read a 138K card image back on the host.

The disk label as NetBSD reads it, the boot image as boot040.S reads it, the kernel in it against the ELF file, and
partition a against ROOT.ffs. Layout: docs/system/m138k-devices.md; the image is made by make-card138.py.
"""
import struct
import sys


def check(ok, what):
    if not ok:
        sys.exit(f"FAIL: {what}")


card, kernel = sys.argv[1:3]
with open(card, "rb") as f:
    size = f.seek(0, 2)
    f.seek(0)
    head = f.read(512)
    check(size % 524288 == 0, "size is no multiple of 512 KiB")
    # disk label at byte 64
    lab = head[64:]
    magic, magic2 = struct.unpack_from(">I", lab, 0)[0], struct.unpack_from(">I", lab, 132)[0]
    check(magic == magic2 == 0x82564557, "label magic")
    secsize, = struct.unpack_from(">I", lab, 40)
    total, = struct.unpack_from(">I", lab, 60)
    npart, = struct.unpack_from(">H", lab, 138)
    check(secsize == 512 and total * 512 == size, "label sizes")
    checksum = 0
    for (word,) in struct.iter_unpack(">H", lab[:148 + 16 * npart]):
        checksum ^= word
    check(checksum == 0, "label checksum")
    parts = [struct.unpack_from(">3IBBH", lab, 148 + 16 * i) for i in range(npart)]
    (asize, aoff, _, atype, _, _), (bsize, boff, _, btype, _, _), (csize, coff, *_) = parts[:3]
    check((coff, csize) == (0, total), "partition c")
    check(atype == 7 and aoff == 16384 and aoff + asize <= total, "partition a")
    check(btype == 1 and boff == aoff + asize and boff + bsize <= total, "partition b")
    # boot image, as the ROM reads it: header in sector 8, data after it
    f.seek(8 * 512)
    magic, version, load, length, memory, entry, total_sum = struct.unpack(">7I", f.read(28))
    check(magic == 0x4E383438 and version == 1, "boot header")
    check(load % 16 == 0 and load >= 0x400 and length % 4 == 0 and length <= memory and memory % 4 == 0, "boot sizes")
    check(load + memory <= (1 << 27) - 0x10000 - 1024, "kernel does not end below the ROM's area")
    check(load <= entry < load + length and entry % 2 == 0, "entry")
    check((9 + (length + 511) // 512) <= aoff, "boot image runs into partition a")
    f.seek(9 * 512)
    data = f.read(length)
    check(sum(struct.unpack(f">{length // 4}I", data)) & 0xFFFFFFFF == total_sum, "boot checksum")
    elf = open(kernel, "rb").read()
    e_entry, phoff = struct.unpack_from(">II", elf, 24)
    esize, count = struct.unpack_from(">HH", elf, 42)
    check(e_entry == entry, "entry differs from the ELF file")
    for i in range(count):
        kind, off, _, pa, filesz = struct.unpack_from(">5I", elf, phoff + i * esize)
        if kind == 1 and filesz:
            check(data[pa - load:pa - load + filesz] == elf[off:off + filesz], "kernel differs from the ELF file")
    if len(sys.argv) > 3:
        with open(sys.argv[3], "rb") as r:
            check(r.seek(0, 2) == asize * 512, "root size")
            r.seek(0)
            f.seek(aoff * 512)
            while block := r.read(1 << 20):
                check(f.read(len(block)) == block, "partition a differs from the root file system")
print(f"PASS {card}: {total} sectors, a {asize} at {aoff}, b {bsize} at {boff}; kernel {length} bytes at {load:x}, "
      f"memory {memory}, entry {entry:x}")
