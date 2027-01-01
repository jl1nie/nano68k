#!/bin/bash
# check-netbsd.sh MINIMIG CARD.img [LOG_DIR]: boot NetBSD 1.6.2 on the simulated system.
# CARD.img comes from os/netbsd/nano68k/build.sh. Needs GHDL and Verilator. Seven runs
# side by side, about an hour: a shell session, card errors, the regression program, the
# display in landscape and in portrait, swap and unreadable swap. Memory timing is approximate here; see sim/fast_memory.sv.
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd); card=$(realpath "${2:?pass a card image}"); logs=${3:-}
[ -z "$logs" ] || { mkdir -p "$logs"; logs=$(cd "$logs" && pwd); }
cd "$(dirname "$0")/.."; root=$PWD; port=$root/os/netbsd/nano68k
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
. scripts/netbsd-sim.sh
netbsd_sim "$mini" "$card" "$tmp" 64800 81000
pids=(); names=()
start() { # NAME KHZ ARGUMENTS
  local n=$1 k=$2; shift 2
  netbsd_run "$tmp" "$card" "$n" "$k" "$port/$n.txt" "+limit=${LIMIT:-60000}" "$@" & pids+=($!); names+=("$n")
}
start session 64800 "+out=$tmp/after.img"
start faults 81000 +crc=3000 +token=3001 +silent=3002
start regress 81000
start display 64800 "+fb=$tmp/screen.pbm" "+times=$tmp/screen.times"
export WALL=5400; LIMIT=200000
# docs/os/portrait.md: each direction with fbturn, pictures made from the circuit's pixels.
start display-portrait 64800 "+fb=$tmp/portrait.pbm" "+times=$tmp/portrait.times"
start swap 81000
# Unreadable: the second MiB of swap, which holds pages of the test program. The first
# holds pages of init and sh.
start swapfault 64800 +token=18432 +tokens=2048
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; wait "${pids[$i]}" || true
  if grep -q '^PASS' "$tmp/$n.log"; then echo "$n: $(grep '^PASS' "$tmp/$n.log")"; else echo "FAILED $n" >&2; tail -25 "$tmp/$n.log" >&2; bad=1; fi
  grep -aE '^(ok|BAD) |since mark' "$tmp/$n.log" || true
  [ -z "$logs" ] || cp "$tmp/$n.log" "$logs/"
done
# The copy of /bin/sh made in the session must be on the card itself, block by block.
if ! python3 -I - "$card" "$tmp/after.img" <<'P'
import sys
before, after = (open(p, "rb").read() for p in sys.argv[1:])
def blocks(d):
    count = {}
    for i in range(4096 * 512, len(d), 8192):
        count[d[i:i + 8192]] = count.get(d[i:i + 8192], 0) + 1
    return count
a, b = blocks(before), blocks(after)
new = sum(1 for k in b if any(k) and b[k] == 2 and a.get(k) == 1)
print(f"{new} full blocks copied")
sys.exit(new < 40)
P
then echo "The copied file is not on the card" >&2; bad=1; fi
python3 -I scripts/check-screen.py "$tmp/screen.pbm" "$tmp/screen.times" || bad=1
# The comparison must notice one wrong pixel.
python3 -I - "$tmp/screen.pbm" "$tmp/wrong.pbm" <<'P'
import sys
d = bytearray(open(sys.argv[1], "rb").read()); d[12 + 160 * 400 + 3] ^= 8
open(sys.argv[2], "wb").write(d)
P
if python3 -I scripts/check-screen.py "$tmp/wrong.pbm" "$tmp/screen.times" >/dev/null 2>&1; then echo "A wrong pixel was missed" >&2; bad=1; fi
# In portrait: 80 rows of 90 at the end, and each direction on the way.
python3 -I scripts/check-screen.py "$tmp/portrait.pbm" "$tmp/portrait.times" || bad=1
for n in two zero; do python3 -I scripts/check-screen.py "$tmp/portrait.pbm.$n" "$tmp/portrait.times" $n || bad=1; done
head -2 "$tmp/portrait.pbm.two" | grep -aqx '720 1280' || { echo "The portrait picture is not 720x1280" >&2; bad=1; }
head -2 "$tmp/portrait.pbm.zero" | grep -aqx '1280 720' || { echo "The picture after fbturn 0 is not 1280x720" >&2; bad=1; }
# One wrong pixel, and one wrong character in the serial output, must be noticed.
python3 -I - "$tmp" <<'P'
import sys
tmp = sys.argv[1]
d = bytearray(open(tmp + "/portrait.pbm", "rb").read()); d[12 + 90 * 400 + 3] ^= 8
open(tmp + "/portrait-wrong.pbm", "wb").write(d)
t = open(tmp + "/portrait.times", "rb").read(); i = t.rindex(b"of the scrolling")
open(tmp + "/portrait-wrong.times", "wb").write(t[:i] + b"0" + t[i + 1:])
P
if python3 -I scripts/check-screen.py "$tmp/portrait-wrong.pbm" "$tmp/portrait.times" >/dev/null 2>&1; then echo "A wrong pixel in portrait was missed" >&2; bad=1; fi
if python3 -I scripts/check-screen.py "$tmp/portrait.pbm" "$tmp/portrait-wrong.times" >/dev/null 2>&1; then echo "A wrong character in portrait was missed" >&2; bad=1; fi
[ -z "$logs" ] || cp "$tmp"/screen.* "$tmp"/portrait* "$logs/"
exit $bad
