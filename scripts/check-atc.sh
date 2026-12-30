#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_atc -o "$tmp/test" rtl/mmu/atc.sv sim/tb_atc.sv
vvp "$tmp/test"
