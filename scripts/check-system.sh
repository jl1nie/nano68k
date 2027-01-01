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
  "$tmp/kernel.v" rtl/mmu/*.sv rtl/system/{boot_rom,timer,uart,sd_spi,nano_reset,host_link,input138}.sv "${3:-rtl/system/nano_system.sv}" rtl/memory/*.sv rtl/video/{scanout,portrait,blit20}.sv sim/sdram_fast.sv sim/sd_card.sv sim/tb_system.sv \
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
wrong bad_level "s/input_irq ? ~3'd4 : card_irq/card_irq/"
for b in "${builds[@]}"; do wait "$b"; done
start good_sys64a "$tmp/v648001/Vtb_system" +mode=1 +depth2=1 +keys
start good_sys64b "$tmp/v648001/Vtb_system" +mode=0 +depth2=1
start good_sys81a "$tmp/v810001/Vtb_system" +mode=1 +depth2=0
start good_sys81b "$tmp/v810001/Vtb_system" +mode=0 +depth2=0 +keys
start good_sys64n "$tmp/v648000/Vtb_system" +mode=1 +depth2=1
for n in bad_order bad_priority bad_reset; do start $n "$tmp/v648001$n/Vtb_system" +mode=1 +depth2=1; done
# Booting from a card needs the assembler for the test image.
x=${CROSS:-m68k-linux-gnu-}
if command -v "${x}as" >/dev/null; then
  "${x}as" -m68030 -o "$tmp/image.o" sim/boot_test.S
  "${x}ld" -e start -Ttext=0x20000 -o "$tmp/image.elf" "$tmp/image.o"
  "${x}objcopy" -O binary -j .text "$tmp/image.elf" "$tmp/image.bin"
  python3 scripts/make-boot-image.py "$tmp/image.bin" "$tmp/card.img" 0x20000 0x3000 0x20000
  od -An -v -tx1 -w1 "$tmp/card.img" >"$tmp/card.hex"
  boot() { local n=$1 v=$2; shift 2; start "$n" "$tmp/$v/Vtb_system" "+card=$tmp/card.hex" "$@"; }
  boot good_boot64 v648001 +says=starting
  boot good_boot81 v810001 +says=starting +crc=10
  boot good_oldcard v648001 +says=starting +old +crc=8
  boot good_damaged v648001 +says=bad_image_checksum +poke=5700 +code=4b
  boot good_noimage v648001 +says=no_boot_image +poke=4096 +code=4a
  boot good_header v648001 +says=bad_image_header +poke=4104 +code=4a
  boot good_token v648001 +says=card_read_error +token=9 +code=4b
  boot good_silent v648001 +says=card_read_error +silent=8 +code=4a
  # Keyboard and mouse: INPUT frames on the serial line, the queue's interrupt. Its own card, as its image differs.
  "${x}as" -m68030 -o "$tmp/input.o" sim/input_image.S
  "${x}ld" -e start -Ttext=0x20000 -o "$tmp/input.elf" "$tmp/input.o"
  "${x}objcopy" -O binary -j .text "$tmp/input.elf" "$tmp/input.bin"
  python3 scripts/make-boot-image.py "$tmp/input.bin" "$tmp/input.img" 0x20000 0x3000 0x20000
  od -An -v -tx1 -w1 "$tmp/input.img" >"$tmp/input.hex"
  for v in 648001 810001; do start good_input$v "$tmp/v$v/Vtb_system" "+card=$tmp/input.hex" +input; done
  start bad_level "$tmp/v648001bad_level/Vtb_system" "+card=$tmp/input.hex" +input
else echo "SKIP booting from a card: no m68k assembler"; fi
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; { wait "${pids[$i]}" && ok=1; } 2>/dev/null
  grep -q '^PASS' "$tmp/$n.log" || ok=0
  if [[ $n == good* ]]; then
    grep -hE '^(PASS|CYCLES|FATAL)|%Fatal' "$tmp/$n.log" || true; (( ok )) || { echo "FAILED $n" >&2; bad=1; }
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 -i '%\?fatal' "$tmp/$n.log" | sed 's/^[^ ]* [^ ]* //')"; fi
done
exit $bad
