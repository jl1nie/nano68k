#!/bin/bash
set -euo pipefail
export NANO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
out=${2:?usage: nano-probe.sh MINIMIG NEW_DIRECTORY}
export GW_DEVICE=${GW_DEVICE:-GW2AR-18C}
runner=${GW_SH:-gw_sh}
if [[ $runner != tclsh ]]; then
  runner=$(command -v "$runner") || { echo "Missing gw_sh. Set GW_SH to its absolute path." >&2; exit 1; }
fi
mkdir "$out"
out=$(cd "$out" && pwd)
"$NANO_ROOT/scripts/prepare-tg68.sh" "$1" "$out/build"
export NANO_IP="$out/build/rtl/tg68k"
export NANO_MODE=${3:-sweep}
case "$NANO_MODE" in
  sweep) clocks=(16 25 32 40 50 64) ;;
  board) clocks=(27) ;;
  *) echo "Expected sweep or board" >&2; exit 2 ;;
esac
for NANO_MHZ in "${clocks[@]}"; do
  export NANO_MHZ
  mkdir "$out/$NANO_MHZ"
  (
    cd "$out/$NANO_MHZ"
    if [[ $runner == tclsh ]]; then
      # Validate paths and Tcl only, with no vendor commands executed.
      tclsh "$NANO_ROOT/boards/nano20k/check.tcl"
    else
      "$runner" "$NANO_ROOT/boards/nano20k/probe.tcl" 2>&1 | tee gowin.log
    fi
  )
done
