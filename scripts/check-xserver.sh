#!/bin/bash
# check-xserver.sh MINIMIG CARD.img [LOG_DIR]: the tests of docs/os/xserver.md and, in portrait, of
# docs/os/portrait.md. CARD.img comes from os/netbsd/xnano/card.sh, with fbturn. Needs GHDL and
# Verilator. Seven sessions side by side; the fourth is a desktop to look at (demo.picture in LOG_DIR).
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd); card=$(realpath "${2:?pass a card image}"); logs=${3:-}
[ -z "$logs" ] || { mkdir -p "$logs"; logs=$(cd "$logs" && pwd); }
cd "$(dirname "$0")/.."; root=$PWD; x=$root/os/netbsd/xnano
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
. scripts/netbsd-sim.sh
netbsd_sim "$mini" "$card" "$tmp" 64800
# The portrait sessions are the landscape ones, turned: -turn for both directions, and /etc/turn for
# xterm. The console has 80 rows there, so more lines must scroll by before it is compared.
turned() { # NAME SED_ARGUMENTS...
  local n=$1; shift; sed "$@" "$x/$n.txt" >"$tmp/$n-p.txt"
  if cmp -s "$x/$n.txt" "$tmp/$n-p.txt" || ! grep -q 'lines four; lines' "$tmp/$n-p.txt"; then echo "$n.txt: not turned" >&2; exit 1; fi
}
turned gray -e 's|^send Xnano :0 |&-turn 1 |' -e 's|^send lines |send lines four; lines |'
turned mono -e 's|^send Xnano :0 |&-turn 2 |' -e 's|^send lines |send lines four; lines |'
turned xterm -e 's|^send \. /etc/session.sh|send mount -u /; echo 1 >/etc/turn; . /etc/session.sh|' -e 's|+200+60|+100+500|' -e 's|^send lines |send lines four; lines |'
export WALL=14000; pids=(); names=(gray mono xterm demo gray-p mono-p xterm-p); bad=0
for n in "${names[@]}"; do
  f=$x/$n.txt; [ -e "$f" ] || f=$tmp/$n.txt
  netbsd_run "$tmp" "$card" "$n" 64800 "$f" +limit=900000 "+times=$tmp/$n.times" "+fb=$tmp/$n" & pids+=($!)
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
py scripts/check-xpicture.py "$tmp/gray-p.picture" 2
py scripts/check-xpicture.py "$tmp/mono-p.picture" 1
py scripts/check-xterm.py "$tmp/xterm-p.picture" "$x/xterm-text.txt" 103 503 80 24
for n in gray mono xterm gray-p mono-p xterm-p; do py scripts/check-screen.py "$tmp/$n.text" "$tmp/$n.times" text; done
# Portrait pictures must be 720x1280, the text display after the server too.
for f in "$tmp"/{gray,mono,xterm}-p.{picture,text}; do
  head -2 "$f" | grep -aqx '720 1280' || { echo "${f##*/} is not 720x1280" >&2; bad=1; }
done
# The comparisons must notice one wrong pixel.
wrong() { python3 -I -c 'import sys; d=bytearray(open(sys.argv[1],"rb").read()); w=int(d.split()[1]); d[16+w*int(sys.argv[4])+int(sys.argv[3])]^=255; open(sys.argv[2],"wb").write(d)' "$@"; }
wrong "$tmp/gray.picture" "$tmp/w1" 777 333; wrong "$tmp/xterm.picture" "$tmp/w2" 214 82
if python3 -I scripts/check-xpicture.py "$tmp/w1" 2 >/dev/null 2>&1 || python3 -I scripts/check-xterm.py "$tmp/w2" "$x/xterm-text.txt" 203 63 80 24 >/dev/null 2>&1; then
  echo "A wrong pixel was missed" >&2; bad=1; fi
wrong "$tmp/gray-p.picture" "$tmp/w3" 555 1111; wrong "$tmp/xterm-p.picture" "$tmp/w4" 114 522
if python3 -I scripts/check-xpicture.py "$tmp/w3" 2 >/dev/null 2>&1 || python3 -I scripts/check-xterm.py "$tmp/w4" "$x/xterm-text.txt" 103 503 80 24 >/dev/null 2>&1; then
  echo "A wrong pixel in portrait was missed" >&2; bad=1; fi
exit $bad
