#!/bin/bash
# check-netbsd-full.sh MINIMIG FULL.img [LOG_DIR]: a normal multi-user start of NetBSD 1.6.2 on the
# simulated system, login, commands and shutdown. FULL.img comes from
# os/netbsd/nano68k/build.sh. One run of hours, so not part of check-netbsd.sh.
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd); card=$(realpath "${2:?pass a card image}"); logs=${3:-}
[ -z "$logs" ] || { mkdir -p "$logs"; logs=$(cd "$logs" && pwd); }
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
. scripts/netbsd-sim.sh
netbsd_sim "$mini" "$card" "$tmp" 64800
WALL=36000 netbsd_run "$tmp" "$card" full 64800 "$PWD/os/netbsd/nano68k/full.txt" +limit=1000000 "+times=$tmp/full.times" || true
[ -z "$logs" ] || cp "$tmp"/full.{log,times} "$logs/"
cat "$tmp/full.times"; grep '^PASS' "$tmp/full.log" || { tail -5 "$tmp/full.log" >&2; exit 1; }
