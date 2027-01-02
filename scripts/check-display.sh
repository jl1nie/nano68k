#!/bin/bash
# check-display.sh: the shared memory port, line fetch, display and BitBLT of the 138K, and broken variants that must fail.
# The portrait picture: docs/video/portrait.md.
# Needs Verilator 5; about three minutes on 20 cores. Contract: docs/video/display138.md
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
share=rtl/memory/mem_share.sv; fetch=rtl/video/scan_fetch.sv; disp=rtl/system/display.sv; blit=rtl/video/blit.sv
slot() { while (( $(jobs -rp | wc -l) >= 8 )); do wait -n || true; done; }
build() { verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module "$2" \
  --Mdir "$tmp/$1.o" -o tb "${@:3}" >"$tmp/$1.build" 2>&1 || { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
build_share() { build "$1" tb_mem_share "$2" sim/tb_mem_share.sv; }
build_fetch() { build "$1" tb_scan_fetch "$2" rtl/memory/mem_share.sv rtl/video/{scanout,portrait}.sv sim/tb_scan_fetch.sv; }
build_disp() { build "$1" tb_display "$2" rtl/video/{scanout,portrait,scan_fetch,blit}.sv sim/tb_display.sv; }
build_turn() { build "$1" tb_portrait_mem "$2" rtl/memory/mem_share.sv rtl/video/{scanout,portrait}.sv sim/tb_portrait_mem.sv; }
build_blit() { build "$1" tb_blit "$2" rtl/memory/{mem_share,l2_cache}.sv sim/tb_blit.sv; }
share_broken=( # NAME|SED
  'owner|s/owner\[head\] : 3/owner[head + 3'"'d1"'] : 3/'
  'priority|s/wire \[1:0\] pick = .*/wire [1:0] pick = l2 ? 2'"'d1"' : blit ? 2'"'d2"' : 2'"'d0"';/'
  'ninth|s/reads != 4.d8/reads != 4'"'d9"'/'
  'changed|s/wire \[1:0\] sel = locked ? held : pick;/wire [1:0] sel = pick;/'
  'turn|s/!(blit_turn \&\& s_valid\[2\])/1'"'b1"'/'
  'overtake|s/!(!blit_turn \&\& s_valid\[1\])/!(!blit_turn \&\& can[1])/'
)
fetch_broken=(
  'oneless|s/depth2 ? 4.d10 : 4.d5/depth2 ? 4'"'d9"' : 4'"'d4"'/'
  'oldkept|s/skip <= flight_next; fill/skip <= junk || !enable ? 5'"'d0"' : flight_next; fill/'
  'abandoned|s/wire drop = .*/wire drop = !enable;/'
)
turn_broken=( # scan_fetch.sv in the portrait picture
  'halves|s/half <= addr\[2\];/half <= 0;/'
  'stride|s/(turned ? 14.(by) : 14.d1)/14'"'"'d1/'
  'kept|s/skip <= flight_next; fill/skip <= junk || !enable ? 5'"'"'d0 : flight_next; fill/'
)
disp_broken=(
  'settle|s/wire settled = quiet\[6\];/wire settled = quiet[1];/'
  'live|s/if (!on || differs) begin enable <= 0; quiet <= 0; end/if (!on) begin enable <= 0; quiet <= 0; end else if (differs) begin two_now <= two; palette_now <= palette; end/'
  'samevalue|s/if (!on || differs)/if (!on || differs || wr \&\& addr[4:2] == 3'"'d3"')/'
  'sizes|s/bad = be != 4.hF || /bad = /'
  'unlisted|s/ || (addr\[11:5\] != 0 \&\& !blit_page)//'
  'blitirq|s/ || (blitted_next \&\& inten_next\[2\])//'
  'blitclear|s/(blitted \&\& !(clear \&\& wdata\[4\]))/blitted/'
  'blitalias|s/wire own = wr \&\& !blit_page;/wire own = wr;/'
  'unmasked|s/(framed_next \&\& inten_next\[0\]) || (late_next \&\& inten_next\[1\])/framed_next || late_next/'
  'lateirq|s/(framed_next \&\& inten_next\[0\]) || (late_next \&\& inten_next\[1\])/(framed \&\& inten[0]) || (late \&\& inten[1])/'
  'noreset|s/if (!rst_n || dev_reset) begin/if (!rst_n) begin/'
  'noclear|s/(framed \&\& !(clear \&\& wdata\[0\]))/framed/'
  'liveturn|s/.turn(turn_now)/.turn(turn)/'
  'noturnbit|s/rdata <= {26.d0, 1.b1, blitted/rdata <= {26'"'"'d0, 1'"'"'b0, blitted/'
  'noturn|s/{turn, two, on} <= wdata\[3:0\];/{two, on} <= wdata[1:0];/'
)
blit_broken=(
  'direction|s/wire overlap_back = .*;/wire overlap_back = 1'"'"'b0;/'
  'maskedge|s/>> high) >> 1)/>> high))/'
  'nol2wait|s/SYNC: if (l2_idle)/SYNC: if (1'"'"'b1)/'
  'earlydone|s/assign done = (line_over/assign done = ((put || (state == MERGE \&\& any == 0))/'
  'fifthread|s/reads < 3.d4/reads < 3'"'"'d5/g'
  'nomerge|s/wire shared_edge = .*;/wire shared_edge = 1'"'"'b0;/;s/wire v_need = .*;/wire v_need = rop != 0;/'
  'opaque|s/wire see_through = .*;/wire see_through = 1'"'"'b0;/'
  'toprows|s/back ? drow - drow_step : drow + drow_step/drow + drow_step/'
  'noshift|s/(sh1 << {sbit\[5:3\], 3.d0}) >> 56/sh1 >> 56/'
  'busywrite|s/wire set = wr \&\& !busy/wire set = wr/'
  'dropped|s/if (m_ready) m_valid <= 0;/if (m_ready || dev_reset) m_valid <= 0;/'
  'readearly|s/wire ahead_ok = .*/wire ahead_ok = !see_through;/'
)
jobs=()
slot; build_disp disp $disp & jobs+=($!)
slot; build_share share $share & jobs+=($!)
slot; build_fetch fetch $fetch & jobs+=($!)
slot; build_blit blit $blit & jobs+=($!)
slot; build_turn turned $fetch & jobs+=($!)
for b in "${share_broken[@]}" "${fetch_broken[@]}" "${disp_broken[@]}" "${blit_broken[@]}"; do n=${b%%|*}
  if [[ " ${share_broken[*]} " == *" $b "* ]]; then src=$share; kind=share
  elif [[ " ${fetch_broken[*]} " == *" $b "* ]]; then src=$fetch; kind=fetch
  elif [[ " ${blit_broken[*]} " == *" $b "* ]]; then src=$blit; kind=blit; else src=$disp; kind=disp; fi
  sed "${b#*|}" $src >"$tmp/$n.sv"
  cmp -s "$tmp/$n.sv" $src && { echo "Control $n did not apply" >&2; exit 1; }
  slot; "build_$kind" "$n" "$tmp/$n.sv" & jobs+=($!); done
for b in "${turn_broken[@]}"; do n=${b%%|*}
  sed "${b#*|}" $fetch >"$tmp/turn_$n.sv"
  cmp -s "$tmp/turn_$n.sv" $fetch && { echo "Control $n did not apply" >&2; exit 1; }
  slot; build_turn "turn_$n" "$tmp/turn_$n.sv" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done

run() { local log=$1 n=$2; shift 2; slot; timeout 200 "$tmp/$n.o/tb" "$@" >"$tmp/$log.log" 2>&1 & }
good=()
for m in 0 1; do for s in 1 2 3; do run "share$m$s" share +mode=$m +seed=$((RANDOM*100+s)) +n=200000; good+=("share$m$s"); done; done
for d in 0 1; do for l in 1 16 64; do run "fetch$d-$l" fetch +depth2=$d +lat=$l +seed=$((RANDOM+1)); good+=("fetch$d-$l"); done; done
run fetchblit fetch +depth2=1 +lat=64 +blit +seed=$((RANDOM+1)); good+=(fetchblit)
# portrait through mem_share: latency 1, 16 and 64, both directions and depths, L2 and BitBLT busy
for c in "1 1 0" "1 2 1" "16 1 1" "16 2 0" "64 1 1" "64 2 1" "64 1 0" "64 2 0"; do read -r l t d <<<"$c"
  run "turn$l-$t$d" turned +turn=$t +depth2=$d +lat=$l +blit +seed=$((RANDOM+1)); good+=("turn$l-$t$d"); done
for b in "${turn_broken[@]}"; do n=turn_${b%%|*}; run "${n}0" $n +turn=1 +depth2=0 +lat=64; run "${n}1" $n +turn=2 +depth2=1 +lat=64; done
for b in "${share_broken[@]}"; do n=${b%%|*}; run "${n}0" $n +mode=0 +n=30000; run "${n}1" $n +mode=1 +n=30000; done
for b in "${fetch_broken[@]}"; do n=${b%%|*}; run "${n}0" $n +depth2=0 +lat=64; run "${n}1" $n +depth2=1 +lat=64; done
run disp25 disp +seed=$((RANDOM+1)); run disp34 disp +half=14.7 +seed=$((RANDOM+1)); good+=(disp25 disp34)
for b in "${disp_broken[@]}"; do n=${b%%|*}; run "${n}0" $n +seed=1; run "${n}1" $n +seed=2 +half=14.7; done
for l in 1 16 64; do run "blit$l" blit +lat=$l +seed=$((RANDOM+1)); good+=("blit$l"); done
run blitspeed blit +speed; good+=(blitspeed)
for b in "${blit_broken[@]}"; do n=${b%%|*}; run "${n}0" $n +lat=16 +seed=1; run "${n}1" $n +lat=64 +seed=2; done
wait || true
bad=0
for n in "${good[@]}"; do grep -h '^PASS' "$tmp/$n.log" || { bad=1; echo "$n: $(grep -h -m1 'atal\|rror' "$tmp/$n.log" || echo 'no result')" >&2; }; done
grep -h '^speed' "$tmp/blitspeed.log" || true
for b in "${share_broken[@]}" "${fetch_broken[@]}" "${disp_broken[@]}" "${blit_broken[@]}" "${turn_broken[@]/#/turn_}"; do n=${b%%|*}
  # caught means: a check of the bench or an assertion failed, not only that there was no PASS
  failed=$(cat "$tmp/$n"[01].log | grep -m1 'Fatal\|%Error\|Assertion' || true)
  if [[ -z $failed ]] || { grep -q '^PASS' "$tmp/${n}0.log" && grep -q '^PASS' "$tmp/${n}1.log"; }; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*\(tb_[a-z_]*[.:]\)/\1/' <<<"$failed" | cut -c1-120)"; fi; done
exit $bad
