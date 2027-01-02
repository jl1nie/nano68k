#!/bin/bash
# build.sh WORK_DIR BASE.tgz OUT.img [ETC.tgz FULL.img]: build the nano68k kernel and a card
# image for scripts/check-netbsd.sh. With ETC.tgz, from the same directory as BASE.tgz, also make
# FULL.img for scripts/check-netbsd-full.sh. Both have 16 MiB of swap. WORK_DIR is the one that tools/netbsd/release-1.6.2/build.sh
# filled, with FPE_SETS. BASE.tgz is an m68k base set of 1.6.2, such as NetBSD/atari's.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); tools=$here/../../../tools/netbsd/release-1.6.2
work=$(cd "${1:?pass the work directory}" && pwd); base=$(realpath "${2:?pass base.tgz}"); out=$(realpath -m "${3:?pass the output file}")
grep -q KSI_INIT_TRAP "$work/usr/src/sys/arch/m68k/fpe/fpu_emulate.h" || { echo "The 11.1 FPU emulator is missing: run release-1.6.2/build.sh with FPE_SETS" >&2; exit 1; }
docker build -q -t netbsd162-build "$tools" >/dev/null
"$here/make-port.sh" "$work/usr/src"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
nb() { docker run --rm --user "$1" -e HOME=/tmp -e LC_ALL=C -e MKMAN=no -e MACHINE=nano68k -e MACHINE_ARCH=m68k \
  -e TOOLDIR=/usr/nb/tools -e USETOOLS=yes -e "MAKEFLAGS=-m /usr/nb/src/share/mk" -e MAKEFS=/usr/nb/tools/bin/nbmakefs \
  -v "$work/usr:/usr/nb" -v "$here:/port:ro" -v "$tmp:/out" -v "$(dirname "$base"):/sets:ro" netbsd162-build bash -c "$2"; }
me=$(id -u):$(id -g); o=/usr/nb/obj/nano68k-NANO68K; m="/usr/nb/tools/bin/nbmake MACHINE=nano68k MACHINE_ARCH=m68k"
nb "$me" "mkdir -p $o && cd /usr/nb/src/sys/arch/nano68k/conf && /usr/nb/tools/bin/nbconfig -s /usr/nb/src/sys -b $o NANO68K && cd $o && $m depend && $m -j$(nproc)" \
  > "$work/nano68k-NANO68K.log" 2>&1 || { tail -20 "$work/nano68k-NANO68K.log" >&2; exit 1; }
for p in regress swap; do
  nb "$me" "/usr/nb/tools/bin/m68k--netbsdelf-gcc -O -Wall -Wno-uninitialized -nostdlib -nostdinc -ffreestanding -static -o /out/$p /port/$p.c"
done
# /sbin/fbturn, kept beside the card image for other roots.
nb "$me" "/usr/nb/tools/bin/m68k--netbsdelf-gcc -O -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -I/usr/nb/src/sys -o /out/fbturn /port/fbturn.c"
cp "$tmp/fbturn" "$(dirname "$out")/fbturn"
# /sbin/kbd, the same way: the keyboard layout.
nb "$me" "/usr/nb/tools/bin/m68k--netbsdelf-gcc -O -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -o /out/kbd /port/kbd.c"
cp "$tmp/kbd" "$(dirname "$out")/kbd"
# /sbin/fbshot, the same way: the picture as text. -O2: it has to keep up with the serial line.
nb "$me" "/usr/nb/tools/bin/m68k--netbsdelf-gcc -O2 -Wall -Wno-unused -nostdlib -nostdinc -ffreestanding -static -I/usr/nb/src/sys -o /out/fbshot /port/fbshot.c"
cp "$tmp/fbshot" "$(dirname "$out")/fbshot"
kernel=nano68k-NANO68K/netbsd
nb 0:0 "bash /port/test-root.sh /sets/$(basename "$base") /out/root.img /out/regress /out/swap /out/fbturn /out/kbd /out/fbshot && chmod 644 /out/root.img" >/dev/null
python3 "$here/make-card.py" "$work/usr/obj/$kernel" "$out" "$tmp/root.img" 16
[ $# -ge 5 ] || exit 0
[ "$(dirname "$(realpath "$4")")" = "$(dirname "$base")" ] || { echo "ETC.tgz must be beside BASE.tgz" >&2; exit 1; }
nb 0:0 "bash /port/full-root.sh /sets/$(basename "$base") /sets/$(basename "$4") /usr/nb/obj/$kernel /out/full.img /out/fbturn /out/kbd /out/fbshot && chmod 644 /out/full.img" >/dev/null
python3 "$here/make-card.py" "$work/usr/obj/$kernel" "$(realpath -m "$5")" "$tmp/full.img" 16
