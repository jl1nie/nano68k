#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$root/scripts/prepare-tg68.sh" "$1" "$tmp/build"
cd "$tmp/build/rtl/tg68k"
g=${GHDL:-ghdl}
"$g" -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd \
  "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
iverilog -g2012 -tnull -s tg68_bridge "$root"/rtl/mmu/*.sv
"$g" synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel > "$tmp/kernel.v"
iverilog -g2012 -s tb_probe -o "$tmp/probe" "$tmp/kernel.v" "$root"/rtl/mmu/*.sv \
  "$root/rtl/m0/m0_probe.sv" "$root/sim/tb_probe.sv"
timeout 8 vvp "$tmp/probe"
iverilog -g2012 -s tb_nano -o "$tmp/nano" "$tmp/kernel.v" "$root"/rtl/mmu/*.sv \
  "$root/rtl/m0/m0_probe.sv" "$root/boards/nano20k/nano_m0.sv" "$root/sim/tb_nano.sv"
timeout 15 vvp "$tmp/nano"
