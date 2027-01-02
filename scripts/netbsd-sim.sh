# Sourced by the NetBSD checks. netbsd_sim MINIMIG CARD TMP KHZ...: build TMP/vKHZ for each clock
# and the size of CARD. netbsd_run TMP CARD NAME KHZ SCRIPT ARGUMENTS...: one simulation.
netbsd_sim() (
  set -euo pipefail
  mini=$1; card=$2; tmp=$3; shift 3; root=$PWD
  scripts/prepare-tg68.sh "$mini" "$tmp/build"
  ( cd "$tmp/build/rtl/tg68k"
    ghdl -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
    ghdl synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel >"$tmp/kernel.v" ) 2>"$tmp/ghdl.log" || { cat "$tmp/ghdl.log" >&2; exit 1; }
  sectors=$(( $(stat -c %s "$card") / 512 ))
  build() { # KHZ
    verilator --binary --timing -j 8 -O3 --x-assign fast --x-initial fast --noassert -CFLAGS -O3 -Wno-fatal -Wno-lint -Wno-style \
      --top-module tb_netbsd "-GCLK_KHZ=$1" "-GSECTORS=$sectors" --Mdir "$tmp/v$1" "$tmp/kernel.v" rtl/mmu/*.sv \
      rtl/system/{boot_rom,timer,uart,sd_spi,nano_reset,host_link,input138,nano_system}.sv rtl/memory/cpu_cache.sv rtl/video/{scanout,portrait,blit20}.sv \
      sim/{fast_memory,sd_card,tb_netbsd}.sv >"$tmp/build$1.log" 2>&1 || { grep -A4 Error "$tmp/build$1.log" >&2; return 1; }; }
  pids=(); for k in "$@"; do build "$k" & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p"; done
)
netbsd_run() {
  local tmp=$1 card=$2 n=$3 k=$4 script=$5; shift 5
  timeout "${WALL:-1500}" stdbuf -oL "$tmp/v$k/Vtb_netbsd" "+card=$card" "+script=$script" "$@" >"$tmp/$n.log" 2>&1
}
