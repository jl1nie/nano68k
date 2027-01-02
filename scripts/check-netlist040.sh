#!/bin/bash
# check-netlist040.sh AP68040_RTL [NETLIST.vo]: the routed netlist of the 138K's CPU against its RTL, clock by clock,
# on programs of our acceptance tests. Contract: docs/m0/ap68040-acceptance.md, "Netlist check".
# AP68040_RTL is the rtl directory scripts/fetch-ap68040.sh makes. Without NETLIST.vo, GOWIN EDA builds one from
# WSL (GW_SH, GOWIN_WORK as in console138k.sh; about 20 minutes). Needs m68k binutils, python3 and Docker with
# nano68k-sim:verilator (IMAGE). GOWIN_SIMLIB: simlib/gw5a of GOWIN EDA, for the comparison of the cell models; it is
# read in place and never copied. CONFIGS: sweep configurations (through copyback uncached trace half; empty: no
# sweep, about 2 minutes); JOBS. KEEP: a directory for the logs.
set -euo pipefail
[[ $# == 1 || $# == 2 ]] || { echo "usage: check-netlist040.sh AP68040_RTL [NETLIST.vo]" >&2; exit 2; }
r=$(cd "$1" && pwd); vo=${2:+$(realpath "$2")}
cd "$(dirname "$0")/.."; repo=$PWD
image=${IMAGE:-nano68k-sim:verilator}; jobs=${JOBS:-$(nproc)}; export CONFIGS=${CONFIGS-through copyback half}
gw=${GW_SH:-/mnt/c/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/bin/gw_sh.exe}
simlib=${GOWIN_SIMLIB:-${gw%/bin/*}/simlib/gw5a}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
in_image() { docker run --rm --user "$(id -u):$(id -g)" -v "$repo":/repo:ro -v "$r":/rtl:ro -v "$tmp":/w -w /w "$@"; }

if [[ -z $vo ]]; then
  if [[ -z ${GOWIN_WORK:-} ]]; then GOWIN_WORK=$(wslpath "$(cd /mnt/c && cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")/nano68k-gowin; fi
  mkdir -p "$GOWIN_WORK"; d=$(mktemp -d "$GOWIN_WORK/a8-top.XXXXXX"); mkdir "$d/src" "$d/run" "$d/rtl"
  cp -r "$r"/gen "$r"/fpu "$r"/ap68040*.sv "$d/rtl/"; cp sim/ap040/netlist_top.sv "$d/src/"
  echo 'create_clock -name cpu_clk -period 29.63 [get_ports {clk}]' >"$d/src/netlist_top.sdc"
  { # the files and options of boards/console138k/system/build.tcl, with netlist_top alone
    sed -n '/^set_device/p;/^set r /,/ap040_fpu.v/p' boards/console138k/system/build.tcl
    printf 'add_file ../src/%s\n' netlist_top.sv netlist_top.sdc
    echo 'set_option -top_module netlist_top'
    grep -E '^set_option -(verilog_std|include_path|place_option|route_option|looplimit)|^foreach o ' boards/console138k/system/build.tcl
    printf '%s\n' 'set_option -gen_verilog_sim_netlist 1' 'run syn' 'run pnr'
  } >"$d/sys.tcl"
  echo "Building the netlist in $d"
  (cd "$d/run" && "$gw" ../sys.tcl >gowin.log 2>&1) || true
  vo=$d/run/impl/pnr/project.vo
  [[ -f $vo ]] || { grep '^ERROR' "$d/run/gowin.log" >&2; echo "No netlist, see $d/run/gowin.log" >&2; exit 1; }
fi
echo "Netlist: $vo ($(sha256sum "$vo" | cut -c1-16))"
cp "$vo" "$tmp/netlist.vo"
python3 -I scripts/check-netlist040.py "$tmp/netlist.vo" "$tmp"

# the cell models against the vendor's
docker run --rm -v "$repo":/repo:ro -v "$simlib":/simlib:ro -w /repo/sim/ap040 "$image" sh -c \
  'iverilog -g2012 -I . -s tb_gowin_cells -o /tmp/cells.vvp tb_gowin_cells.sv /simlib/prim_sim.v && vvp -n /tmp/cells.vvp' >"$tmp/cells.log"
grep -E '^(PASS|FAIL)' "$tmp/cells.log" | sed 's/^/Cell models: /'; grep -q '^PASS' "$tmp/cells.log"

x=${CROSS:-m68k-linux-gnu-}
for n in sweep checks arith; do
  "${x}as" -g -m68040 -I sim/ap040 -o "$tmp/$n.o" "sim/ap040/$n.S"
  "${x}ld" -e start -Ttext=0 --section-start=.rodata=0x4000 --section-start=.param=0x7F00 -o "$tmp/$n.elf" "$tmp/$n.o"
  "${x}objcopy" -O binary "$tmp/$n.elf" "$tmp/$n.bin"
  od -An -v -tx1 -w4 "$tmp/$n.bin" | tr -d ' ' >"$tmp/$n.hex"
done
for m in lut rom; do python3 -I scripts/check-netlist040.py --mutate "$tmp/netlist.vo" "$tmp/$m.vo" $m; done

cat >"$tmp/build.sh" <<'IN'
# NAME NETLIST
verilator --binary --timing -j 8 --build-jobs 8 -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING \
  --output-split 20000 --output-split-cfuncs 2000 +define+AP040_NETLIST -I/w -I/repo/sim/ap040 -I/rtl -I/rtl/fpu \
  --top-module tb_ap040 --Mdir /w/$1 -o tb /rtl/ap68040_pkg.sv /rtl/gen/ap68040_upkg.sv \
  $(ls /rtl/ap68040*.sv | grep -v _pkg) /rtl/fpu/ap040_fpu.v /repo/sim/ap040/gowin_cells.v /w/$2 \
  /repo/sim/ap040/tb_ap040.sv >/w/build_$1.log 2>&1 || { grep -m10 Error /w/build_$1.log; exit 1; }
IN
start=$SECONDS
in_image "$image" sh -c 'for m in "net netlist" "lut lut" "rom rom"; do set -- $m; bash /w/build.sh obj_$1 $2.vo & p="${p-} $!"; done
  for i in $p; do wait $i || exit 1; done'
echo "Benches built in $((SECONDS - start)) s"

n=$(grep -c "^ snip" sim/ap040/snippets.inc)
{ # TAG PROGRAM OPTIONS
  echo "arith arith +mode=0 +limit=3000000"
  echo "check-0-slow checks +first=0 +half=1 +wait=7"; echo "check-0 checks +first=0 +half=0"
  for m in 1 2 3; do echo "check-$m checks +first=$m +half=0"; echo "check-$m-slow checks +first=$m +half=1 +wait=7"; done
  for c in $CONFIGS; do
    case $c in
      through) o="+mode=0" ;;
      copyback) o="+mode=20 +wait=7 +irq=1" ;;
      uncached) o="+mode=40 +half=1" ;;
      trace) o="+mode=20 +sr=8000" ;;
      half) o="+mode=0 +half=1 +wait=15 +irq=1" ;;
      *) echo "unknown configuration $c" >&2; exit 2 ;;
    esac
    for ((i = n - 1; i >= 0; i--)); do printf '%s.%d sweep +first=%x +last=%x %s\n' "$c" "$i" "$i" "$i" "$o"; done
  done
} >"$tmp/jobs"
start=$SECONDS
in_image -e JOBS="$jobs" "$image" sh -c 'xargs -P "$JOBS" -L1 sh -c '\''t=$0; p=$1; shift; ./obj_net/tb "+prog=/w/$p.hex" "+dump=/w/$t.mem" "$@" >"$t.log" 2>&1'\'' <jobs
  # the mutants: the first program, which must differ
  for m in lut rom; do timeout 300 ./obj_$m/tb +prog=/w/checks.hex +first=0 +limit=600000 >mutant_$m.log 2>&1 || true; done'
echo "Simulated in $((SECONDS - start)) s with $jobs jobs"

fail=0
python3 -I scripts/check-ap68040.py "$tmp" "$n" "${x}addr2line" || fail=1
mapfile -t logs < <(awk -v d="$tmp" '{ print d "/" $1 ".log" }' "$tmp/jobs")
awk '/^LOCKSTEP/ { split($2, c, "="); split($3, d, "="); runs++; clocks += c[2]; differing += d[2] } /^DIFF/ { print }
  END { printf "Lockstep: %d runs, %.0f clocks compared, %.0f differing\n", runs, clocks, differing; exit differing != 0 }' \
  "${logs[@]}" || fail=1
[[ $(grep -lh '^LOCKSTEP' "${logs[@]}" | wc -l) -eq ${#logs[@]} ]] || { echo "FAIL: a run did not report"; fail=1; }
grep -q '^END done=1 .*protocol=0' "$tmp/arith.log" || { echo "FAIL: arith did not end"; fail=1; }
for m in lut rom; do
  if grep -qE '^LOCKSTEP.* differing=[1-9]' "$tmp/mutant_$m.log"; then echo "Mutant $m caught: $(grep -m1 ^DIFF "$tmp/mutant_$m.log" | cut -c1-120)"
  else echo "FAIL: mutant $m not caught"; tail -3 "$tmp/mutant_$m.log"; fail=1; fi
done
[[ -z ${KEEP:-} ]] || cp "$tmp"/*.log "$KEEP"/
(( fail == 0 )) && echo "PASS netlist check" || { echo "FAIL netlist check"; exit 1; }
