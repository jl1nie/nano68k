#!/bin/bash
# full-root.sh BASE.tgz ETC.tgz KERNEL OUT.img FBTURN KBD FBSHOT: root with the complete official 1.6.2 base and etc
# sets, set up as after an installation: default services, login on the serial console.
# FBTURN, KBD and FBSHOT are the built programs, installed in /sbin. Fills /r, so run it in a container. MAKEFS names the nbmakefs of the cross tools.
# FREE_MIB is the room left in the file system, 16 MiB if unset.
# EXTRA, if set, names a script that is sourced in /r before the file system is made (os/netbsd/xnano/root138.sh).
set -euo pipefail
. "$(dirname "$0")/dev.sh"
mkdir -p /r; cd /r; tar xzpf "$1"; tar xzpf "$2"
rm -rf dev; mkdir -p dev kern proc
cp "$3" netbsd; chmod 644 netbsd            # kvm_mkdb and dmesg read its symbols
install -m 555 "$5" sbin/fbturn
install -m 555 "$6" sbin/kbd
install -m 555 "$7" sbin/fbshot
printf '/dev/ld0a / ffs rw 1 1\n/dev/ld0b none swap sw 0 0\n' > etc/fstab
sed -i 's/^rc_configured=NO/rc_configured=YES/' etc/rc.conf
echo 'hostname=nano68k' >> etc/rc.conf
echo 'console "/usr/libexec/getty std.115200" vt100 on secure' > etc/ttys
grep -q 'std.115200' etc/gettytab
"$(dirname "$MAKEFS")/nbpwd_mkdb" -B -p -d /r etc/master.passwd
[ -z "${EXTRA:-}" ] || . "$EXTRA"
spec > /tmp/spec
"$MAKEFS" -t ffs -B be -o bsize=8192,fsize=1024 -s $(( $(du -sm /r | cut -f1) + ${FREE_MIB:-16} ))m -F /tmp/spec "$4" /r
