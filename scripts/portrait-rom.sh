#!/bin/bash
# portrait-rom.sh OUT [KHZ]: boot ROM with the portrait test pictures, OUT/boot_rom.sv, to build in place of
# rtl/system/boot_rom.sv. Needs an m68k gcc (CROSS). KHZ is the CPU clock, 16200 or 20250.
set -euo pipefail
out=$(realpath "$1"); khz=${2:-16200}; cd "$(dirname "$0")/.."; x=${CROSS:-m68k-linux-gnu-}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
printf '.text\n.globl start\n.long 0xC000\n.long start\nstart: jsr run\n1: bra.s 1b\n' >"$tmp/s.S"
"${x}gcc" -m68030 -msoft-float -O2 -ffreestanding -fno-builtin -DCLOCK="${khz}000u" -c sim/portrait_rom.c -o "$tmp/c.o"
"${x}as" -m68030 -o "$tmp/s.o" "$tmp/s.S"
"${x}ld" -N -e start -Ttext=0x41000000 -o "$tmp/t.elf" "$tmp/s.o" "$tmp/c.o"
"${x}objcopy" -O binary "$tmp/t.elf" "$tmp/t.bin"
size=$(stat -c %s "$tmp/t.bin"); (( size <= 8192 )) || { echo "ROM is $size bytes" >&2; exit 1; }
"${x}objdump" -h "$tmp/t.elf" | awk '$2 ~ /^\.(data|bss)/ && $3 !~ /^0+$/ {found = 1} END {exit !found}' && { echo "no RAM data allowed" >&2; exit 1; }
{ sed '/rom\[[0-9]*\] = /,$d' rtl/system/boot_rom.sv
  od -An -v -tx1 -w2 "$tmp/t.bin" | awk '{printf "    rom[%d] = 16'\''h%s%s;\n", NR-1, $1, $2}'
  printf '  end\n  always_ff @(posedge clk) q <= rom[a];\nendmodule\n'; } >"$out/boot_rom.sv"
echo "ROM is $size bytes"
