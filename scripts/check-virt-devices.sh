#!/bin/bash
# check-virt-devices.sh: interrupt controllers, timer, clock and control of the 138K, and broken variants that must fail.
# Needs Verilator 5. Contract: docs/system/m138k-devices.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
files=(intc clock_ns virt_devices)
build() { # NAME DIRECTORY [OPTION]
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_virt_devices ${3:-} \
  --Mdir "$tmp/$1.o" -o tb "${files[@]/#/$2/}" sim/tb_virt_devices.sv >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
files=("${files[@]/%/.sv}")
broken=( # NAME|FILE|SED
  'priority|intc|s/i = 1; i <= 6; i++) begin active/i = 6; i >= 1; i--) begin active/'
  'mask|intc|s/active\[i\] = irq\[i\] & enable\[i\]/active[i] = irq[i]/'
  'late|intc|s/ipl_n <= ~level;/ipl_d <= ~level; ipl_n <= ipl_d;/;s/logic \[2:0\] level;/logic [2:0] level, ipl_d;/'
  'latch|clock_ns|s/1: q = held;/1: q = now[63:32];/'
  'drift|clock_ns|s/+ 64.(carry)//'                 # at 33.75 MHz, where a clock is not a whole number of ns
  'past|clock_ns|s/reached <= now >= alarm/reached <= now >= alarm \&\& now < alarm + 64/'
  'stale|clock_ns|s/reached \&\& !settle/reached/'
  'keep|clock_ns|s/if (fire \&\& !(wr \&\& a == 5)) pending <= 1/if (fire \&\& enable) pending <= 1/'
  'forget|clock_ns|s/if (!rst_n) begin now/if (reset || !rst_n) begin now/'
  'narrow|virt_devices|s/wire bad = .*/wire bad = 0;/'
  'twice|virt_devices|s/here \&\& !ack \&\& !err/here/'
  'wait|virt_devices|s/command \&\& drained/command/'
  'overlay|virt_devices|s/overlay <= 0;/overlay <= dev_wdata[0];/;s/ \&\& !dev_wdata\[0\])/)/'
)
mkdir "$tmp/good"; cp "${files[@]/#/rtl/system/}" "$tmp/good"
build good "$tmp/good" & jobs=($!); build fast "$tmp/good" -DFAST & jobs+=($!)
for b in "${broken[@]}"; do IFS='|' read -r n f _ <<<"$b"; s=${b#*|*|}
  mkdir "$tmp/$n"; cp "$tmp/good/"* "$tmp/$n"; sed -i "$s" "$tmp/$n/$f.sv"
  cmp -s "$tmp/$n/$f.sv" "$tmp/good/$f.sv" && { echo "Control $n did not apply" >&2; exit 1; }
  build "$n" "$tmp/$n" "$([[ $n == drift ]] && echo -DFAST)" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
pids=(); bad=0
for s in 1 2 3; do for v in good fast; do timeout 60 "$tmp/$v.o/tb" +seed=$s >"$tmp/$v$s.log" 2>&1 & pids+=($!); done; done
for b in "${broken[@]}"; do n=${b%%|*}; timeout 60 "$tmp/$n.o/tb" >"$tmp/$n.log" 2>&1 & pids+=($!); done
for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
for s in 1 2 3; do for v in good fast; do grep -h '^PASS' "$tmp/$v$s.log" || { bad=1; grep -h -m2 'Fatal\|rror' "$tmp/$v$s.log" || echo "$v $s: no result"; }; done; done
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -h -m1 -o 'tb_virt_devices.*' "$tmp/$n.log" | sed 's/.*: //' | cut -c1-90)"; fi; done
exit $bad
