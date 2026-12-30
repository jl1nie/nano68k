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
for m in 0 1; do run "late$m" "$tmp/scan" "+mode=$m" +late; done
want=7
if [[ -n $prim ]]; then
  iverilog -g2012 -s tb_hdmi -o "$tmp/hdmi" "$prim" rtl/video/tmds_encoder.sv boards/nano20k/hdmi_out.sv sim/tb_hdmi.sv
  run hdmi "$tmp/hdmi"; want=8
fi
bad=0
for p in "${pids[@]}"; do wait "$p" || bad=1; done
grep -hE '^(PASS|FATAL)' "$tmp"/*.log || true
(( $(cat "$tmp"/*.log | grep -c '^PASS') == want )) || bad=1
if (( bad )); then tail -n 4 "$tmp"/*.log >&2; exit 1; fi
