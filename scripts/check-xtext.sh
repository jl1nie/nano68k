#!/bin/bash
# check-xtext.sh [WORK_DIR SETS_DIR XSRC_DIR]: the host test of quick text with two bits per pixel
# (docs/os/xserver.md, acceptance 1). The arguments are those of os/netbsd/xnano/build.sh, by default
# under build/netbsd. Builds the patched fb and nanotext.c with the cross compiler of the server
# (image netbsd162-build) and runs them with no system on qemu-system-m68k (image nano68k-emu), so the
# code is big-endian as on the board. After that, builds with one deliberate error each must fail.
set -euo pipefail
cd "$(dirname "$0")/.."; root=$PWD
work=$(realpath "${1:-build/netbsd/work}"); sets=$(realpath "${2:-build/netbsd/bin162}")
xsrc=$(realpath "${3:-build/netbsd/xsrc}")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
controls="BAD_SHIFT BAD_MASK BAD_TABLE BAD_PAD"

docker run --rm -i --cpuset-cpus=0-7 --user "$(id -u):$(id -g)" -e HOME=/tmp -e CONTROLS="$controls" \
  -v "$work/usr:/usr/nb:ro" -v "$sets:/sets:ro" -v "$xsrc:/x:ro" -v "$root/os/netbsd/xnano:/here:ro" \
  -v "$tmp:/out" netbsd162-build bash -s <<'IN'
set -euo pipefail
t=/tmp/b; r=$t/root; mkdir -p $r $t/inc/X11 $t/obj; cd $t
tar xzf /sets/comp.tgz -C $r ./usr/include ./usr/lib
[ -e $r/usr/include/machine ] || ln -s atari $r/usr/include/machine
xc=/x/xsrc/xfree/xc; sv=$xc/programs/Xserver
ln -s $xc/include/*.h inc/X11/; ln -s $xc/include/{extensions,fonts} inc/X11/
mkdir dix kd; cp $sv/dix/{main,dispatch}.c dix/; cp $sv/hw/kdrive/kaa.c kd/; chmod u+w dix/* kd/*
cp -r $sv/fb fb; chmod -R u+w fb; patch -s -p1 < /here/server.patch
tools=/usr/nb/tools/bin/m68k--netbsdelf
cc="$tools-gcc -O2 -fno-strength-reduce -nostdinc -isystem $r/usr/include -D__mc68000__ -DCSRG_BASED -DFUNCPROTO=15
 -DNARROWPROTO -DPIXPRIV -DKDRIVESERVER -DNDEBUG -DFBNOPIXADDR -DFBNO24BIT -I$t/inc -I$t/inc/X11 -I$xc/include
 -I$xc/include/fonts -I$xc/include/extensions -include $xc/include/extensions/render.h -I$sv/include -I$sv/mi -I$t/fb
 -I$sv/render -I$xc/lib/font/include"
# A library, so that only what the test needs of fb is linked.
for f in fb/*.c $sv/mi/miregion.c; do
  case $f in */fbpict.c|*/fbcompose.c|*/fbtrap.c|*/fbmodule.c|*/fboverlay.c) continue;; esac
  o=obj/$(basename $f .c).o; $cc -w -c $f -o $o
done
$tools-ar cr libfb.a obj/*.o; $tools-ranlib libfb.a
$cc -Wall -Wno-unused -Wno-parentheses -c /here/xtext-host.c -o host.o 2>host.log || { cat host.log; exit 1; }
for c in NONE $CONTROLS; do
  $cc -Wall -Wno-unused -Wno-parentheses -DnanoText=quickText -DNANOTEXT_$c -c /here/nanotext.c -o quick.o 2>quick.log ||
    { cat quick.log; exit 1; }
  [ $c != NONE ] || grep 'nanotext\.c' quick.log || true
  $tools-gcc -nostdlib -static -Wl,-Ttext,0x10000 -Wl,-e,start -o /out/$c host.o quick.o libfb.a \
    $r/usr/lib/libc.a $r/usr/lib/libgcc.a
done
IN

run() { # NAME
  timeout 300 docker run --rm --cpuset-cpus=0-7 -v "$tmp:/t:ro" nano68k-emu qemu-system-m68k -M virt -cpu m68030 \
    -m 16 -display none -serial stdio -monitor none -no-reboot -kernel "/t/$1"
}
bad=0
out=$(run NONE) || true; echo "$out"
grep -q '^XTEXT PASSED' <<<"$out" || bad=1
for c in $controls; do
  out=$(run $c) || true
  if grep -q '^XTEXT FAILED at string' <<<"$out"; then echo "control $c noticed: $(grep '^XTEXT' <<<"$out")"
  else echo "control $c NOT noticed: $out" >&2; bad=1; fi
done
exit $bad
