#!/bin/bash
# build-m138k-os.sh RTL OUT [VERILATOR OPTION, such as -GRAM=8388608]...: compile sim/ap040/tb_m138k_os.sv, the whole 138K with a card, to OUT/tb. RTL as for check-boot040.sh. Needs Verilator 5
set -euo pipefail
r=$(cd "${1:?pass the AP68040 rtl directory}" && pwd); mkdir -p "${2:?pass the output directory}"; o=$(cd "$2" && pwd); shift 2; cd "$(dirname "$0")/.."
verilator "$@" --binary --timing -j 0 --build-jobs 0 -O3 --x-assign fast --x-initial fast -CFLAGS "-O2 -march=native" -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING --top-module tb_m138k_os --Mdir "$o/obj" -o "$o/tb" \
  -I"$r" -I"$r/fpu" "$r/ap68040_pkg.sv" "$r/gen/ap68040_upkg.sv" $(ls "$r"/ap68040*.sv | grep -v _pkg) "$r/fpu/ap040_fpu.v" \
  rtl/system/{m138k_system,boot_rom040,bus040,virt_devices,intc,clock_ns,serial,host_link,sd_host,display,input138}.sv rtl/video/{scanout,portrait,scan_fetch,blit}.sv rtl/memory/{l2_cache,mem_share}.sv sim/sd_native.sv sim/ap040/tb_m138k_os.sv \
  >"$o/build.log" 2>&1 || { grep -m8 -A3 Error "$o/build.log" >&2; exit 1; }
