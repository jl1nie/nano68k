#!/bin/bash
# image.sh SETS_DIR OUT.img full|bare: FFS root image from the official base, etc and
# rescue sets. "bare" replaces /etc/rc so only init and a login run. Needs root (use a
# container; it fills /r) and makefs.
set -e
sets=$1 out=$2 mode=${3:-full}
mkdir -p /r; cd /r; for s in base etc rescue; do tar xzpf $sets/$s.tgz; done
cat > etc/rc.conf <<'R'
if [ -r /etc/defaults/rc.conf ]; then . /etc/defaults/rc.conf; fi
rc_configured=YES
hostname=nano68k
no_swap=YES
postfix=NO cron=NO inetd=NO syslogd=NO virecover=NO savecore=NO quota=NO
ldconfig=NO makemandb=NO entropy="" random_seed=NO dhcpcd=NO
R
echo '/dev/ld0a / ffs rw,noatime 1 1' > etc/fstab
cat > etc/ttys <<'T'
console "/usr/libexec/getty std.9600" vt100 on secure
T
( cd dev; sh ./MAKEDEV -s std console ld0 ld1 opty random pty0 2>/tmp/mk.err || true ) > /tmp/dev.spec
{ echo '. type=dir mode=755 uid=0 gid=0'; echo './dev type=dir mode=755 uid=0 gid=0'
  grep -E 'type=(char|block)' /tmp/dev.spec | sed 's#^\./#./dev/#' | awk '!s[$1]++'; } > /tmp/full.spec
( cd /r/dev; for n in $(sed -n 's#^\./dev/\([^ /]*\) .*#\1#p' /tmp/full.spec); do rm -f $n; done )
cat > /r/root/m.sh <<'M'
echo "=== $1"
vmstat -s | awk '/bytes per page|pages managed|pages free$|pages active|pages inactive|pages wired|anonymous pages|cached file pages|cached executable|swap pages in use|page ins|page outs|total faults|pagein operations|pageout/{printf "%s; ",$0} END{print ""}' | tr -s ' '
M
cat > /r/root/w.sh <<'W'
sh /root/m.sh idle
ps -axo pid,vsz,rss,comm
t0=$(date +%s)
ls -lR /usr/share > /tmp/l; wc -l /tmp/l
sh /root/m.sh ls
gzip -c /usr/lib/libc.so > /tmp/z; ls -l /tmp/z | cut -c1-60
sh /root/m.sh gzip
i=0; while [ $i -lt 100 ]; do /bin/ls /etc > /dev/null; i=$((i+1)); done
sh /root/m.sh fork100
awk 'BEGIN{for(i=0;i<20000;i++)a[i]=i "x"; print length(a)}'
sh /root/m.sh awk
t1=$(date +%s); swapctl -l; echo "elapsed $((t1-t0))"
echo WORKDONE
W
dd if=/dev/zero of=/r/swapfile bs=1M count=24 status=none; chmod 600 /r/swapfile
cat > /r/root/k.sh <<'K'
vmstat -m | sort -k4 | awk 'NR<4||1'
vmstat -s | grep -iE 'page|buf' | head -60
sysctl vm.bufmem vm.bufmem_hiwater kern.maxvnodes kern.maxproc hw.physmem hw.usermem
echo KDONE
K
if [ $mode = bare ]; then
cat > /r/etc/rc <<'Q'
PATH=/sbin:/bin:/usr/sbin:/usr/bin; export PATH
mount -u -o rw /
Q
fi
rm -f $out; makefs -F /tmp/full.spec -t ffs -B be -o version=1,bsize=8192,fsize=1024 -s 300m $out /r 2>&1 | tail -4
