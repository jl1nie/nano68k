#!/bin/bash
# check-blit20.sh: the Nano's BitBLT in the whole memory system, its speed, and broken variants that must fail.
# Needs Verilator 5; about three minutes on 8 cores. Contract: docs/video/blit20.md. The controller's burst port is in check-sdram.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sources=(rtl/system/{boot_rom,timer,uart,sd_spi,host_link,input138,nano_system}.sv rtl/memory/{sdram_ctl,cpu_cache,cpu_sdram}.sv
         rtl/video/{scanout,portrait,blit20}.sv)
build() { # NAME KHZ [FILE SED]
  local src=("${sources[@]}")
  if [[ $# -gt 2 ]]; then
    local f=$tmp/$1.sv
    sed "$4" "$3" >"$f"
    if cmp -s "$f" "$3"; then echo "Control $1 did not apply" >&2; return 1; fi
    src=("${src[@]/#$3/$f}")
  fi
  verilator --binary --timing -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style --assert --top-module tb_blit20 "-GCLK_KHZ=$2" \
    --Mdir "$tmp/v$1" -o tb "${src[@]}" sim/sdram_fast.sv sim/tb_blit20.sv >"$tmp/$1.build" 2>&1 ||
    { grep -m5 -A3 Error "$tmp/$1.build" >&2; return 1; }
}
broken=( # NAME|FILE|SED
  'direction|rtl/video/blit20.sv|s/back <= copy [^;]*;/back <= 0;/'
  'kept_at_start|rtl/video/blit20.sv|s/assign purge = running ^ ran;/assign purge = !running \&\& ran;/'
  'kept_at_end|rtl/video/blit20.sv|s/assign purge = running ^ ran;/assign purge = running \&\& !ran;/'
  'two_lines|rtl/memory/cpu_cache.sv|s/wire replace = .*;/wire replace = 0;/'
  'false_busy|rtl/memory/cpu_cache.sv|s/assign purging = forget || dropping;/assign purging = forget || single;/'
  'mask|rtl/video/blit20.sv|s/(at_lead ? lead : 16.hffff)/16'"'"'hffff/'
  'no_wait|rtl/system/nano_system.sv|s/ \&\& drained;/;/'
  'outside|rtl/memory/sdram_ctl.sv|s/nxt <= req_burst ? .*;/nxt <= sum;/'
  'late_color|rtl/video/blit20.sv|s/wire \[31:0\] color = .*;/wire [31:0] color = {16{fg}};/'
)
names=(64800 81000)
builds=(); for k in 64800 81000; do build $k $k & builds+=($!); done
for b in "${builds[@]}"; do wait "$b"; done
for group in 0 3 6; do
  builds=()
  for b in "${broken[@]:group:3}"; do IFS='|' read -r n f s <<<"$b"; build "$n" 81000 "$f" "$s" & builds+=($!); done
  for b in "${builds[@]}"; do wait "$b"; done
done
pids=()
run() { local log=$1 v=$2; shift 2; timeout 250 "$tmp/v$v/tb" "$@" >"$tmp/$log.log" 2>&1 & pids+=($!); }
for k in 64800 81000; do run "good$k" $k +n=1000; run "speed$k" $k +speed; done
bad=0
{ for p in "${pids[@]}"; do wait "$p" || bad=1; done; } 2>/dev/null
for k in 64800 81000; do for n in good speed; do
  grep -hE '^(PASS|speed)|Fatal' "$tmp/$n$k.log" || true
  grep -q '^PASS' "$tmp/$n$k.log" || { echo "FAILED $n at $k kHz" >&2; bad=1; }
done; done
pids=()
for b in "${broken[@]}"; do n=${b%%|*}; run "$n" "$n" +n=300; done
{ for p in "${pids[@]}"; do wait "$p" || true; done; } 2>/dev/null
for b in "${broken[@]}"; do n=${b%%|*}
  if grep -q '^PASS' "$tmp/$n.log" || ! grep -q 'Fatal' "$tmp/$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 Fatal "$tmp/$n.log" | sed 's/.*Assertion failed in [^ ]* //' | cut -c1-130)"; fi
done
exit $bad
