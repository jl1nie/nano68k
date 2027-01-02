#!/bin/bash
# check-ddr3.sh: the DDR3 bridge and memory tester against a model of the controller's user side, and broken variants
# that must fail. Needs Verilator 5; about two minutes on 8 cores. Contract: docs/memory/ddr3.md, acceptance 1 and 2
set -euo pipefail
cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
bridge=rtl/memory/ddr3_bridge.sv; tester=rtl/memory/ddr3_tester.sv
slot() { while (( $(jobs -rp | wc -l) >= ${JOBS:-8} )); do wait -n || true; done; }
build() { # NAME BRIDGE TESTER?
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Werror-LATCH --assert --top-module tb_ddr3 \
  -GTESTER="$3" --Mdir "$tmp/$1.o" -o tb "$2" $tester sim/tb_ddr3.sv >"$tmp/$1.build" 2>&1 ||
  { grep -m5 Error "$tmp/$1.build" >&2; return 1; }; }
broken=( # NAME|SED on the bridge
  'mask|s/assign wr_data_mask = ~h_be;/assign wr_data_mask = h_be;/'
  'nowdfrdy|s/ \&\& (!h_write || wr_data_rdy);/;/'
  'noready|s/ \&\& cmd_ready \&\& / \&\& /'
  'overflow|s/!drop \&\& !full \&\& /!drop \&\& /'
  'ninth|s/(m_write || reads != 4.d8)/1'"'"'b1/'
  'binary|s/req_wgray <= gray3(req_wbin + 3.d1)/req_wgray <= req_wbin + 3'"'"'d1/; s/full = req_wgray == (req_rgray_c2 ^ 3.b110)/full = req_wgray == (req_rgray_c2 ^ 3'"'"'b100)/; s/req_rgray <= gray3(req_rbin + 3.d1)/req_rgray <= req_rbin + 3'"'"'d1/'
  'early|s/if (rd_data_valid) begin ans_wbin/if (cmd_en \&\& !h_write) begin ans_wbin/; s/if (rd_data_valid) answers\[ans_wbin\[2:0\]\]/if (rd_data_valid) answers[3'"'"'(ans_wbin - 4'"'"'d1)]/'
  'oldanswer|s/m_rvalid = answer \&\& !m_reset \&\& !drop;/m_rvalid = answer \&\& !m_reset;/; s/!m_reset \&\& !drop \&\& !full/!m_reset \&\& !full/'
  'resetanswer|s/m_rvalid = answer \&\& !m_reset \&\& !drop;/m_rvalid = answer;/'
  'nowait|s/!m_reset \&\& !drop \&\& !full/!m_reset \&\& !full/'
  'swapped|s/h_addr\[14:12\], 3.b000, h_addr\[26:15\]/h_addr[12], h_addr[13], h_addr[14], 3'"'"'b000, h_addr[26:15]/'
  'uncalibrated|s/wire link_n = rst_n \&\& up;/wire link_n = rst_n;/'
  'nowait50|s/32.(high) == CALIB_WAIT - 1/1'"'"'b1/'
  'breaks|s/high <= init_calib_complete ? high + 1.b1 : .0;/if (init_calib_complete) high <= high + 1'"'"'b1;/'
  'lostreset|s/wire link_n = rst_n \&\& up;/wire link_n = rst_n \&\& up \&\& !gone;/'
  'nolost|s/if (up \&\& !init_calib_complete) gone <= 1;/;/'
  'held|s/d_rst_n \&\& !sent \&\& /d_rst_n \&\& /'
)
build good $bridge 0 & jobs=($!)
build tester $bridge 1 & jobs+=($!)
for b in "${broken[@]}"; do n=${b%%|*}; sed "${b#*|}" $bridge >"$tmp/$n.sv"
  cmp -s "$tmp/$n.sv" $bridge && { echo "Control $n did not apply" >&2; exit 1; }
  slot; build "$n" "$tmp/$n.sv" 0 & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done

run() { local log=$1 n=$2; shift 2; slot; timeout 100 "$tmp/$n.o/tb" "$@" >"$tmp/$log.log" 2>&1 & }
good=()
# CPU clock: 25 and 33.75 MHz, faster than the controller's, much slower, and an unrelated one
seed=1
for tc in 40000 29630 13130 97310 31417; do for mode in 1 2; do
  run "r$mode-$tc" good +seed=$seed +mode=$mode +cpu=$tc +n=40000; good+=("r$mode-$tc"); seed=$((seed+1)); done; done
for tc in 40000 29630; do run "lat$tc" good +mode=0 +cpu=$tc +n=2000; good+=("lat$tc"); done
for inject in 0 1 2 3 4 5 6; do run "t$inject" tester +inject=$inject +cpu=40000; good+=("t$inject"); done
run t33 tester +cpu=29630 +seed=7; good+=(t33)
for b in "${broken[@]}"; do n=${b%%|*}; i=0
  for a in "+mode=1 +cpu=40000" "+mode=2 +cpu=13130" "+mode=1 +cpu=97310"; do run "$n-$i" "$n" $a +n=20000; i=$((i+1)); done
done 2>/dev/null
wait 2>/dev/null || true
bad=0
for n in "${good[@]}"; do grep -h '^PASS' "$tmp/$n.log" || { bad=1; echo "$n: $(grep -h -m1 'Fatal\|%Error' "$tmp/$n.log" || echo 'no result')" >&2; }; done
for b in "${broken[@]}"; do n=${b%%|*}
  # caught means: a check of the bench failed, not only that there was no PASS
  failed=$(cat "$tmp/$n"-*.log | grep -m1 'Fatal\|Assertion' || true)
  if [[ -z $failed ]]; then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(sed 's/.*Assertion failed in [^ ]* //' <<<"$failed" | cut -c1-110)"; fi; done
exit $bad
