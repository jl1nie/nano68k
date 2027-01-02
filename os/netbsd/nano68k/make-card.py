#!/usr/bin/env python3
"""Make an SD card image: NetBSD label, boot image of the kernel, root file system.

make-card.py KERNEL OUT ROOT.img [SWAP_MIB]
KERNEL is the ELF file netbsd. Layout: docs/os/nano68k-port.md.
"""
import os
import struct
import subprocess
import sys
import tempfile

FIRST = 4096                            # first sector of the file systems
FS_UNUSED, FS_SWAP, FS_BSDFFS = 0, 1, 7


def program(path):
    """Loadable contents of an ELF file: address, bytes, memory size, entry."""
    elf = open(path, "rb").read()
    if elf[:6] != b"\x7fELF\x01\x02" or struct.unpack_from(">H", elf, 18)[0] != 4:
        sys.exit(f"{path}: not a 32-bit m68k ELF file")
    entry, phoff = struct.unpack_from(">II", elf, 24)
    size, count = struct.unpack_from(">HH", elf, 42)
    loads = []
    for i in range(count):
        kind, offset, _, addr, filesz, memsz = struct.unpack_from(">6I", elf, phoff + i * size)
        if kind == 1:
            loads.append((addr, elf[offset:offset + filesz], memsz))
    base = min(addr for addr, _, _ in loads)
    data = bytearray(max(addr + len(d) for addr, d, _ in loads) - base)
    for addr, d, _ in loads:
        data[addr - base:addr - base + len(d)] = d
    return base, data, max(addr + m for addr, _, m in loads) - base, entry


def label(total, parts):
    """NetBSD disk label; parts maps the partition number to (size, offset, type)."""
    def pack(checksum):
        head = struct.pack(">IHH16s16s6I", 0x82564557, 17, 0, b"SD", b"nano68k",
                           512, 63, 16, total // 1008, 1008, total)
        head += struct.pack(">HHI4H3I", 0, 0, 0, 7200, 1, 0, 0, 0, 0, 0) + bytes(40)
        head += struct.pack(">IHHII", 0x82564557, checksum, 8, 8192, 8192)
        for i in range(8):
            size, offset, kind = parts.get(i, (0, 0, FS_UNUSED))
            head += struct.pack(">3IBBH", size, offset, 1024 if kind == FS_BSDFFS else 0,
                                kind, 8 if kind == FS_BSDFFS else 0, 16 if kind == FS_BSDFFS else 0)
        return head
    checksum = 0
    for (word,) in struct.iter_unpack(">H", pack(0)):
        checksum ^= word
    return pack(checksum)


kernel, out, root = sys.argv[1:4]
swap = int(sys.argv[4]) * 2048 if len(sys.argv) > 4 else 0
base, data, memory, entry = program(kernel)
with tempfile.TemporaryDirectory() as tmp:
    open(f"{tmp}/k", "wb").write(data)
    subprocess.run([sys.executable, os.path.join(os.path.dirname(__file__), "../../../scripts/make-boot-image.py"),
                    f"{tmp}/k", f"{tmp}/i", str(base), str(memory), str(entry)], check=True)
    image = open(f"{tmp}/i", "rb").read()
if 8 * 512 + len(image) > FIRST * 512:
    sys.exit("kernel too large for the space before the first partition")
blocks = os.path.getsize(root) // 512
total = FIRST + blocks + swap
total += -total % 1024                  # cards come in units of 512 KiB
parts = {0: (blocks, FIRST, FS_BSDFFS), 2: (total, 0, FS_UNUSED)}
if swap:
    parts[1] = (swap, FIRST + blocks, FS_SWAP)
with open(out, "wb") as f:
    f.seek(64)
    f.write(label(total, parts))
    f.seek(8 * 512)
    f.write(image)
    f.seek(FIRST * 512)
    with open(root, "rb") as r:
        while chunk := r.read(1 << 20):
            f.write(chunk)
    f.truncate(total * 512)
print(f"{out}: {total} sectors, kernel {len(data)} bytes at {base:x}, root {blocks} sectors, swap {swap}")
