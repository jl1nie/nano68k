#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
rev=484b1b9042684a97decaa1f4caea3f916484e580
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "${1:?pass a Minimig-AGA_MiSTer clone}" archive "$rev" rtl/tg68k | tar -x -C "$tmp"
cd "$tmp"
g=${GHDL:-ghdl}
"$g" --version
"$g" -a --std=08 -fsynopsys rtl/tg68k/{TG68K_Pack,TG68K_ALU,TG68K_MMU030,TG68KdotC_Kernel}.vhd "$root/sim/${TB:-tb_m0}.vhd"
"$g" --elab-run --std=08 -fsynopsys "${TB:-tb_m0}" --ieee-asserts=disable-at-0 --assert-level=error "${@:2}"
