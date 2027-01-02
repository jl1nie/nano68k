#!/bin/bash
# check-system138k.sh RTL: circuit T4 of the Tang Console 138K at its pins (CPU, boot ROM, bridge, a model of the DDR3
# controller, PLLs and serialisers, a card model), and broken variants of the top that must fail. RTL is the rtl
# directory of the pinned AP68040, or its version for Gowin. Needs Verilator 5; about two minutes on 20 cores.
# Contract: docs/system/console138k.md
set -euo pipefail
r=$(cd "${1:?pass the AP68040 rtl directory}" && pwd); cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
b=boards/console138k; top=$b/system/system.sv
build() { # NAME TOPFILE
  verilator --binary --timing --build-jobs 2 -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING --assert --top-module tb_system138 \
    --Mdir "$tmp/$1.o" -o tb -I"$r" -I"$r/fpu" sim/console138k_prims.sv \
    "$r/ap68040_pkg.sv" "$r/gen/ap68040_upkg.sv" $(ls "$r"/ap68040*.sv | grep -v _pkg) "$r/fpu/ap040_fpu.v" \
    rtl/system/{m138k_system,boot_rom040,bus040,virt_devices,intc,clock_ns,serial,host_link,sd_host,display,input138}.sv \
    rtl/video/{scanout,portrait,scan_fetch,blit,tmds_encoder}.sv rtl/memory/{l2_cache,mem_share,ddr3_bridge}.sv \
    $b/tc_pll.sv $b/tc_video.sv "$2" sim/sd_native.sv sim/tb_system138.sv >"$tmp/$1.build" 2>&1 ||
    { echo "Build $1 failed" >&2; grep -m8 -A3 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|TEST|SED on the top
  "cut|late|s/else if (between) released <= 1'b1;/else released <= 1'b1;/"
  "nocal|late|s/missing == 4'd0;/(missing \& 4'b1011) == 4'd0;/"
  "needvideo|novideo|s/missing == 4'd0;/missing == 4'd0 \&\& video_lock;/"
  "nokey|run|s/wire \[3:0\] missing = {pressed,/wire [3:0] missing = {1'b0,/"
  "bounce|run|s/else if (differs == 32'(DEBOUNCE - 1))/else if (1'b1)/"
  "keyddr|run|s/ip_rst_n <= lock_s\[1\] \&\& after_lock == '1;/ip_rst_n <= lock_s[1] \&\& after_lock == '1 \&\& !pressed;/"
  "ledlost|run|s/(lost_s\[1\] || phase)/phase/"
  "cmddriven|run|s/assign sd_cmd = sd_cmd_oe ? sd_cmd_o : 1'bz;/assign sd_cmd = sd_cmd_o;/"
  "datreversed|run|s/sd_dat_oe\[i\] ? sd_dat_o\[i\]/!sd_dat_oe[i] ? sd_dat_o[i]/"
  "silent|nomem|s/printing <= 1'b1; idx <= '0;/printing <= 1'b0; idx <= '0;/"
  "early|nocpu|s/later ? SECOND : 2 \* SECOND/SECOND/"
)
build good $top & jobs=($!)
for x in "${broken[@]}"; do IFS='|' read -r n t s <<<"$x"
  sed "$s" $top >"$tmp/$n.sv"; cmp -s "$tmp/$n.sv" $top && { echo "Control $n did not apply" >&2; exit 1; }
  build "$n" "$tmp/$n.sv" & jobs+=($!)
done
for j in "${jobs[@]}"; do wait "$j"; done
run() { # LOG BUILD TEST
  local args=(+test=$3)
  case $3 in nocpu) args+=(+deadpll=16) ;; nomem) args+=(+nomempll) ;; novideo) args+=(+deadpll=14) ;; esac
  timeout 600 "$tmp/$2.o/tb" "${args[@]}" >"$tmp/$1.log" 2>&1 || true; }
good=(run late nocpu nomem novideo)
for t in "${good[@]}"; do run $t good $t & done
for x in "${broken[@]}"; do IFS='|' read -r n t s <<<"$x"; run "x-$n" "$n" "$t" & done
wait
bad=0
for t in "${good[@]}"; do grep -h '^PASS' "$tmp/$t.log" || { bad=1; echo "$t: $(grep -h -m1 'atal\|%Error' "$tmp/$t.log" || echo 'no result')" >&2; }; done
for x in "${broken[@]}"; do IFS='|' read -r n t s <<<"$x"
  # caught means: a check of the bench failed, not only that there was no PASS
  failed=$(grep -m1 'Fatal\|%Fatal\|Assertion failed' "$tmp/x-$n.log" || true)
  if [[ -z $failed ]] || grep -q '^PASS' "$tmp/x-$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*Assertion failed in [^:]*: *//; s/.*tb_system138[^ ]* //' <<<"$failed" | cut -c1-110)"; fi
done
exit $bad
