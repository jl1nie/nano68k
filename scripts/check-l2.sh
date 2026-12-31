#!/bin/bash
# check-l2.sh: random tests of the second-level cache, and broken variants that must fail. Needs Verilator 5. Contract: docs/memory/l2.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; rtl=rtl/memory/l2_cache.sv
build() { verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING --assert --top-module tb_l2 \
  --Mdir "$tmp/$1.o" -o tb "$2" sim/tb_l2.sv >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=(
  'dirty|s/| (r_write ? my_half : 2.b00)/| (r_write \&\& !found ? my_half : 2'"'b00"')/'
  'victim|s/wire evict = .*/wire evict = 0;/'
  'enables|s/bank_be\[b\] = r_burst ? 4.hF : r_be/bank_be[b] = 4'"'hF"'/'
  'dirtyhalf|s/if (!keep\[upper\]) bank_be/bank_be/'
  'tagbit|s/tags\[w\].tag == r_addr\[26:15\]/tags[w].tag[10:0] == r_addr[25:15]/'
  'wrap|s/rdata <= bank_out\[word + way\]; ack/rdata <= bank_out[word + way + r_addr[2]]; ack/'
  'halves|s/(whole ? my_half : hit/(whole ? 2'"'b11"' : hit/'
  'order|s/wire go = .*/wire go = 1;/'
  'bypass|s/if (go \&\& !r_bypass) begin/if (go) begin/'
)
build good $rtl & jobs=($!)
for b in "${broken[@]}"; do n=${b%%|*}; sed "${b#*|}" $rtl >"$tmp/$n.sv"
  cmp -s "$tmp/$n.sv" $rtl && { echo "Control $n did not apply" >&2; exit 1; }
  build "$n" "$tmp/$n.sv" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
bad=0; pids=()
for m in 0 1 2; do for s in 1 2; do timeout 60 "$tmp/good.o/tb" +mode=$m +seed=$s +n=200000 >"$tmp/good$m$s.log" 2>&1 & pids+=($!); done; done
for b in "${broken[@]}"; do n=${b%%|*}; for m in 0 1; do timeout 100 "$tmp/$n.o/tb" +mode=$m +n=30000 >"$tmp/$n$m.log" 2>&1 & pids+=($!); done; done
for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
for m in 0 1 2; do for s in 1 2; do grep -h '^PASS' "$tmp/good$m$s.log" || { bad=1; grep -h -m2 'Fatal\|rror' "$tmp/good$m$s.log" || echo "good $m $s: no result"; }; done; done
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/${n}0.log" && grep -q '^PASS' "$tmp/${n}1.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -h -m1 -o 'tb_l2: .*\|Assertion.*' "$tmp/$n"[01].log | head -1 | cut -c1-90)"; fi; done
exit $bad
