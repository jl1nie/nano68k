#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/nano20k
mini=${NANO_MINI:-build/minimig}
mkdir -p build
if [[ -z ${NANO_MINI:-} && ! -d $mini ]]; then
  git init -q "$mini"
fi
rev=$(sed -n 's/^rev=//p' scripts/prepare-tg68.sh)
[[ $rev =~ ^[a-f0-9]{40}$ ]]
if [[ -z ${NANO_MINI:-} ]] && ! git -C "$mini" cat-file -e "$rev^{commit}" 2>/dev/null; then
  git -C "$mini" fetch --depth=1 https://github.com/MiSTer-devel/Minimig-AGA_MiSTer.git "$rev"
fi
case ${1:-ide} in
  board|sweep)
    run=$(mktemp -d "build/run-$1.XXXXXXXX")
    echo "Build logs: $run/results"
    exec bash scripts/nano-probe.sh "$mini" "$run/results" "$1"
    ;;
  ide) ;;
  *) echo "Expected ide, board or sweep" >&2; exit 2 ;;
esac
if [[ -e $out ]]; then
  echo "Move $out aside before regenerating. Existing project preserved." >&2
  exit 1
fi
work=$(mktemp -d build/project.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
bash scripts/prepare-tg68.sh "$mini" "$work/upstream"
mkdir "$work/project"
dest=$work/project
ip=$work/upstream/rtl/tg68k
cp "$ip"/{TG68K_Pack,TG68K_ALU,entity,TG68KdotC_Kernel}.vhd rtl/mmu/*.{vhd,sv} \
  rtl/m0/m0_probe.sv boards/nano20k/{nano_m0.sv,nano.cst} "$dest/"
echo 'create_clock -name cpu_clk -period 37.037037 [get_ports {clk}]' > "$dest/nano.sdc"
(
  cd "$dest"
  cat <<'HEADER'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE gowin-fpga-project>
<Project>
  <Template>FPGA</Template>
  <Version>5</Version>
  <Device name="GW2AR-18C" pn="GW2AR-LV18QN88C8/I7">gw2ar18c-000</Device>
  <FileList>
HEADER
  for file in TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd tg68_native.vhd TG68KdotC_Kernel.vhd *.sv nano.cst nano.sdc; do
    test -s "$file"
    case "$file" in
      *.vhd) kind=vhdl ;;
      *.sv) kind=verilog ;;
      *) kind=${file##*.} ;;
    esac
    printf '    <File path="%s" type="file.%s" enable="1"/>\n' "$file" "$kind"
  done
  printf '  </FileList>\n</Project>\n'
) > "$dest/nano68k.gprj"
mv "$dest" "$out"
echo "Open $out/nano68k.gprj in GOWIN EDA. Select nano_m0, VHDL 2008, SystemVerilog 2017."
