#!/bin/bash
# console138k.sh NAME: synthesis and place and route of a circuit of the Tang Console 138K (hello, picture or system)
# with GOWIN EDA on the Windows side, started from WSL. Nothing is loaded into a board: boards/console138k/*/README.md.
# GW_SH: another gw_sh.exe. GOWIN_WORK: where to build; default nano68k-gowin in the Windows temporary directory.
# PLACE_OPTION: 0 to 4; default 2 for the test circuits and 3 for system.
# RAM_MIB: the memory the computer of system uses, 16, 32, 64 or 128 (default).
# For system, sources that are not in this repository:
#   AP68040_RTL   rtl directory in what scripts/fetch-ap68040.sh makes
#   DDR3_EXAMPLE  ddr_memory/ddr_memory_test_uart/src of Sipeed's TangMega-138K-example (../boards/console138k/README.md)
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:-}
case $name in
  hello|picture) place=${PLACE_OPTION:-2} ;;
  system) place=${PLACE_OPTION:-3}
    : "${AP68040_RTL:?set AP68040_RTL, see the top of this script}" "${DDR3_EXAMPLE:?set DDR3_EXAMPLE, see the top of this script}"
    for f in "$AP68040_RTL/ap68040.sv" "$AP68040_RTL/gen/ap68040_upkg.sv" "$AP68040_RTL/fpu/ap040_fpu.v" \
      "$DDR3_EXAMPLE"/{ddr3_memory_interface/ddr3_memory_interface.v,gowin_pll/gowin_pll.v,gowin_pll/gowin_pll_mod.v,pll_init.v}; do
      [[ -f $f ]] || { echo "Missing $f" >&2; exit 1; }
    done ;;
  *) echo "usage: console138k.sh hello|picture|system" >&2; exit 2 ;;
esac
ram=${RAM_MIB:-128}
[[ $ram =~ ^(16|32|64|128)$ ]] || { echo "RAM_MIB must be 16, 32, 64 or 128" >&2; exit 2; }
[[ $place == [0-4] ]] || { echo "PLACE_OPTION must be 0 to 4" >&2; exit 2; }
gw=${GW_SH:-/mnt/c/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/bin/gw_sh.exe}
if [[ -z ${GOWIN_WORK:-} ]]; then GOWIN_WORK=$(wslpath "$(cd /mnt/c && cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")/nano68k-gowin; fi
mkdir -p "$GOWIN_WORK"
d=$(mktemp -d "$GOWIN_WORK/${WORK_PREFIX:-a4}-$name.XXXXXX")
mkdir "$d/src" "$d/run"
b=boards/console138k
if [[ $name == system ]]; then
  mkdir "$d/rtl" "$d/ip"
  cp -r "$AP68040_RTL"/gen "$AP68040_RTL"/fpu "$d/rtl/"
  cp "$AP68040_RTL"/ap68040*.sv "$d/rtl/"
  cp -r "$DDR3_EXAMPLE"/{ddr3_memory_interface,gowin_pll,pll_init.v} "$d/ip/"
  cp $b/system/{system.sv,system.cst,system.sdc} $b/tc_pll.sv $b/tc_video.sv rtl/memory/{ddr3_bridge,l2_cache,mem_share}.sv \
    rtl/system/{m138k_system,boot_rom040,bus040,virt_devices,intc,clock_ns,serial,host_link,sd_host,display,input138}.sv \
    rtl/video/{scanout,portrait,scan_fetch,blit,tmds_encoder}.sv "$d/src/"
  cp $b/system/build.tcl "$d/sys.tcl"
  # RAM_BYTES is a parameter of the top module; the copy gets it.
  sed -i "s/RAM_BYTES = 32'h0800_0000/RAM_BYTES = 32'd$((ram * 1048576))/" "$d/src/system.sv"
  grep -q "RAM_BYTES = 32'd$((ram * 1048576))" "$d/src/system.sv"
  echo "Build in $d, place_option $place"
else
  cp $b/tc_pll.sv $b/tc_console.sv rtl/system/uart.sv $b/$name/*.sv $b/$name/$name.{cst,sdc} "$d/src/"
  [[ $name == picture ]] && cp $b/tc_video.sv rtl/video/tmds_encoder.sv "$d/src/"
  cp $b/test.tcl "$d/"
  build=$(date +%y%m%d%H%M)
  # The build number is a parameter of the top module; the copy gets it.
  sed -i "s/parameter int BUILD = 0\$/parameter int BUILD = 32'd$build/" "$d/src/$name.sv"
  grep -q "BUILD = 32'd$build" "$d/src/$name.sv"
  { cat "$d/test.tcl"; printf 'run syn\nrun pnr\n'; } >"$d/sys.tcl"
  sed -i "s/^if {\[llength \$argv\].*/set argv [list $name $build ..\/src]/" "$d/sys.tcl"
  echo "Build $build in $d, place_option $place"
fi
sed -i "s/^set_option -place_option .*/set_option -place_option $place/" "$d/sys.tcl"
grep -qx "set_option -place_option $place" "$d/sys.tcl"
(cd "$d/run" && "$gw" ../sys.tcl >gowin.log 2>&1) || true
fs=$d/run/impl/pnr/project.fs
if [[ ! -f $fs ]]; then grep -E '^(ERROR|WARN)' "$d/run/gowin.log" | head -40 >&2; echo "No bitstream, see $d/run/gowin.log" >&2; exit 1; fi
echo "Bitstream: $fs"
echo "Reports:   $d/run/impl/pnr/project.rpt.txt, project.pin.html, project_tr_content.html"
