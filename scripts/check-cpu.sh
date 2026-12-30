#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
rev=484b1b9042684a97decaa1f4caea3f916484e580
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "${1:?pass a Minimig-AGA_MiSTer clone}" archive "$rev" rtl/tg68k | tar -x -C "$tmp"
cd "$tmp"
g=${GHDL:-ghdl}
sed '/^architecture /,$d' rtl/tg68k/TG68K_MMU030.vhd > entity.vhd
"$g" -a --std=08 -fsynopsys rtl/tg68k/{TG68K_Pack,TG68K_ALU}.vhd entity.vhd "$root/sim/cpu_link.vhd" rtl/tg68k/TG68KdotC_Kernel.vhd "$root/sim/${TB:-tb_m0}.vhd"
iverilog -g2012 -s tb_cpu_link -o link "$root"/rtl/mmu/*.sv "$root/sim/tb_cpu_link.sv"
mkfifo cpu.tx cpu.rx
timeout 15 vvp link >trace &
pid=$!
timeout 15 "$g" --elab-run --std=08 -fsynopsys "${TB:-tb_m0}" --ieee-asserts=disable-at-0 --assert-level=error "${@:2}"
wait "$pid"
grep "descriptor 00002004" trace
if [[ ${TB:-tb_m0} == tb_restart ]]; then
  test "$(grep -c "^fault ack " trace)" = 1
  grep "^fault ack 00001000$" trace
fi
if [[ ${2:-} == -gnested=true ]]; then
  test "$(grep -c '^held fault 00003' trace)" -ge 250
fi
