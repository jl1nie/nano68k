#!/bin/bash
# check-serial.sh: serial port of the 138K, behind the other devices, and broken variants that must fail.
# Needs Verilator 5. Contract: docs/system/m138k-devices.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
files=(intc clock_ns virt_devices serial)
build() { # NAME DIRECTORY [OPTION]
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_serial ${3:-} \
  --Mdir "$tmp/$1.o" -o tb "${files[@]/#/$2/}" sim/tb_serial.sv >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
files=("${files[@]/%/.sv}")
broken=( # NAME|FILE|SED
  'middle|serial|s/rx_time <= div >> 1/rx_time <= div - 1/'
  'glitch|serial|s/rx_state <= rx ? IDLE : DATA/rx_state <= DATA/'
  'overrun|serial|s/if (rx_used\[8\]) overrun <= 1; else rx_in/if (rx_used[8]) overrun <= 1; rx_in/'
  'full|serial|s/addr\[3:2\] == 0 \&\& tx_room/addr[3:2] == 0/'
  'empty|serial|s/addr\[3:2\] == 0 \&\& rx_ready/addr[3:2] == 0/'
  'half|serial|s/tx_used <= 128/tx_used <= 129/'
  'early|serial|s/rx_ready <= rx_used != 0/rx_ready <= rx_used != 0 || store/;s/if (rx_ready) rdata/if (rx_used != 0 || rx_ready) rdata/'
  'stale|serial|s/tx_ready <= tx_used != 0;/tx_ready <= tx_used != 0 || push;/'
  'lost|serial|s/if (!rx) framing <= 1;/if (!rx) framing <= 1; if (wr \&\& addr[3:2] == 1 \&\& wdata[3]) overrun <= 0; else/'
  'break|serial|s/rx_s\[2:1\] == 2.b10/!rx_s[2]/'
  'narrow|serial|s/bad = be != 4.hF/bad = 0/'
  'twice|serial|s/sel \&\& !ack \&\& !err/sel/'
  'slow|serial|s/wdata\[15:0\] < 16 ? 16.d16 : //'
  'flush|serial|s/if (!rst_n) begin div/if (!rst_n || dev_reset) begin div/'
  'idle|serial|s/idle = tx_used == 0 \&\& !tx_busy/idle = tx_used == 0/'
  'mirror|serial|s/ \&\& addr\[11:4\] == 0//'
)
mkdir "$tmp/good"; cp "${files[@]/#/rtl/system/}" "$tmp/good"
build good "$tmp/good" & jobs=($!); build fast "$tmp/good" -DFAST & jobs+=($!)
for b in "${broken[@]}"; do IFS='|' read -r n f _ <<<"$b"; s=${b#*|*|}
  mkdir "$tmp/$n"; cp "$tmp/good/"* "$tmp/$n"; sed -i "$s" "$tmp/$n/$f.sv"
  cmp -s "$tmp/$n/$f.sv" "$tmp/good/$f.sv" && { echo "Control $n did not apply" >&2; exit 1; }
  build "$n" "$tmp/$n" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
pids=(); bad=0
for s in 1 2 3; do for v in good fast; do timeout 60 "$tmp/$v.o/tb" +seed=$s >"$tmp/$v$s.log" 2>&1 & pids+=($!); done; done
for b in "${broken[@]}"; do n=${b%%|*}; timeout 60 "$tmp/$n.o/tb" >"$tmp/$n.log" 2>&1 & pids+=($!); done
for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
for s in 1 2 3; do for v in good fast; do grep -h '^PASS' "$tmp/$v$s.log" || { bad=1; grep -h -m2 'Fatal\|rror' "$tmp/$v$s.log" || echo "$v $s: no result"; }; done; done
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -h -m1 -o 'tb_serial.*' "$tmp/$n.log" | sed 's/.*: //' | cut -c1-90)"; fi; done
exit $bad
