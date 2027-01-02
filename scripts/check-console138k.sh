#!/bin/bash
# check-console138k.sh: the test circuits T1 and T2 of the Tang Console 138K at their pins, with models of the PLL,
# OSER10 and ELVDS_OBUF, and broken variants that must fail. Needs Verilator 5; some minutes.
# Contract: docs/system/console138k.md, acceptance
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
b=boards/console138k
src="$b/tc_pll.sv $b/tc_console.sv $b/tc_video.sv $b/hello/hello.sv $b/picture/pattern.sv $b/picture/picture.sv"
slot() { while (( $(jobs -rp | wc -l) >= ${JOBS:-8} )); do wait -n || true; done; }
build() { # NAME TOP FILE REPLACEMENT [verilator options]: FILE, one of the sources, is replaced if given
  local name=$1 top=$2 old=$3 new=$4 f list=(); shift 4
  for f in $src; do [[ $f == "$old" ]] && f=$new; list+=("$f"); done
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module "$top" \
    "$@" --Mdir "$tmp/$name.o" -o tb sim/console138k_prims.sv rtl/system/uart.sv rtl/video/{tmds_encoder,scanout,portrait}.sv \
    "${list[@]}" sim/tb_hello.sv sim/tb_picture.sv >"$tmp/$name.build" 2>&1 ||
    { echo "Build $name failed" >&2; grep -m8 -A3 Error "$tmp/$name.build" >&2; return 1; }; }
broken=( # NAME|TEST|FILE|SED
  "pins|boot|$b/hello/hello.sv|s/pin_a <= {card_y13, key_f4, key_aa13};/pin_a <= {card_y13, key_aa13, key_f4};/"
  "baud|boot|$b/hello/hello.sv|s/DIVISOR = 434,/DIVISOR = 468,/"
  "pll|boot|$b/tc_pll.sv|s/.ODIV1_SEL(10)/.ODIV1_SEL(12)/"
  "meter|boot|$b/hello/hello.sv|s/hz <= {edges, 5'd0}/hz <= 32'({edges, 4'd0})/"
  "noecho|boot|$b/tc_console.sv|s/q\[7:0\] != \"?\"/q[7:0] != 8'h00/"
  "queuelose|echo|$b/tc_console.sv|s/wire push = arrived && wanted && !used\[12\];/wire push = arrived \&\& wanted \&\& !used[12] \&\& !printing;/"
  "queuesmall|echo|$b/tc_console.sv|s/used\[12\]/used[5]/g"
  "echobit|echo|$b/tc_console.sv|s/queue\[wp\[11:0\]\] <= q\[7:0\];/queue[wp[11:0]] <= {q[7] \&\& !q[6], q[6:0]};/"
  "lanes|picture|$b/tc_video.sv|s/assign lane\[0\] = blue;/assign lane[0] = green;/; s/assign lane\[1\] = green;/assign lane[1] = blue;/"
  "mirror|picture|$b/picture/pattern.sv|s/default: begin u <= cx; /default: begin u <= 11'd1279 - cx; /"
  "direction|picture|$b/picture/pattern.sv|s/2'd1: begin u <= 11'd719 - 11'(cy); v <= cx; end/2'd1: begin u <= 11'(cy); v <= 11'd1279 - cx; end/"
  "edge|picture|$b/picture/pattern.sv|s/u == wide - 11'd1/u == wide - 11'd2/"
  "sync|picture|$b/picture/pattern.sv|s/hs1 <= cx >= 11'd1390/hs1 <= cx >= 11'd1389/"
  "nofive|picture|$b/picture/picture.sv|s/assign hdmi_5v = 1'b1;/assign hdmi_5v = 1'b0;/"
)
builds=()
build hello tb_hello - - & builds+=($!)
build fast tb_hello - - -GDIVISOR=16 & builds+=($!)
build picture tb_picture - - & builds+=($!)
for x in "${broken[@]}"; do IFS='|' read -r n t f s <<<"$x"
  sed "$s" "$f" >"$tmp/$n.sv"
  if cmp -s "$tmp/$n.sv" "$f"; then echo "Control $n did not apply" >&2; exit 1; fi
  opt=(); top=tb_hello
  [[ $t == echo ]] && opt=(-GDIVISOR=16)
  [[ $t == picture ]] && top=tb_picture
  slot; build "$n" $top "$f" "$tmp/$n.sv" "${opt[@]}" & builds+=($!)
done
for j in "${builds[@]}"; do wait "$j"; done
run() { # LOG NAME TEST
  local args=()
  [[ $3 == boot ]] && args=(+test=boot)
  [[ $3 == echo ]] && args=(+test=echo +noclocks)
  slot; timeout 900 "$tmp/$2.o/tb" "${args[@]}" >"$tmp/$1.log" 2>&1 & }
run boot hello boot; run echo fast echo; run pic picture picture
for x in "${broken[@]}"; do IFS='|' read -r n t f s <<<"$x"; run "x-$n" "$n" "$t"; done
wait 2>/dev/null || true
bad=0
for n in boot echo pic; do
  grep -h '^  \|^PASS' "$tmp/$n.log" || true
  grep -q '^PASS' "$tmp/$n.log" || { bad=1; echo "$n: $(grep -h -m1 'Fatal\|%Error\|Assertion' "$tmp/$n.log" || echo 'no result')" >&2; }
done
for x in "${broken[@]}"; do IFS='|' read -r n t f s <<<"$x"
  # caught means: a check of the bench failed, not only that there was no PASS
  failed=$(grep -m1 'Fatal\|Assertion failed' "$tmp/x-$n.log" || true)
  if [[ -z $failed ]] || grep -q '^PASS' "$tmp/x-$n.log"; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*tb_\(hello\|picture\)[^:]*[:)] *//' <<<"$failed" | cut -c1-100)"; fi
done
exit $bad
