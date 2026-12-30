#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_mmu -o "$tmp/test" rtl/mmu/*.sv sim/tb_mmu.sv
vvp "$tmp/test"
