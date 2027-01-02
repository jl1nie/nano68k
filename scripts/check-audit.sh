#!/bin/bash
# check-audit.sh MINIMIG            restart cases on lowered RTL
# check-audit.sh NETLIST.vo PRIM.v  same cases on a Gowin post-route netlist
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -d $1 ]]; then
  "$root/scripts/prepare-tg68.sh" "$1" "$tmp/build"
  cd "$tmp/build/rtl/tg68k"
  g=${GHDL:-ghdl}
  "$g" -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd \
    "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
  "$g" synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel > "$tmp/kernel.v"
  dut=("$tmp/kernel.v" "$root"/rtl/mmu/*.sv "$root/rtl/m0/m0_audit.sv")
else
  dut=("$1" "${2:?pass the Gowin simlib/gw2a/prim_sim.v}")
fi
iverilog -g2012 -s tb_audit -o "$tmp/test" "${dut[@]}" "$root/sim/tb_audit.sv"
pids=()
for t in none protect fetch movem discard nested; do
  timeout 100 vvp "$tmp/test" "+$t" >"$tmp/$t.log" 2>&1 &
  pids+=($!)
done
if [[ -d $1 ]]; then   # RTL only: the same cases with memory wait states
  for w in 1 2 3 4; do for t in none protect fetch movem discard nested; do
    timeout 100 vvp "$tmp/test" "+$t" "+waits=$w" >"$tmp/$t.w$w.log" 2>&1 &
    pids+=($!)
  done; done
fi
timeout 100 vvp "$tmp/test" +norepair >"$tmp/norepair.log" 2>&1 & control=$!
bad=0
for p in "${pids[@]}"; do wait "$p" || bad=1; done
grep -hE '^(PASS|FATAL)' "$tmp"/*.log | sort
grep -q '^PASS nested reset recovery' "$tmp/nested.log" || bad=1
for t in none protect fetch movem discard; do grep -q '^PASS' "$tmp/$t.log" || bad=1; done
if wait "$control"; then echo "Negative control passed unexpectedly" >&2; bad=1; fi
if (( bad )); then tail -n 5 "$tmp"/*.log >&2; exit 1; fi
echo "PASS audit: six restart cases, negative control rejected"
