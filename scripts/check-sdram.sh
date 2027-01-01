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
broken bad_timing 's/int RCD = [^,]*,/int RCD = 1,/'
broken bad_refresh 's/refresh_due <= 1/refresh_due <= 0/'
broken bad_lanes 's/dqm <= ~req_be/dqm <= 0/'
broken bad_row 's/if (new_row)/if (0)/'
broken bad_rowstep 's/wire new_row = .*;/wire new_row = \&at[7:0];/'
broken bad_step 's/inc <= pick_video ? v_step/inc <= pick_video ? 6'"'"'d1/'
broken bad_fair 's/{last_c, last_v} <= .*;/{last_c, last_v} <= 0;/'
broken bad_enables 's/req_be <= left == .*;/req_be <= 4'"'"'hf;/'
broken bad_recovery 's/if (left == 4.d1 || new_row) tm/if (new_row) tm/'
broken bad_wrap 's/nxt <= req_burst ? .*;/nxt <= sum;/'
broken bad_burstdata 's/dq_o <= req_burst ? b_wdata : req_data;/dq_o <= req_data;/'
# Display path with the CPU port saturated, one configuration per speed and mode.
video() { # NAME KHZ ARGUMENTS...
  local n=$1 khz=$2; shift 2
  [[ -e $tmp/video$khz ]] || iverilog -g2012 -s tb_mem_video -P "tb_mem_video.CLK_KHZ=$khz" -o "$tmp/video$khz" $rtl sim/mem_test.sv \
    rtl/video/{scanout,portrait}.sv sim/sdram_model.sv sim/sdram_board.sv sim/tb_mem_video.sv
  timeout 280 vvp "$tmp/video$khz" "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); names+=("$n")
}
for c in "64800 1 1 +slow" "64800 0 1 +fast" "81000 1 0 +fast" "81000 0 0 +slow"; do
  read -r khz mode depth corner <<<"$c"; video good_video$khz$mode$depth $khz "+mode=$mode" "+depth2=$depth" "$corner"
done
# Landscape (turn 0) and both portrait directions, both depths and clocks; prints the CPU port's throughput.
for khz in 64800 81000; do for depth in 0 1; do for turn in 0 1 2; do
  corner=+slow; (( (depth + turn) % 2 )) && corner=+fast
  video good_turn$khz$depth$turn $khz +mode=0 "+depth2=$depth" "+turn=$turn" "$corner" +measure
done; done; done
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; wait "${pids[$i]}" && ok=1
  grep -q '^PASS' "$tmp/$n.log" || ok=0
  if [[ $n == good* ]]; then grep -hE '^(PASS|FATAL|CPU)' "$tmp/$n.log" || true; (( ok )) || { echo "FAILED $n: $(grep -m1 FATAL "$tmp/$n.log" || tail -n 1 "$tmp/$n.log")" >&2; bad=1; }
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 FATAL "$tmp/$n.log" | sed 's/^[^ ]* [^ ]* //')"; fi
done
exit $bad
