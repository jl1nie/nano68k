#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pids=(); names=()
run() { # NAME RTL KHZ [+fast]
  iverilog -g2012 -s tb_sdram -P "tb_sdram.CLK_KHZ=$3" -o "$tmp/$1" "$2" sim/sdram_model.sv sim/sdram_board.sv sim/tb_sdram.sv
  timeout 100 vvp "$tmp/$1" ${4:-} >"$tmp/$1.log" 2>&1 & pids+=($!); names+=("$1")
}
rtl=rtl/memory/sdram_ctl.sv
# Slowest and fastest pin delays at both speeds.
run good64 $rtl 64800
run good64f $rtl 64800 +fast
run good81 $rtl 81000
run good81f $rtl 81000 +fast
# Controls: each fault must be caught.
broken() { sed "$2" $rtl >"$tmp/$1.sv"; if cmp -s "$tmp/$1.sv" $rtl; then echo "Control $1 did not apply" >&2; exit 1; fi; run "$1" "$tmp/$1.sv" 81000; }
broken bad_timing 's/cycles(20)/1/'
broken bad_refresh 's/refresh_due <= 1/refresh_due <= 0/'
broken bad_lanes 's/dqm <= ~req_be/dqm <= 0/'
broken bad_row 's/if (last_col)/if (0)/'
broken bad_fair 's/turn_video <= .*;/turn_video <= 0;/'
# Display path with the CPU port saturated, one configuration per speed and mode.
for c in "64800 1 1 +slow" "64800 0 1 +fast" "81000 1 0 +fast" "81000 0 0 +slow"; do
  read -r khz mode depth corner <<<"$c"; n=good_video$khz$mode$depth
  iverilog -g2012 -s tb_mem_video -P "tb_mem_video.CLK_KHZ=$khz" -o "$tmp/$n" $rtl rtl/memory/mem_test.sv \
    rtl/video/scanout.sv sim/sdram_model.sv sim/sdram_board.sv sim/tb_mem_video.sv
  timeout 110 vvp "$tmp/$n" "+mode=$mode" "+depth2=$depth" "$corner" >"$tmp/$n.log" 2>&1 & pids+=($!); names+=("$n")
done
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; wait "${pids[$i]}" && ok=1
  grep -q '^PASS' "$tmp/$n.log" || ok=0
  if [[ $n == good* ]]; then grep -hE '^(PASS|FATAL)' "$tmp/$n.log" || true; (( ok )) || bad=1
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 FATAL "$tmp/$n.log" | sed 's/^[^ ]* [^ ]* //')"; fi
done
exit $bad
