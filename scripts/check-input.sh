#!/bin/bash
# check-input.sh: the keyboard and mouse circuit of the 138K, and broken variants that must fail.
# Needs Verilator 5; about a minute on 8 cores. Contract: docs/system/input138.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; rtl=rtl/system/input138.sv
slot() { while (( $(jobs -rp | wc -l) >= ${JOBS:-8} )); do wait -n || true; done; }
build() { verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_input138 \
  "${@:3}" --Mdir "$tmp/$1.o" -o tb "$2" sim/tb_input138.sv >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|SED
  'onestage|s/wire \[3:0\] ev = sync1 ^ seen;/wire [3:0] ev = sync0 ^ seen;/'
  'unheld|s/if (ev\[s\]) kbd_cur\[s\] <= kbd_hold\[s\];/if (ev[s]) kbd_cur[s] <= {kbd_modifiers[s], kbd_keys[s]};/'
  'repeats|s/want\[s\] = kbd_cur\[s\] != kbd_last\[s\];/want[s] = kbd_cur[s] != kbd_last[s] || ev[s];/'
  'wraps|s/return s\[16\] == s\[15\] ? .*/return s[15:0];/'
  'wheelwraps|s/return s\[8\] == s\[7\] ? .*/return s[7:0];/'
  'norate|s/wait_left\[s\] <= HW.(HOLD - 1);/wait_left[s] <= 0;/'
  'slowbutton|s/btn_cur\[s\] != btn_last\[s\] || ((/(btn_cur[s] != btn_last[s] \&\& wait_left[s] == 0) || ((/'
  'dropped|s/if (grant\[s\]) kbd_last\[s\] <= kbd_cur\[s\];/if (grant[s] || count[5]) kbd_last[s] <= kbd_cur[s];/'
  'sumcleared|s/add16(grant\[2+s\] ? 16.sd0 : sum_x\[s\], ev\[2+s\] ? mouse_hold\[s\]\[31:20\] : 12.d0)/grant[2+s] ? 16'"'"'sd0 : add16(sum_x[s], ev[2+s] ? mouse_hold[s][31:20] : 12'"'"'d0)/'
  'nolost|s/lost <= state_lost || /lost <= /'
  'readpops|s/wire pop = wr \&\& addr\[4:2\] == 3.d5 \&\& wdata\[0\]/wire pop = (wr \&\& addr[4:2] == 3'"'"'d5 \&\& wdata[0] || go \&\& !we \&\& addr[4:2] == 3'"'"'d4)/'
  'emptypop|s/wdata\[0\] \&\& count != 0;/wdata[0];/'
  'lateirq|s/irq <= inten_next \&\& count_next != 0;/irq <= inten \&\& count != 0;/'
  'sizes|s/bad = be != 4.hF;/bad = 0;/'
  'aliased|s/go = first \&\& !bad \&\& addr\[11:5\] == 0/go = first \&\& !bad/'
  'noreset|s/if (!rst_n || dev_reset) begin/if (!rst_n) begin/'
  'keptstate|s/kbd_cur <= 0; kbd_last <= 0;/kbd_last <= 0;/'
)
jobs=()
slot; build good $rtl & jobs+=($!)
slot; build ms8 $rtl -GCLOCK_HZ=25000000 & jobs+=($!)          # the 8 ms as built
slot; build block $rtl -GBLOCK=1 & jobs+=($!)                  # the queue in block RAM, as on the Nano
for b in "${broken[@]}"; do n=${b%%|*}
  sed "${b#*|}" $rtl >"$tmp/$n.sv"; cmp -s "$tmp/$n.sv" $rtl && { echo "Control $n did not apply" >&2; exit 1; }
  slot; build "$n" "$tmp/$n.sv" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done

run() { local log=$1 n=$2; shift 2; slot; timeout 100 "$tmp/$n.o/tb" "$@" >"$tmp/$log.log" 2>&1 & }
good=()
# CPU clocks of 25, 29, 31.5 and 33.75 MHz against USB's 48, each seed another pair of phases
s=0; for h in 20 17.241 15.873 14.815; do for i in 1 2; do s=$((s+1)); run "good$s" good +half=$h +seed=$((RANDOM*10+s)); good+=("good$s"); done; done
run ms8 ms8 +seed=$((RANDOM+1)) +n=300; good+=(ms8)
run block20 block +seed=$((RANDOM+1)); run block15 block +seed=$((RANDOM+1)) +half=14.815; good+=(block20 block15)
for b in "${broken[@]}"; do n=${b%%|*}; run "${n}0" $n +seed=1; run "${n}1" $n +seed=2 +half=14.815; done 2>/dev/null
wait || true
bad=0
for n in "${good[@]}"; do grep -h '^PASS' "$tmp/$n.log" || { bad=1; echo "$n: $(grep -h -m1 'atal\|rror' "$tmp/$n.log" || echo 'no result')" >&2; }; done
for b in "${broken[@]}"; do n=${b%%|*}
  # caught means: a check of the bench or an assertion failed, not only that there was no PASS
  failed=$(cat "$tmp/$n"[01].log | grep -m1 'Fatal\|%Error\|Assertion' || true)
  if [[ -z $failed ]] || { grep -q '^PASS' "$tmp/${n}0.log" && grep -q '^PASS' "$tmp/${n}1.log"; }; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*\(tb_[a-z0-9_]*[.:]\)/\1/' <<<"$failed" | cut -c1-120)"; fi; done
exit $bad
