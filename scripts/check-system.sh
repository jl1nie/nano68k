#!/bin/bash
# check-system.sh MINIMIG: CPU bridge, then the boot program on the whole system.
# Needs GHDL, Icarus and Verilator. With m68k binutils the ROM is compared too.
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd)
cd "$(dirname "$0")/.."; root=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
if command -v "${CROSS:-m68k-linux-gnu-}as" >/dev/null; then scripts/build-rom.sh check; else echo "SKIP ROM comparison: no m68k assembler"; fi
pids=(); names=()
start() { local n=$1; shift; timeout 110 "$@" >"$tmp/$n.log" 2>&1 & pids+=($!); names+=("$n"); }
bridge() { # NAME RTL KHZ [+fast]
  iverilog -g2012 -s tb_cpu_sdram -P "tb_cpu_sdram.CLK_KHZ=$3" -o "$tmp/$1" "$2" rtl/memory/sdram_ctl.sv \
    sim/sdram_model.sv sim/sdram_board.sv sim/tb_cpu_sdram.sv
  start "$1" vvp "$tmp/$1" ${4:-}
}
rtl=rtl/memory/cpu_sdram.sv
bridge good64 $rtl 64800; bridge good64f $rtl 64800 +fast; bridge good81 $rtl 81000; bridge good81f $rtl 81000 +fast
broken() { sed "$2" $rtl >"$tmp/$1.sv"; if cmp -s "$tmp/$1.sv" $rtl; then echo "Control $1 did not apply" >&2; exit 1; fi; bridge "$1" "$tmp/$1.sv" 81000; }
broken bad_lanes 's/{!uds_n, !lds_n, 2/{!lds_n, !uds_n, 2/'
broken bad_early 's/@(negedge cpu_clk)/@(posedge mem_clk) if (first)/'
broken bad_repeat 's/ \&\& !done;/;/'
cache() { # NAME RTL ENABLE
  iverilog -g2012 -s tb_cpu_cache -P "tb_cpu_cache.ENABLE=$3" -o "$tmp/$1" "$2" rtl/memory/cpu_sdram.sv \
    rtl/memory/sdram_ctl.sv sim/sdram_fast.sv sim/tb_cpu_cache.sv
  start "$1" vvp "$tmp/$1"
}
rtl=rtl/memory/cpu_cache.sv
cache good_cache $rtl 1; cache good_nocache $rtl 0
spoil() { sed "$2" $rtl >"$tmp/$1.sv"; if cmp -s "$tmp/$1.sv" $rtl; then echo "Control $1 did not apply" >&2; exit 1; fi; cache "$1" "$tmp/$1.sv" 1; }
spoil bad_noupdate 's/wire store = take .*/wire store = 0;/'
spoil bad_tag "s/tag_q == {1'b1, addr\[22:12\]}/tag_q[11]/"
spoil bad_storelanes 's/({4{store}} & .*/{4{store}};/'
spoil bad_index 's/fresh && index_q == index;/fresh;/'
spoil bad_fresh 's/ && !filled && !store;/;/'
scripts/prepare-tg68.sh "$mini" "$tmp/build"
( cd "$tmp/build/rtl/tg68k"
  ghdl -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
  ghdl synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel >"$tmp/kernel.v" ) 2>"$tmp/ghdl.log" || { cat "$tmp/ghdl.log" >&2; exit 1; }
build() { # KHZ CACHE [SYSTEM NAME]
  verilator --binary --timing -j 4 -Wno-fatal -Wno-lint -Wno-style --top-module tb_system "-GCLK_KHZ=$1" "-GCACHE=$2" --Mdir "$tmp/v$1$2${4:-}" \
  "$tmp/kernel.v" rtl/mmu/*.sv rtl/system/{boot_rom,timer,uart,nano_reset}.sv "${3:-rtl/system/nano_system.sv}" rtl/memory/*.sv rtl/video/scanout.sv sim/sdram_fast.sv sim/tb_system.sv \
  >"$tmp/build$1$2${4:-}.log" 2>&1 || { grep -A4 Error "$tmp/build$1$2${4:-}.log" >&2; return 1; }; }
builds=(); for c in "64800 1" "81000 1" "64800 0"; do build $c & builds+=($!); done
wrong() { # NAME SED
  sed "$2" rtl/system/nano_system.sv >"$tmp/$1.sv"
  if cmp -s "$tmp/$1.sv" rtl/system/nano_system.sv; then echo "Control $1 did not apply" >&2; exit 1; fi
  build 64800 1 "$tmp/$1.sv" "$1" & builds+=($!)
}
wrong bad_order 's/ \&\& drained;/;/'
wrong bad_priority "s/serial_irq ? ~3'd6 : timer_irq ? ~3'd5/timer_irq ? ~3'd5 : serial_irq ? ~3'd6/"
wrong bad_reset 's/cpu_reset || !n_reset_out/cpu_reset/'
for b in "${builds[@]}"; do wait "$b"; done
start good_sys64a "$tmp/v648001/Vtb_system" +mode=1 +depth2=1 +keys
start good_sys64b "$tmp/v648001/Vtb_system" +mode=0 +depth2=1
start good_sys81a "$tmp/v810001/Vtb_system" +mode=1 +depth2=0
start good_sys81b "$tmp/v810001/Vtb_system" +mode=0 +depth2=0 +keys
start good_sys64n "$tmp/v648000/Vtb_system" +mode=1 +depth2=1
for n in bad_order bad_priority bad_reset; do start $n "$tmp/v648001$n/Vtb_system" +mode=1 +depth2=1; done
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; wait "${pids[$i]}" && ok=1
  grep -q '^PASS' "$tmp/$n.log" || ok=0
  if [[ $n == good* ]]; then
    grep -hE '^(PASS|CYCLES|FATAL)|%Fatal' "$tmp/$n.log" || true; (( ok )) || { echo "FAILED $n" >&2; bad=1; }
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 -i '%\?fatal' "$tmp/$n.log" | sed 's/^[^ ]* [^ ]* //')"; fi
done
exit $bad
