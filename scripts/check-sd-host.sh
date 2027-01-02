#!/bin/bash
# check-sd-host.sh: SD controller of the 138K with a card model, the bus adapter and L2, and broken variants that must fail.
# Needs Verilator 5; about a minute on 20 cores. Contract: docs/system/m138k-devices.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; rtl=rtl/system/sd_host.sv
build() { verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert -Isim --top-module tb_sd_host \
  --Mdir "$tmp/$1.o" -o tb ${3:-} "$2" rtl/system/bus040.sv rtl/memory/l2_cache.sv sim/sd_native.sv sim/tb_sd_host.sv >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|SED
  'crc|s/if (!crc_ok || /if (/'
  'lines|s/crc_ok = .*/crc_ok = crc[0] == 0;/'
  'endbit|s/ || !(wide ? &din : din\[0\])//'
  'respcrc|s/ || (want_crc && ccrc != 0)//'
  'index|s/ || (want_idx && resp\[44:39\] != cmd\[5:0\])//'
  'direction|s/ || (!long_resp && resp\[45\])//'
  'respend|s/if (!cin || (want_crc/if ((want_crc/'
  'accepted|s/{wst, din\[0\]} == 4.b0101/1/'
  'busy|s/if (din\[0\]) begin blocks/if (1) begin blocks/'
  'hold|s/assign hold = .*/assign hold = 0;/'
  'early|s/ && (!to_ram || avail == 0);/;/'
  'flush|s/wire flush = .*/wire flush = 0;/'
  'range|s/^    && {1.b0, seg_a} + .*;/;/'
  'align|s/seg_ok = seg_a\[3:0\] == 0 && /seg_ok = /'
  'half|s/ && (seg_q\[3:0\] == 0 || seg_q\[16:0\] == left)//'
  'gap|s/tail == 8/tail == 1/'
  'cut|s/C_SEND: begin/C_SEND: if (killed) begin cs <= C_TAIL; sd_cmd_oe <= 0; end else begin/'
  'reset|s/if (dev_reset) begin ack <= 0;/if (dev_reset) begin ack <= 0; dma_valid <= 0; d <= A_IDLE;/'
  'count|s/A_BEATS: if (dma_ack) begin/A_BEATS: if (dma_ack) begin if (killed) rp <= wp;/'
  'interrupt|s/irq <= ie && done/irq <= done/'
)
run() { # NAME SEEDS: build, then run
  local fast=; [[ $1 == good ]] || fast="-MAKEFLAGS OPT_FAST=-O0 -MAKEFLAGS OPT_SLOW=-O0 -MAKEFLAGS OPT_GLOBAL=-O0"   # these fail early
  build "$1" "$2" "$fast"; shift 2; for s in "$@"; do timeout 100 "$tmp/$name.o/tb" "+seed=$s" >"$tmp/$name$s.log" 2>&1 & done; wait 2>/dev/null; }
pids=()
for b in 'good|' "${broken[@]}"; do name=${b%%|*}
  sed "${b#*|}" $rtl >"$tmp/$name.sv"
  [[ $name != good ]] && cmp -s "$tmp/$name.sv" $rtl && { echo "Control $name did not apply" >&2; exit 1; }
  if [[ $name == good ]]; then run good "$tmp/good.sv" 1 2 3 4 5 6 & else run "$name" "$tmp/$name.sv" 1 2 & fi; pids+=($!); done 2>/dev/null
for p in "${pids[@]}"; do wait "$p"; done; bad=0
for s in 1 2 3 4 5 6; do grep -h '^PASS' "$tmp/good$s.log" || { bad=1; grep -h -m1 'atal' "$tmp/good$s.log" || echo "seed $s: no result"; }; done
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/${n}1.log" && grep -q '^PASS' "$tmp/${n}2.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(cat "$tmp/$n"[12].log | grep -m1 'atal' | sed 's/.*failed in //' | cut -c1-110)"; fi; done
exit $bad
