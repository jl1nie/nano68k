#!/bin/bash
# check-bus040.sh: random tests of the 138K bus adapter with the second-level cache, and broken variants that must fail.
# Needs Verilator 5. Contract: docs/system/bus040.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; rtl=rtl/system/bus040.sv
build() { verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING --assert --top-module tb_bus040 \
  --Mdir "$tmp/$1.o" -o tb "$2" rtl/memory/l2_cache.sv sim/tb_bus040.sv "${@:3}" >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=(
  'lock|s/dma_valid \&\& lock_n/dma_valid/'
  'owner|s/ta_n = .*/ta_n = !(answer || l2_ack);/'
  'wdata|s/l2_wdata = .*/l2_wdata = d_o;/'
  'turn|s/!cpu_wants || !last_dma/!cpu_wants/'
  'lanes|s/a\[1\] ? 4.b0011 : 4.b1100/4'"'b1100"'/'
  'burst|s/tbi_n = !inhibit/tbi_n = 1/'
  'window|s/l2_bypass = .*/l2_bypass = 0;/'
  'breakpoint|s/ || (ack_cycle \&\& tm == 0)//'
  'edge|s/a < RAM_BYTES/a <= RAM_BYTES/'
  'overlay|s/overlay \&\& rw_n/overlay/'
  'held|s/held <= cpu_wants .*/held <= 0;/'
  'unmapped|s/wire \[26:2\] cpu_addr = .*/wire [26:2] cpu_addr = a[26:2];/'
)
build good $rtl & jobs=($!)
build none $rtl -GFBB=0 & jobs+=($!)                  # without a framebuffer
for b in "${broken[@]}"; do n=${b%%|*}; sed "${b#*|}" $rtl >"$tmp/$n.sv"
  cmp -s "$tmp/$n.sv" $rtl && { echo "Control $n did not apply" >&2; exit 1; }
  build "$n" "$tmp/$n.sv" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
bad=0; pids=()
for s in 1 2 3 4 5 6 7 8; do timeout 60 "$tmp/good.o/tb" +seed=$s >"$tmp/good$s.log" 2>&1 & pids+=($!); done
for b in "${broken[@]}"; do n=${b%%|*}; timeout 60 "$tmp/$n.o/tb" +n=20000 >"$tmp/$n.log" 2>&1 & pids+=($!); done
timeout 60 "$tmp/none.o/tb" +n=20000 >"$tmp/good9.log" 2>&1 & pids+=($!)
for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
for s in 1 2 3 4 5 6 7 8 9; do grep -h '^PASS' "$tmp/good$s.log" || { bad=1; grep -h -m2 'Fatal\|rror' "$tmp/good$s.log" || echo "good $s: no result"; }; done
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -h -m1 -o 'tb_bus040.*' "$tmp/$n.log" | sed 's/.*: //' | cut -c1-90)"; fi; done
exit $bad
