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
bash "$NANO_ROOT/scripts/prepare-tg68.sh" "$1" "$out/build"
export NANO_IP="$out/build/rtl/tg68k"
export NANO_MODE=${3:-sweep}
case "$NANO_MODE" in
  sweep) clocks=(16 20.25 25 32 40 50 64) ;;
  board|video|video81) clocks=(27) ;;
  audit) clocks=(20.25) ;;
  *) echo "Expected sweep, board, video, video81 or audit" >&2; exit 2 ;;
esac
if command -v cygpath >/dev/null && [[ $runner != tclsh ]]; then
  export NANO_ROOT=$(cygpath -m "$NANO_ROOT")
  export NANO_IP=$(cygpath -m "$NANO_IP")
fi
for NANO_MHZ in "${clocks[@]}"; do
  export NANO_MHZ
  mkdir "$out/$NANO_MHZ"
  (
    cd "$out/$NANO_MHZ"
    if [[ $runner == tclsh ]]; then
      # Validate paths and Tcl only, with no vendor commands executed.
      tclsh "$NANO_ROOT/boards/nano20k/check.tcl"
    else
      echo "Running $NANO_MODE at $NANO_MHZ MHz in $PWD"
      "$runner" "$NANO_ROOT/boards/nano20k/probe.tcl" 2>&1 | tee gowin.log
      if grep -Ei '^[[:space:]]*(ERROR|FATAL)([[:space:]:()\[]|$)' gowin.log; then
        echo "GOWIN reported an error. See $PWD/gowin.log" >&2
        exit 1
      fi
    fi
  )
done
