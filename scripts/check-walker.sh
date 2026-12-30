#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -Wall -s tb_walker -o "$tmp/test" rtl/mmu/table_walker.sv sim/tb_walker.sv
vvp "$tmp/test"
