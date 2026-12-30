#!/bin/bash
# check-xserver.sh MINIMIG CARD.img [LOG_DIR]: the tests of docs/os/xserver.md. CARD.img comes from
# os/netbsd/xnano/card.sh. Needs GHDL and Verilator. Four sessions side by
# side, about 40 minutes; the fourth is a desktop to look at (demo.picture in LOG_DIR).
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd); card=$(realpath "${2:?pass a card image}"); logs=${3:-}
[ -z "$logs" ] || { mkdir -p "$logs"; logs=$(cd "$logs" && pwd); }
cd "$(dirname "$0")/.."; root=$PWD; x=$root/os/netbsd/xnano
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
. scripts/netbsd-sim.sh
netbsd_sim "$mini" "$card" "$tmp" 64800
export WALL=14000; pids=(); names=(gray mono xterm demo); bad=0
for n in "${names[@]}"; do
  netbsd_run "$tmp" "$card" "$n" 64800 "$x/$n.txt" +limit=900000 "+times=$tmp/$n.times" "+fb=$tmp/$n" & pids+=($!)
done
for i in "${!pids[@]}"; do
  n=${names[$i]}; wait "${pids[$i]}" || true
  if grep -q '^PASS' "$tmp/$n.log"; then echo "$n: $(grep '^PASS' "$tmp/$n.log")"; else echo "FAILED $n" >&2; tail -25 "$tmp/$n.log" >&2; bad=1; fi
  grep -a 'since mark' "$tmp/$n.log" || true
  [ -z "$logs" ] || cp "$tmp/$n"* "$logs/"
done
[ $bad = 0 ] || exit 1
py() { python3 -I "$@" || bad=1; }
py scripts/check-xpicture.py "$tmp/gray.picture" 2
py scripts/check-xpicture.py "$tmp/mono.picture" 1
py scripts/check-xterm.py "$tmp/xterm.picture" "$x/xterm-text.txt" 203 63 80 24
for n in gray mono xterm; do py scripts/check-screen.py "$tmp/$n.text" "$tmp/$n.times" text; done
# The comparisons must notice one wrong pixel.
wrong() { python3 -I -c 'import sys; d=bytearray(open(sys.argv[1],"rb").read()); d[15+1280*int(sys.argv[4])+int(sys.argv[3])]^=255; open(sys.argv[2],"wb").write(d)' "$@"; }
wrong "$tmp/gray.picture" "$tmp/w1" 777 333; wrong "$tmp/xterm.picture" "$tmp/w2" 214 82
if python3 -I scripts/check-xpicture.py "$tmp/w1" 2 >/dev/null 2>&1 || python3 -I scripts/check-xterm.py "$tmp/w2" "$x/xterm-text.txt" 203 63 80 24 >/dev/null 2>&1; then
  echo "A wrong pixel was missed" >&2; bad=1; fi
exit $bad
