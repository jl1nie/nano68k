#!/bin/bash
# build.sh TREE: put our drivers and patches into a NetBSD 11.1 source tree (TREE/usr/src) and build kernel NANO138.
# TREE/usr/tools must hold the tools of build.sh -m virt68k. Runs again on a tree it has changed. Needs docker image nano68k-nbbuild
set -euo pipefail
t=$(cd "${1:?pass the tree}" && pwd); here=$(cd "$(dirname "$0")" && pwd); src=$t/usr/src
for p in virtio-sync nano138; do
  if patch -p0 -R -s -f --dry-run -d "$src" <"$here/$p.patch" >/dev/null 2>&1; then echo "$p is in"; else patch -p0 -N -d "$src" <"$here/$p.patch"; fi
done
cp "$here"/files/{nser.c,nsdh.c,n138reg.h} "$src/sys/arch/virt68k/dev/"; cp "$here/files/NANO138" "$src/sys/arch/virt68k/conf/"
docker run --rm --cpus "${CPUS:-16}" --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$t/usr:/usr/nb" -w /usr/nb/src nano68k-nbbuild \
  ./build.sh -U -u -m virt68k -j16 -O /usr/nb/obj -T /usr/nb/tools kernel=NANO138 >"$t/build-NANO138.log" 2>&1 ||
  { grep -aE '(: error|undefined reference|: fatal|unknown)|^nbmake.*stopped' "$t/build-NANO138.log" | cut -c1-200 | head -20 >&2; exit 1; }
"$t/usr/tools/bin/m68k--netbsdelf-size" "$t/usr/obj/sys/arch/virt68k/compile/NANO138/netbsd"
