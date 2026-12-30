#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_config -o "$tmp/test" rtl/mmu/mmu_registers.sv rtl/mmu/transparent_translation.sv sim/tb_config.sv
vvp "$tmp/test"
