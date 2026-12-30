#!/bin/bash
# check-netbsd.sh MINIMIG CARD.img [LOG_DIR]: boot NetBSD 1.6.2 on the simulated system.
# CARD.img comes from os/netbsd/nano68k/build.sh. Needs GHDL and Verilator. Three runs
# side by side, about fifteen minutes: a shell session, card errors, and the regression
# program. Memory timing is approximate here; see sim/fast_memory.sv.
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd); card=$(realpath "${2:?pass a card image}"); logs=${3:-}
[ -z "$logs" ] || { mkdir -p "$logs"; logs=$(cd "$logs" && pwd); }
cd "$(dirname "$0")/.."; root=$PWD; port=$root/os/netbsd/nano68k
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
scripts/prepare-tg68.sh "$mini" "$tmp/build"
( cd "$tmp/build/rtl/tg68k"
  ghdl -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
  ghdl synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel >"$tmp/kernel.v" ) 2>"$tmp/ghdl.log" || { cat "$tmp/ghdl.log" >&2; exit 1; }
sectors=$(( $(stat -c %s "$card") / 512 ))
build() { # KHZ
  verilator --binary --timing -j 8 -O3 --x-assign fast --x-initial fast --noassert -CFLAGS -O3 -Wno-fatal -Wno-lint -Wno-style \
    --top-module tb_netbsd "-GCLK_KHZ=$1" "-GSECTORS=$sectors" --Mdir "$tmp/v$1" "$tmp/kernel.v" rtl/mmu/*.sv \
    rtl/system/{boot_rom,timer,uart,sd_spi,nano_reset,nano_system}.sv rtl/memory/cpu_cache.sv rtl/video/scanout.sv \
    sim/{fast_memory,sd_card,tb_netbsd}.sv >"$tmp/build$1.log" 2>&1 || { grep -A4 Error "$tmp/build$1.log" >&2; return 1; }; }
build 64800 & a=$!; build 81000 & b=$!; wait $a; wait $b
pids=(); names=()
start() { # NAME KHZ ARGUMENTS
  local n=$1 k=$2; shift 2
  timeout 1500 stdbuf -oL "$tmp/v$k/Vtb_netbsd" "+card=$card" "+script=$port/$n.txt" +limit=60000 "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); names+=("$n")
}
start session 64800 "+out=$tmp/after.img"
start faults 81000 +crc=3000 +token=3001 +silent=3002
start regress 81000
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; wait "${pids[$i]}" || true
  if grep -q '^PASS' "$tmp/$n.log"; then echo "$n: $(grep '^PASS' "$tmp/$n.log")"; else echo "FAILED $n" >&2; tail -25 "$tmp/$n.log" >&2; bad=1; fi
  grep -aE '^(ok|BAD) |since mark' "$tmp/$n.log" || true
  [ -z "$logs" ] || cp "$tmp/$n.log" "$logs/"
done
# The copy of /bin/sh made in the session must be on the card itself, block by block.
if ! python3 -I - "$card" "$tmp/after.img" <<'P'
import sys
before, after = (open(p, "rb").read() for p in sys.argv[1:])
def blocks(d):
    count = {}
    for i in range(4096 * 512, len(d), 8192):
        count[d[i:i + 8192]] = count.get(d[i:i + 8192], 0) + 1
    return count
a, b = blocks(before), blocks(after)
new = sum(1 for k in b if any(k) and b[k] == 2 and a.get(k) == 1)
print(f"{new} full blocks copied")
sys.exit(new < 40)
P
then echo "The copied file is not on the card" >&2; bad=1; fi
exit $bad
