#!/bin/bash
# image.sh RELEASE_DIR OUT KERNEL full|bare: Atari disk with root, swap and log partitions.
# RELEASE_DIR holds base.tgz, etc.tgz and KERNEL. Run in a container: it fills /r and /s
# and expects this directory at /t. "bare" skips the start-up scripts.
set -e
v=$1 out=$2; mkdir -p /r /s; cd /r; for s in base etc; do tar xzpf $v/$s.tgz; done
cat > /s/mknod <<'X'
#!/bin/sh
t=char; [ $2 = b ] && t=block
echo "./dev/$1 type=$t mode=666 uid=0 gid=0 device=netbsd,$3,$4" >> /s/spec
X
for c in chown chgrp chmod; do printf '#!/bin/sh\nexit 0\n' > /s/$c; done; chmod +x /s/*
sed 's#^PATH=.*#PATH=/s:/bin:/usr/bin#' dev/MAKEDEV > /s/MAKEDEV; ( cd dev; bash /s/MAKEDEV std wd0 pty0 ttye0 ttye1 random >/dev/null 2>/s/err || true )
{ echo '. type=dir mode=755 uid=0 gid=0'; echo './dev type=dir mode=755 uid=0 gid=0'; awk '!s[$1]++' /s/spec; } > /s/full
for n in $(sed -n 's#^\./dev/\([^ ]*\) type=[cb].*#\1#p' /s/full); do rm -f dev/$n; done
echo '/dev/wd0a / ffs rw 1 1
/dev/wd0b none swap sw 0 0' > etc/fstab
sed -i 's/^rc_configured=NO/rc_configured=YES/' etc/rc.conf
echo 'hostname=nano68k; sendmail=NO; cron=NO; inetd=NO; syslogd=NO; savecore=NO; quota=NO; ldconfig=NO; virecover=NO; update=YES; lpd=NO; no_swap=NO; nfsiod=NO' >> etc/rc.conf
sed -i 's/^\(tty[ep].*\) on /\1 off /' etc/ttys
cp /t/${W:-workload.sh} etc/rc.local
if [ "$4" = bare ]; then cp /t/bare.rc etc/rc; fi
cp $v/$3 netbsd; chmod 644 netbsd
b=$(du -sm /r | cut -f1); makefs -t ffs -B be -o version=1,bsize=8192,fsize=1024 -s $((b+40))m -F /s/full /s/root.img /r >/dev/null 2>/s/mkerr || { cat /s/mkerr; exit 1; }
python3 - $out <<'P'
import sys,struct,os
r=os.path.getsize('/s/root.img')//512; sw=32*2048; lg=2048; st=64
tot=st+r+sw+lg
h=bytearray(512); struct.pack_into('>I',h,0x1c2,tot); o=0x1c6; p=st
for i,n in ((b'NBD',r),(b'NBS',sw),(b'NBD',lg)):
    struct.pack_into('>B3sII',h,o,1,i,p,n); o+=12; p+=n
with open(sys.argv[1],'wb') as f:
    f.write(h); f.seek(st*512); f.write(open('/s/root.img','rb').read()); f.truncate(tot*512)
print('log sector',st+r+sw,'root MB',r//2048)
P
head -3 /s/err; wc -l < /s/full
