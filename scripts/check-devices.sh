#!/bin/bash
# Timer, serial port and SD controller, with broken versions that the bench must reject.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pids=(); names=()
run() { # NAME TIMER UART
  iverilog -g2012 -s tb_devices -o "$tmp/$1" "$2" "$3" sim/tb_devices.sv 2> >(grep -v "constant selects in always_" >&2)
  timeout 110 vvp "$tmp/$1" >"$tmp/$1.log" 2>&1 & pids+=($!); names+=("$1")
}
broken() { # NAME timer|uart SED
  local f=rtl/system/$2.sv o="$tmp/$1.sv"; sed "$3" "$f" >"$o"
  if cmp -s "$o" "$f"; then echo "Control $1 did not apply" >&2; exit 1; fi
  if [[ $2 == timer ]]; then run "$1" "$o" rtl/system/uart.sv; else run "$1" rtl/system/timer.sv "$o"; fi
}
run good rtl/system/timer.sv rtl/system/uart.sv
broken bad_latch timer 's/1: q = count_low/1: q = count[15:0]/'
broken bad_drift timer 's/tick ? period/tick ? period - 1/'
broken bad_clear timer "s/pending <= tick || (pending \&\& \(.*\));/pending <= (tick || pending) \&\& \1;/"
broken bad_missed timer 's/missed <= (tick/missed <= (1'"'"'b0/'
broken bad_middle uart 's/rx_time <= div >> 1/rx_time <= div - 1/'
broken bad_glitch uart 's/rx_state <= rx ? IDLE : DATA/rx_state <= DATA/'
broken bad_overrun uart 's/if (rx_used\[4\]) overrun <= 1; else/if (rx_used[4]) overrun <= 1;/'
broken bad_full uart 's/a == 0 \&\& tx_room/a == 0/'
broken bad_empty uart 's/a == 0 \&\& rx_any/a == 0/'
card() { # NAME [SED]: this bench needs Verilator
  local o=rtl/system/sd_spi.sv
  if [[ -n ${2:-} ]]; then
    o="$tmp/$1.sv"; sed "$2" rtl/system/sd_spi.sv >"$o"
    if cmp -s "$o" rtl/system/sd_spi.sv; then echo "Control $1 did not apply" >&2; exit 1; fi
  fi
  ( verilator --binary --timing -j 2 -Wno-fatal -Wno-lint -Wno-style --top-module tb_sd --Mdir "$tmp/v$1" \
      "$o" sim/sd_card.sv sim/tb_sd.sv >"$tmp/$1.build" 2>&1 || { cat "$tmp/$1.build" >&2; exit 0; }
    exec timeout 60 "$tmp/v$1/Vtb_sd" >"$tmp/$1.log" 2>&1 ) & pids+=($!); names+=("$1")
}
card good_card
card bad_check 's/crc_bad <= crc != 0/crc_bad <= 0/'
card bad_sum 's/state == W_DATA ? mosi : miso/miso/'
card bad_token 's/8.hff) begin state <= IDLE; done <= 1; token_bad <= 1; end/8'"'"'hff) state <= R_DATA;/'
card bad_reply "s/in\[4:0\] == 5'b00101/1/"
card bad_busy "s/W_BUSY: if (in == 8'hff)/W_BUSY: if (1)/"
card bad_abort 's/if (abort || reset)/if (reset)/'
card bad_accept 's/ == 1 \&\& !busy \&\&/ == 1 \&\&/'
card bad_enable 's/irq = done \&\& enable/irq = done/'
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; { wait "${pids[$i]}" && ok=1; } 2>/dev/null
  if [[ $n == good* ]]; then grep -E '^(PASS|FATAL)|%Fatal' "$tmp/$n.log" || true; (( ok )) || bad=1
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 -i '%\?fatal' "$tmp/$n.log" | sed 's/^FATAL: [^ ]* //; s/.*Assertion failed in [^ ]* //')"; fi
done
exit $bad
