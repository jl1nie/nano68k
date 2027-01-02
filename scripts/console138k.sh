#!/bin/bash
# console138k.sh NAME: synthesis and place and route of a test circuit of the Tang Console 138K (hello or picture)
# with GOWIN EDA on the Windows side, started from WSL. Nothing is loaded into a board: boards/console138k/*/README.md.
# GW_SH: another gw_sh.exe. GOWIN_WORK: where to build; default nano68k-gowin in the Windows temporary directory.
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:-}
case $name in hello|picture) ;; *) echo "usage: console138k.sh hello|picture" >&2; exit 2 ;; esac
gw=${GW_SH:-/mnt/c/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/bin/gw_sh.exe}
if [[ -z ${GOWIN_WORK:-} ]]; then GOWIN_WORK=$(wslpath "$(cd /mnt/c && cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")/nano68k-gowin; fi
mkdir -p "$GOWIN_WORK"
d=$(mktemp -d "$GOWIN_WORK/a9-$name.XXXXXX")
mkdir "$d/src" "$d/run"
b=boards/console138k
cp $b/tc_pll.sv $b/tc_console.sv rtl/system/uart.sv $b/$name/*.sv $b/$name/$name.{cst,sdc} "$d/src/"
[[ $name == picture ]] && cp rtl/video/tmds_encoder.sv "$d/src/"
cp $b/test.tcl "$d/"
build=$(date +%y%m%d%H%M)
# The build number is a parameter of the top module; the copy gets it.
sed -i "s/parameter int BUILD = 0\$/parameter int BUILD = 32'd$build/" "$d/src/$name.sv"
grep -q "BUILD = 32'd$build" "$d/src/$name.sv"
{ cat "$d/test.tcl"; printf 'run syn\nrun pnr\n'; } >"$d/sys.tcl"
sed -i "s/^if {\[llength \$argv\].*/set argv [list $name $build ..\/src]/" "$d/sys.tcl"
echo "Build $build in $d"
(cd "$d/run" && "$gw" ../sys.tcl >gowin.log 2>&1) || true
fs=$d/run/impl/pnr/project.fs
if [[ ! -f $fs ]]; then grep -E '^(ERROR|WARN)' "$d/run/gowin.log" | head -40 >&2; echo "No bitstream, see $d/run/gowin.log" >&2; exit 1; fi
echo "Bitstream: $fs"
echo "Reports:   $d/run/impl/pnr/project.rpt.txt, project.pin.html, project_tr_content.html"
