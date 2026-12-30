n=0
put(){ dd if=/tmp/o of=/dev/rwd0d bs=16k seek=$n conv=sync 2>/dev/null; n=$(($n+1)); }
m(){ echo "=== $1 $(date +%H:%M:%S)"; vmstat -s | egrep 'pages managed|pages free$|pages active|pages inactive|pages wired|swap pages in use|swap ins|swap outs|pages swapped|page faults|pageins|pageouts'; }
{ m idle; sysctl kern.boottime kern.maxproc kern.maxvnodes; dmesg | egrep 'memory|CPU'; ps -axo pid,vsz,rss,ucomm; } > /tmp/o 2>&1; put
vmstat -m > /tmp/o 2>&1; put
ls -lR /usr/share > /tmp/l; m ls > /tmp/o; wc /tmp/l >> /tmp/o; put
gzip -c /usr/lib/libc.so.12.*[0-9] > /tmp/z; m gzip > /tmp/o; ls -l /tmp/z >> /tmp/o; put
i=0; while [ $i -lt 20 ]; do /bin/ls /etc > /dev/null; i=$(($i+1)); done; m fork20 > /tmp/o; put
echo WORKDONE > /tmp/o; put
