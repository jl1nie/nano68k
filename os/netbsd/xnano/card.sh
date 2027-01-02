#!/bin/bash
# card.sh WORK_DIR SETS_DIR X_DIR OUT.img: card for scripts/check-xserver.sh, after
# os/netbsd/nano68k/build.sh (kernel in WORK_DIR) and build.sh and demo.sh here (both into X_DIR).
# For /sbin/fbturn, first copy the one the kernel build leaves beside its card image into X_DIR.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); work=$(realpath "$1"); sets=$(realpath "$2"); x=$(realpath "$3"); out=$(realpath -m "$4")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
docker run --rm -e LC_ALL=C -e MAKEFS=/usr/nb/tools/bin/nbmakefs -v "$work/usr:/usr/nb:ro" -v "$sets:/sets:ro" -v "$x:/x:ro" \
  -v "$here:/here:ro" -v "$here/../nano68k:/port:ro" -v "$tmp:/out" netbsd162-build \
  bash -c 'bash /here/root.sh /sets /out/root.img && chmod 644 /out/root.img' >/dev/null
python3 "$here/../nano68k/make-card.py" "$work/usr/obj/nano68k-NANO68K/netbsd" "$out" "$tmp/root.img" 16
