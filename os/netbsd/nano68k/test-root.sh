#!/bin/bash
# test-root.sh BASE.tgz OUT.img [PROGRAM]...: small FFS root for simulation from the official 1.6.2
# base set. Fills /r, so run it in a container.
# MAKEFS names the nbmakefs of the cross tools. There is no /etc/rc, so init
# offers a single-user shell. Programs go to /bin, fbturn, kbd and fbshot to /sbin.
set -euo pipefail
. "$(dirname "$0")/dev.sh"
mkdir -p /r; cd /r
for f in bin/{sh,cat,date,dd,echo,ls,sync,ps,sleep} sbin/{init,fsck_ffs,mount,mount_ffs,sysctl,swapctl,reboot} \
  usr/bin/{awk,cksum} usr/libexec/ld.elf_so usr/lib/libc.so.12{,.83.2} usr/lib/libm.so.0{,.1}; do echo ./$f; done > /tmp/files
tar xzpf "$1" -T /tmp/files
mkdir -p dev etc tmp mnt
for f in "${@:3}"; do case $f in */fbturn|*/kbd|*/fbshot) install -m 555 "$f" sbin/ ;; *) install -m 555 "$f" bin/ ;; esac; done
echo '/dev/ld0a / ffs rw 1 1' > etc/fstab
echo 'console "/usr/libexec/getty std.115200" vt100 on secure' > etc/ttys
echo 'root::0:0::0:0:Charlie &:/:/bin/sh' > etc/master.passwd
"$(dirname "$MAKEFS")/nbpwd_mkdb" -B -p -d /r etc/master.passwd
spec > /tmp/spec
"$MAKEFS" -t ffs -B be -o bsize=8192,fsize=1024 -s 6m -F /tmp/spec "$2" /r
