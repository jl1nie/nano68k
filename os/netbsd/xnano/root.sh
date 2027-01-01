#!/bin/bash
# root.sh SETS_DIR OUT.img: small root with the X server and official clients. SETS_DIR holds base.tgz,
# xbase.tgz, xcontrib.tgz and xfont.tgz. Runs in the container of card.sh, fills /r.
# /x: Xnano and xpicture (build.sh), xgray (demo.sh) and, if there, the kernel build's fbturn.
set -euo pipefail
. /port/dev.sh
mkdir -p /r; cd /r
x=usr/X11R6
for f in bin/{sh,cat,chmod,cp,date,dd,echo,kill,ls,mkdir,ps,rm,sleep,stty,sync} sbin/{init,fsck_ffs,mount,mount_ffs,sysctl,swapctl,reboot} \
  usr/bin/{awk,cksum,tail,vmstat} usr/libexec/ld.elf_so usr/lib/libc.so.12{,.83.2} usr/lib/libm.so.0{,.1} usr/lib/libtermcap.so.0{,.5} \
  usr/lib/libkvm.so.5{,.1} usr/share/misc/termcap; do echo ./$f; done > /tmp/base
tar tzf "$1/base.tgz" > /tmp/have; grep -vxFf /tmp/have /tmp/base >&2 || true
grep -xFf /tmp/have /tmp/base > /tmp/files; tar xzpf "$1/base.tgz" -T /tmp/files
for l in ICE.so.6{,.3} SM.so.6{,.0} X11.so.6{,.1} Xaw.so.6{,.1} Xext.so.6{,.3} Xmu.so.6{,.0} Xt.so.6{,.0}; do echo ./$x/lib/lib$l; done > /tmp/files
for f in xterm twm xclock xsetroot xprop; do echo ./$x/bin/$f; done >> /tmp/files
echo ./$x/lib/X11/locale >> /tmp/files
for f in XTerm XClock; do echo ./$x/lib/X11/app-defaults/$f; done >> /tmp/files
tar xzpf "$1/xbase.tgz" -T /tmp/files
{ echo ./$x/bin/xcalc; echo ./$x/lib/X11/app-defaults/XCalc; } > /tmp/files; tar xzpf "$1/xcontrib.tgz" -T /tmp/files
tar xzpf "$1/xfont.tgz" ./$x/lib/X11/fonts/misc/{6x13,6x13B,7x13,7x13B,8x13,8x13B,cursor}.pcf.gz ./$x/lib/X11/fonts/misc/fonts.{dir,alias}
# The font directory lists only what is here.
( cd $x/lib/X11/fonts/misc; sed 1d fonts.dir | while read -r f rest; do [ ! -e "$f" ] || echo "$f $rest"; done > /tmp/l; { wc -l < /tmp/l; cat /tmp/l; } > fonts.dir )
for f in Xnano xpicture xgray; do install -m 755 /x/$f $x/bin/$f; done
[ ! -e /x/fbturn ] || install -m 555 /x/fbturn sbin/fbturn
# Every shared library that a program or library names must be here.
for f in $x/bin/* $x/lib/lib* usr/lib/lib* bin/* sbin/* usr/bin/*; do
  /usr/nb/tools/bin/m68k--netbsdelf-objdump -p "$f" 2>/dev/null | awk '$1=="NEEDED"{print $2}' | while read -r l; do
    [ -e "usr/lib/$l" ] || [ -e "$x/lib/$l" ] || { echo "$f needs $l" >&2; exit 1; }; done
done
mkdir -p dev etc tmp mnt var/{run,tmp,log}; chmod 1777 tmp
cp /here/{twmrc,session.sh} etc/
echo '/dev/ld0a / ffs rw 1 1' > etc/fstab
echo '/dev/ld0b none swap sw 0 0' >> etc/fstab
echo 'console "/usr/libexec/getty std.115200" vt100 on secure' > etc/ttys
echo 'root::0:0::0:0:Charlie &:/:/bin/sh' > etc/master.passwd
"$(dirname "$MAKEFS")/nbpwd_mkdb" -B -p -d /r etc/master.passwd
spec > /tmp/spec
"$MAKEFS" -t ffs -B be -o bsize=8192,fsize=1024 -s 12m -F /tmp/spec "$2" /r
