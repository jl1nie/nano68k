#!/bin/bash
# test-root.sh BASE.tgz OUT.img [PROGRAM]...: small FFS root for simulation from the official 1.6.2
# base set. Fills /r, so run it in a container.
# MAKEFS names the nbmakefs of the cross tools. There is no /etc/rc, so init
# offers a single-user shell.
set -euo pipefail
mkdir -p /r; cd /r
for f in bin/{sh,cat,date,dd,echo,ls,sync,ps,sleep} sbin/{init,fsck_ffs,mount,mount_ffs,sysctl,reboot} \
  usr/bin/{awk,cksum} usr/libexec/ld.elf_so usr/lib/libc.so.12{,.83.2} usr/lib/libm.so.0{,.1}; do echo ./$f; done > /tmp/files
tar xzpf "$1" -T /tmp/files
mkdir -p dev etc tmp mnt
for f in "${@:3}"; do install -m 555 "$f" bin/; done
echo '/dev/ld0a / ffs rw 1 1' > etc/fstab
echo 'console "/usr/libexec/getty std.115200" vt100 on secure' > etc/ttys
echo 'root::0:0::0:0:Charlie &:/:/bin/sh' > etc/master.passwd
"$(dirname "$MAKEFS")/nbpwd_mkdb" -B -p -d /r etc/master.passwd
{ echo '. type=dir mode=755 uid=0 gid=0'
  echo 'dev type=dir mode=755 uid=0 gid=0'
  dev() { echo "$1 type=$2 mode=$3 uid=0 gid=0 device=netbsd,$4,$5"; }
  dev console char 600 0 0; dev tty char 666 1 0; dev mem char 640 2 0; dev kmem char 640 2 1
  dev null char 666 2 2; dev zero char 666 2 12; dev drum char 640 3 0; dev tty00 char 600 7 0
  for p in a b c; do n=$(( $(printf %d "'$p") - 97 )); dev ld0$p block 640 2 $n; dev rld0$p char 640 8 $n; done
} > /tmp/spec
"$MAKEFS" -t ffs -B be -o bsize=8192,fsize=1024 -s 6m -F /tmp/spec "$2" /r
