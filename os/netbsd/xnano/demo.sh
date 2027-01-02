#!/bin/bash
# demo.sh WORK_DIR SETS_DIR OUT_DIR: build the demo client xgray (docs/os/xdemo.md), xspeed, which times single
# requests, and xtext, which tests the quick text (docs/os/xserver.md).
# WORK_DIR and SETS_DIR as for build.sh; no X sources are needed.
set -euo pipefail
if [ "${1-}" != --in-container ]; then
  here=$(cd "$(dirname "$0")" && pwd); work=$(realpath "$1"); sets=$(realpath "$2")
  mkdir -p "$3"; out=$(realpath "$3")
  exec docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$work/usr:/usr/nb:ro" -v "$sets:/sets:ro" \
    -v "$here:/here:ro" -v "$out:/out" netbsd162-build bash /here/demo.sh --in-container
fi
t=/tmp/b; r=$t/root; mkdir -p $r; cd $t
tar xzf /sets/comp.tgz -C $r ./usr/include ./usr/lib
tar xzf /sets/xcomp.tgz -C $r ./usr/X11R6/include ./usr/X11R6/lib
tar xzf /sets/base.tgz -C $r ./usr/lib
tar xzf /sets/xbase.tgz -C $r ./usr/X11R6/lib
[ -e $r/usr/include/machine ] || ln -s atari $r/usr/include/machine	# the sets are those of atari
tools=/usr/nb/tools/bin/m68k--netbsdelf
for p in xgray xspeed xtext; do
  $tools-gcc -O2 -fno-strength-reduce -Wall -Wno-unused -nostdinc -isystem $r/usr/include -I$r/usr/X11R6/include -c /here/$p.c -o $p.o
  $tools-gcc -nostdlib -Wl,-dynamic-linker,/usr/libexec/ld.elf_so -Wl,-rpath,/usr/X11R6/lib -o /out/$p \
    $r/usr/lib/crt0.o $r/usr/lib/crtbegin.o $p.o -L$r/usr/lib -L$r/usr/X11R6/lib -lX11 -lgcc -lc -lgcc $r/usr/lib/crtend.o
  $tools-strip /out/$p
  $tools-objdump -p /out/$p | grep -E 'NEEDED|RPATH'
  ls -l /out/$p
done
