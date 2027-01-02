#!/bin/bash
# check-host-link.sh: the PC line (host_link.sv) on both serial ports, and broken variants that must fail.
# Needs Verilator 5; about four minutes on 8 cores. Contract: docs/host/README.md, acceptance 1
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
slot() { while (( $(jobs -rp | wc -l) >= ${JOBS:-8} )); do wait -n || true; done; }
files=(host_link uart serial)
build() { # NAME DIRECTORY OPTION...
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_host_link \
  "${@:3}" --Mdir "$tmp/$1.o" -o tb "$2"/{host_link,uart,serial}.sv sim/tb_host_link.sv >"$tmp/$1.build" 2>&1 ||
  { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|FILE|KIND|SED
  'held|host_link|0|s/wire give_up = paused \&\& /wire give_up = 0 \&\& /'
  'leak|host_link|1|s/held == 0 \&\& b != hello(3.d0)/held == 0 \&\& b != hello(3'"'"'d0) || b == hello(held)/'
  'swallow|host_link|0|s/held <= 0; pend <= 1;/held <= 0;/'
  'nocrc|host_link|1|s/whole = frame_end \&\& crc_next == 0/whole = frame_end/'
  'single|host_link|0|s/dbl <= 1;/dbl <= 0;/'
  'eaten|host_link|1|s/(state == ESC \&\& b == DLE)/1'"'"'b0/'
  'norelease|host_link|0|s/release_all = armed \&\& /release_all = 0 \&\& /'
  'noplain|host_link|1|s/if (framed \&\& silent \&\& !step)/if (0)/'
  'uncut|host_link|0|s/return 12.h7FF;/return d[11:0];/'
  'firstmoves|host_link|1|s/mouse_dx <= have ? \(.*\) : 12.d0;/mouse_dx <= \1;/'
  'stale|host_link|0|s/over = tx \&\& (lk_reset || /over = tx \&\& (/'
  'byekeeps|host_link|1|s/framed_tx <= 0; closing <= 1;/;/'
  'nogiveup|host_link|0|s/if (state != IDLE) begin state <= IDLE; bad <= bad + 1.b1; end/;/'
  'uncounted|host_link|1|s/if (lk_lost) lost <= lost + 1.b1;/;/'
  'resetplain|host_link|0|s/if (lk_reset) dbl <= 0;/if (lk_reset) begin dbl <= 0; framed <= 0; end/'
  'quiet_overrun|uart|0|s/if (lk_put) begin if (rx_used\[4\]) overrun <= 1;/if (lk_put) begin if (rx_used[4]) ;/'
  'mixed|serial|1|s/tx_ready \&\& !lk_req;/tx_ready;/'
)
mkdir "$tmp/good"; for f in "${files[@]}"; do cp "rtl/system/$f.sv" "$tmp/good"; done
jobs=(); builds=()
for k in 0 1; do for hz in 16200000 20250000 25000000; do builds+=("$k.$hz"); slot; build "good$k.$hz" "$tmp/good" -GKIND=$k -GHZ=$hz & jobs+=($!); done
  slot; build "real$k" "$tmp/good" -GKIND=$k -GSCALE=1 & jobs+=($!); done    # the 50 ms, 1 s and 3 s as built
for b in "${broken[@]}"; do IFS='|' read -r n f k _ <<<"$b"; s=${b#*|*|*|}
  mkdir "$tmp/$n"; cp "$tmp/good/"* "$tmp/$n"; sed -i "$s" "$tmp/$n/$f.sv"
  cmp -s "$tmp/$n/$f.sv" "$tmp/good/$f.sv" && { echo "Control $n did not apply" >&2; exit 1; }
  slot; build "$n" "$tmp/$n" -GKIND="$k" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done

run() { local log=$1 n=$2; shift 2; slot; timeout 250 "$tmp/$n.o/tb" "$@" >"$tmp/$log.log" 2>&1 & }
good=()
for v in "${builds[@]}"; do run "good$v" "good$v" +seed=$((RANDOM+1)); good+=("good$v"); done
for k in 0 1; do run "real$k" "real$k" +timers; good+=("real$k"); done
for b in "${broken[@]}"; do n=${b%%|*}; run "${n}0" "$n" +seed=1; run "${n}1" "$n" +seed=2; done 2>/dev/null
wait || true
bad=0
for n in "${good[@]}"; do grep -h '^PASS' "$tmp/$n.log" || { bad=1; echo "$n: $(grep -h -m1 'atal\|rror' "$tmp/$n.log" || echo 'no result')" >&2; }; done
for b in "${broken[@]}"; do n=${b%%|*}
  # caught means: a check of the bench failed, not only that there was no PASS
  failed=$(cat "$tmp/$n"[01].log | grep -m1 'Fatal\|Assertion' || true)
  if [[ -z $failed ]] || grep -q '^PASS' "$tmp/${n}0.log" "$tmp/${n}1.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*Assertion failed in [^ ]* //' <<<"$failed" | cut -c1-110)"; fi; done
exit $bad
