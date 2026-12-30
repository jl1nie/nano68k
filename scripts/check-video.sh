#!/bin/bash
# check-video.sh [PRIM_SIM.v]  Pass the Gowin simlib/gw2a file to add the serial output test.
set -euo pipefail
prim=${1:+$(realpath "$1")}
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_tmds -o "$tmp/tmds" rtl/video/tmds_encoder.sv sim/tb_tmds.sv
iverilog -g2012 -s tb_scanout -o "$tmp/scan" rtl/video/scanout.sv sim/tb_scanout.sv
pids=()
run() { local n=$1; shift; timeout 300 vvp "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); }
run tmds "$tmp/tmds"
for m in 0 1; do for d in 0 1; do run "scan$m$d" "$tmp/scan" "+mode=$m" "+depth2=$d"; done; done
for m in 0 1; do run "late$m" "$tmp/scan" "+mode=$m" +late; run "pan$m" "$tmp/scan" "+mode=$m" +pan; done
want=9
if [[ -n $prim ]]; then
  iverilog -g2012 -s tb_hdmi -o "$tmp/hdmi" "$prim" rtl/video/tmds_encoder.sv boards/nano20k/{hdmi_clock,hdmi_out}.sv sim/tb_hdmi.sv
  for s in 1 2 3 4 5 6 7 8; do run "hdmi$s" "$tmp/hdmi" "+seed=$s"; done; want=17
  # With a running clock at least one of the starts must go wrong.
  sed 's/.CE(stop)/.CE(1'"'"'b0)/' boards/nano20k/hdmi_clock.sv >"$tmp/hdmi_clock.sv"
  iverilog -g2012 -s tb_hdmi -o "$tmp/ungated" "$prim" rtl/video/tmds_encoder.sv "$tmp/hdmi_clock.sv" boards/nano20k/hdmi_out.sv sim/tb_hdmi.sv
  caught=0
  for s in 1 2 3 4 5 6 7 8; do timeout 60 vvp "$tmp/ungated" "+seed=$s" >/dev/null 2>&1 || caught=$((caught+1)); done
  echo "Ungated clock: $caught of 8 starts fail"; (( caught )) || exit 1
fi
bad=0
for p in "${pids[@]}"; do wait "$p" || bad=1; done
grep -hE '^(PASS|FATAL)' "$tmp"/*.log || true
(( $(cat "$tmp"/*.log | grep -c '^PASS') == want )) || bad=1
if (( bad )); then tail -n 4 "$tmp"/*.log >&2; exit 1; fi
