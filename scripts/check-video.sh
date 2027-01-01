#!/bin/bash
# check-video.sh [PRIM_SIM.v]  Pass the Gowin simlib/gw2a file to add the serial output test.
# Needs Icarus, and Verilator 5 for the portrait picture (docs/video/portrait.md); about three minutes on 24 cores.
set -euo pipefail
prim=${1:+$(realpath "$1")}
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_tmds -o "$tmp/tmds" rtl/video/tmds_encoder.sv sim/tb_tmds.sv
iverilog -g2012 -s tb_scanout -o "$tmp/scan" rtl/video/{scanout,portrait}.sv sim/tb_scanout.sv
pids=()
run() { local n=$1; shift; timeout 300 vvp "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); }
run tmds "$tmp/tmds"
for m in 0 1; do for d in 0 1; do run "scan$m$d" "$tmp/scan" "+mode=$m" "+depth2=$d"; done; done
for m in 0 1; do run "late$m" "$tmp/scan" "+mode=$m" +late; run "pan$m" "$tmp/scan" "+mode=$m" +pan; done
# turn=3 acts as landscape, and mode 1 ignores turn.
run turn3 "$tmp/scan" +mode=0 +turn=3; run turn1m "$tmp/scan" +mode=1 +turn=1; run turn2m "$tmp/scan" +mode=1 +turn=2
want=12
# ---- portrait: both strip widths, then broken variants that must fail
p=rtl/video/portrait.sv
build() { # NAME BW COLS GROUPS SOURCE
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_portrait \
    "-GBW=$2" "-GCOLS=$3" "-GGROUPS=$4" --Mdir "$tmp/$1.o" -o tb rtl/video/scanout.sv "$5" sim/tb_portrait.sv >"$tmp/$1.build" 2>&1 ||
    { grep -m5 -A3 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|TEST|SED
  'direction|frames|s/wire ccw = turn2;/wire ccw = !turn2;/'
  'order|frames|s/cmd_strip <= .*;/cmd_strip <= ccw ? 6'"'"'(STRIPS - 1) - nth : nth;/'
  'early|frames|s/held != 2.d2 \&\&/held != 2'"'"'d3 \&\&/'
  'latebase|pan|s/addr <= frame_base + chunk;/addr <= (cmd_first ? base : frame_base) + chunk; if (cmd_first) frame_base <= base;/'
)
builds=()
build nano 32 16 12 $p & builds+=($!)
build wide 128 64 4 $p & builds+=($!)
for b in "${broken[@]}"; do IFS='|' read -r n t s <<<"$b"
  sed "$s" $p >"$tmp/$n.sv"
  if cmp -s "$tmp/$n.sv" $p; then echo "Control $n did not apply" >&2; exit 1; fi
  build "${n}32" 32 16 12 "$tmp/$n.sv" & builds+=($!)
  build "${n}128" 128 64 4 "$tmp/$n.sv" & builds+=($!)
done
for b in "${builds[@]}"; do wait "$b"; done
direct() { local n=$1; shift; timeout 300 "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); }
for w in nano wide; do
  for turn in 1 2; do for d in 0 1; do for t in frames pan late disable; do
    direct "$w-$t$turn$d" "$tmp/$w.o/tb" "+turn=$turn" "+depth2=$d" "+test=$t"; want=$((want+1))
  done; done; done
  direct "$w-turns" "$tmp/$w.o/tb" +test=turns; want=$((want+1))
done
failing=()
for b in "${broken[@]}"; do IFS='|' read -r n t s <<<"$b"
  for w in 32 128; do for turn in 1 2; do
    timeout 300 "$tmp/$n$w.o/tb" "+turn=$turn" "+test=$t" >"$tmp/$n$w-$turn.caught" 2>&1 & failing+=($!)
  done; done
done
if [[ -n $prim ]]; then
  iverilog -g2012 -s tb_hdmi -o "$tmp/hdmi" "$prim" rtl/video/tmds_encoder.sv boards/nano20k/{hdmi_clock,hdmi_out}.sv sim/tb_hdmi.sv
  for s in 1 2 3 4 5 6 7 8; do run "hdmi$s" "$tmp/hdmi" "+seed=$s"; done; want=$((want+8))
  # With a running clock at least one of the starts must go wrong.
  sed 's/.CE(stop)/.CE(1'"'"'b0)/' boards/nano20k/hdmi_clock.sv >"$tmp/hdmi_clock.sv"
  iverilog -g2012 -s tb_hdmi -o "$tmp/ungated" "$prim" rtl/video/tmds_encoder.sv "$tmp/hdmi_clock.sv" boards/nano20k/hdmi_out.sv sim/tb_hdmi.sv
  caught=0
  for s in 1 2 3 4 5 6 7 8; do timeout 60 vvp "$tmp/ungated" "+seed=$s" >/dev/null 2>&1 || caught=$((caught+1)); done
  echo "Ungated clock: $caught of 8 starts fail"; (( caught )) || exit 1
fi
bad=0
{ for p in "${pids[@]}"; do wait "$p" || bad=1; done; } 2>/dev/null
grep -hE '^(PASS|FATAL)' "$tmp"/*.log || true
(( $(cat "$tmp"/*.log | grep -c '^PASS') == want )) || bad=1
{ for c in "${failing[@]}"; do wait "$c" || true; done; } 2>/dev/null
# caught means: a check of the bench failed in both directions and for both widths
for b in "${broken[@]}"; do n=${b%%|*}
  for f in "$tmp/$n"{32,128}-[12].caught; do
    if grep -q '^PASS' "$f" || ! grep -q 'Fatal' "$f"; then echo "Control $n was not caught: ${f##*/}" >&2; bad=1; fi
  done
  echo "Caught $n: $(grep -h -m1 'Fatal' "$tmp/${n}32-1.caught" | sed 's/.*\(tb_portrait[.:]\)/\1/' | cut -c1-120)"
done
if (( bad )); then tail -n 4 "$tmp"/*.log >&2; exit 1; fi
