#!/bin/bash
# card138.sh WORK_DIR SETS_DIR XSRC_DIR OUT_DIR: everything for the Tang Console 138K (docs/system/console138k.md,
# Software for the board): kernel N138, Xnano, the demos, and two card images.
#   n138.img       the complete official base and etc sets, X, fbshot, the tests; login on the serial line
#   n138-test.img  the small single-user root, as in the simulation, with regress, swap and fptest
# WORK_DIR as for os/netbsd/nano68k/build.sh; SETS_DIR with base, etc, comp, xbase, xcomp, xcontrib and xfont of an
# m68k port of 1.6.2; XSRC_DIR as for build.sh here. Docker image netbsd162-build. Also OUT_DIR/netbsd-N138, x/,
# tests/ and SHA256SUMS.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); port=$(cd "$here/../nano68k" && pwd); root=$(cd "$here/../../.." && pwd)
work=$(cd "${1:?pass the work directory}" && pwd); sets=$(cd "${2:?pass the sets}" && pwd)
xsrc=$(cd "${3:?pass the X sources}" && pwd); mkdir -p "${4:?pass the output directory}"; out=$(cd "$4" && pwd)
grep -q KSI_INIT_TRAP "$work/usr/src/sys/arch/m68k/fpe/fpu_emulate.h" || { echo "The 11.1 FPU emulator is missing" >&2; exit 1; }
"$port/make-port.sh" "$work/usr/src"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out/x" "$out/tests"
nb() { docker run --rm --user "$1" -e HOME=/tmp -e LC_ALL=C -e MKMAN=no -e MACHINE=nano68k -e MACHINE_ARCH=m68k \
  -e TOOLDIR=/usr/nb/tools -e USETOOLS=yes -e "MAKEFLAGS=-m /usr/nb/src/share/mk" -e MAKEFS=/usr/nb/tools/bin/nbmakefs \
  -v "$work/usr:/usr/nb" -v "$port:/port:ro" -v "$tmp:/out" -v "$sets:/sets:ro" "${@:3}" netbsd162-build bash -c "$2"; }
me=$(id -u):$(id -g); o=/usr/nb/obj/nano68k-N138; m="/usr/nb/tools/bin/nbmake MACHINE=nano68k MACHINE_ARCH=m68k"
rm -rf "$work/usr/obj/nano68k-N138"
nb "$me" "mkdir -p $o && cd /usr/nb/src/sys/arch/nano68k/conf && /usr/nb/tools/bin/nbconfig -s /usr/nb/src/sys -b $o N138 && cd $o && $m depend && $m -j$(nproc)" \
  > "$out/N138.log" 2>&1 || { tail -20 "$out/N138.log" >&2; exit 1; }
cp "$work/usr/obj/nano68k-N138/netbsd" "$out/netbsd-N138"
cc=/usr/nb/tools/bin/m68k--netbsdelf-gcc
for p in regress swap fptest; do
  nb "$me" "$cc -O -Wall -Wno-uninitialized -nostdlib -nostdinc -ffreestanding -static -o /out/$p /port/$p.c"
done
nb "$me" "$cc -O -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -I/usr/nb/src/sys -o /out/fbturn /port/fbturn.c &&
  $cc -O -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -o /out/kbd /port/kbd.c &&
  $cc -O2 -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -I/usr/nb/src/sys -o /out/fbshot /port/fbshot.c"
cp "$tmp"/{regress,swap,fptest,fbturn,kbd,fbshot} "$out/tests/"
"$here/build.sh" "$work" "$sets" "$xsrc" "$out/x" > "$out/xnano.log" 2>&1 || { tail -20 "$out/xnano.log" >&2; exit 1; }
"$here/demo.sh" "$work" "$sets" "$out/x" > "$out/demo.log" 2>&1 || { tail -20 "$out/demo.log" >&2; exit 1; }
# One container each: both scripts fill /r.
nb 0:0 "FREE_MIB=128 EXTRA=/here/root138.sh bash /port/full-root.sh /sets/base.tgz /sets/etc.tgz /usr/nb/obj/nano68k-N138/netbsd /out/full.img /out/fbturn /out/kbd /out/fbshot && chmod 644 /out/full.img" \
  -v "$out/x:/x:ro" -v "$here:/here:ro" -v "$tmp:/t:ro" > "$out/root.log" 2>&1 || { tail -20 "$out/root.log" >&2; exit 1; }
nb 0:0 "bash /port/test-root.sh /sets/base.tgz /out/test.img /out/regress /out/swap /out/fptest /out/fbturn /out/kbd /out/fbshot && chmod 644 /out/test.img" \
  > "$out/testroot.log" 2>&1 || { tail -20 "$out/testroot.log" >&2; exit 1; }
python3 "$root/scripts/make-card138.py" "$out/netbsd-N138" "$tmp/full.img" "$out/n138.img" 96
python3 "$root/scripts/make-card138.py" "$out/netbsd-N138" "$tmp/test.img" "$out/n138-test.img" 96
cp "$tmp/full.img" "$out/full.ffs"; cp "$tmp/test.img" "$out/test.ffs"
(cd "$out" && sha256sum n138.img n138-test.img netbsd-N138 > SHA256SUMS && cat SHA256SUMS && ls -l n138.img n138-test.img)
