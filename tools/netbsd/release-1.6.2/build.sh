#!/bin/bash
# build.sh SETS_DIR WORK_DIR [PORT CONFIG]...: build the NetBSD 1.6.2 cross tools and
# kernels. SETS_DIR holds src.tgz, gnusrc.tgz, sharesrc.tgz, syssrc.tgz and MD5 from
# NetBSD-1.6.2/source/sets. Default: luna68k GENERIC, luna68k NANO.
# With FPE_SETS=DIR holding syssrc.tgz of NetBSD 11.1, replace the FPU emulator, which is
# broken in 1.6.2, by the one from 11.1.
set -e
here=$(cd "$(dirname "$0")" && pwd); sets=$(cd "$1" && pwd); mkdir -p "$2"; work=$(cd "$2" && pwd); shift 2
[ $# -gt 0 ] || set -- luna68k GENERIC luna68k NANO
docker build -q -t netbsd162-build "$here" >/dev/null
if [ ! -d "$work/usr/src" ]; then
  (cd "$sets"; for f in src gnusrc sharesrc syssrc; do grep "($f.tgz)" MD5; done | sed 's/MD5 (\(.*\)) = \(.*\)/\2  \1/' | md5sum -c --quiet)
  for f in src gnusrc sharesrc syssrc; do tar xzf "$sets/$f.tgz" -C "$work"; done
  patch -s -d "$work" -p1 < "$here/host.patch"
  if [ -n "$FPE_SETS" ]; then
    d=usr/src/sys/arch/m68k; new=$(mktemp -d)
    tar xzf "$FPE_SETS/syssrc.tgz" --exclude=CVS -C "$new" $d/fpe $d/include/fpreg.h
    cp "$new/$d/fpe"/fpu_* "$new/$d/fpe/files.fpe" "$work/$d/fpe/"
    cp "$new/$d/include/fpreg.h" "$work/$d/include/"; rm -r "$new"
    patch -s -d "$work" -p1 < "$here/fpe.patch"
  fi
fi
cp "$here/NANO" "$work/usr/src/sys/arch/luna68k/conf/NANO"; mkdir -p "$work/usr/obj" "$work/usr/tools"
run() { docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e LC_ALL=C -e MKMAN=no -e MKSHARE=no "${@:2}" \
  -v "$work/usr:/usr/nb" -w /usr/nb/src netbsd162-build sh -c "$1"; }
flags="-O -std=gnu89 -fcommon -w -fno-strict-aliasing -D_FILE_OFFSET_BITS=64 -DARG_MAX=131072"
[ -x "$work/usr/tools/bin/nbconfig" ] || run "sh build.sh -U -u -m luna68k -O /usr/nb/obj -T /usr/nb/tools -j$(nproc) -t" \
  -e HOST_CC=gcc -e "HOST_CFLAGS=$flags" -e HOST_SH=/bin/sh > "$work/tools.log" 2>&1
while [ $# -gt 1 ]; do
  o=/usr/nb/obj/$1-$2; m="/usr/nb/tools/bin/nbmake MACHINE=$1 MACHINE_ARCH=m68k"
  run "mkdir -p $o && cd sys/arch/$1/conf && /usr/nb/tools/bin/nbconfig -s /usr/nb/src/sys -b $o $2 && cd $o && $m depend && $m -j$(nproc)" \
    -e MACHINE=$1 -e MACHINE_ARCH=m68k -e TOOLDIR=/usr/nb/tools -e USETOOLS=yes -e "MAKEFLAGS=-m /usr/nb/src/share/mk" > "$work/$1-$2.log" 2>&1
  "$work/usr/tools/bin/m68k--netbsdelf-size" "$work/usr/obj/$1-$2/netbsd" | sed "1d;s#\$# $1 $2#" | sed "s#$work/usr/obj/##"
  shift 2
done
